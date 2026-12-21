import Accelerate
import AVFoundation
import CoreAudio
import Darwin
import Foundation
import MeetingProbeCore

enum CaptureError: Error, LocalizedError {
    case microphoneDenied
    case microphoneUnavailable(String)
    case systemTapFailed(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return """
            Microphone permission denied.
            To fix:
              1. Open System Settings → Privacy & Security → Microphone.
              2. Enable Terminal (or the terminal app running MeetingProbe).
              3. Rerun MeetingProbe.
            """
        case .microphoneUnavailable(let detail):
            return "Microphone capture failed: \(detail)"
        case .systemTapFailed(let detail):
            return "System audio tap failed: \(detail)"
        }
    }
}

/// Host time conversion helper (mach_absolute_time ticks -> nanoseconds).
enum HostTimeClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func nowNs() -> UInt64 {
        toNs(mach_absolute_time())
    }

    static func toNs(_ hostTime: UInt64) -> UInt64 {
        let numer = UInt64(timebase.numer)
        let denom = UInt64(timebase.denom)
        guard denom > 0 else { return hostTime }
        // Avoid overflow for long uptimes.
        let high = (hostTime >> 32) * numer
        let low = (hostTime & 0xFFFF_FFFF) * numer
        let highRem = high % denom
        let lowTotal = low + (highRem << 32)
        return ((high / denom) << 32) + (lowTotal / denom)
    }
}

// MARK: - Core Audio helpers

enum CoreAudioHelpers {
    static func defaultDeviceID(output: Bool) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    static func deviceUID(for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &uid)
        guard status == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    static func isOutputRunningSomewhere() -> Bool {
        guard let deviceID = defaultDeviceID(output: true) else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    static func ownProcessObjectID() -> AudioObjectID? {
        var pid = getpid()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var processObject = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &size,
            &processObject
        )
        guard status == noErr, processObject != kAudioObjectUnknown else { return nil }
        return processObject
    }

    static func tapFormat(for tapID: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var desc = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &desc)
        guard status == noErr, desc.mSampleRate > 0 else { return nil }
        return desc
    }

    static func nominalSampleRate(for deviceID: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr, rate.isFinite, (8_000...192_000).contains(rate) else { return nil }
        return rate
    }
}

// MARK: - MicSource

final class MicSource: @unchecked Sendable {
    private let aecRequested: Bool
    private let onWarning: @Sendable (String) -> Void
    private let onDeviceChange: @Sendable () -> Void

    private let stateQueue = DispatchQueue(label: "app.rasc.meetingprobe.mic.state")
    private var engine: AVAudioEngine?
    private var input: AVAudioInputNode?
    private var configObserver: (any NSObjectProtocol)?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var pendingRestartWorkItem: DispatchWorkItem?
    private var lastRestartAt: ContinuousClock.Instant?
    private static let restartDebounce: DispatchTimeInterval = .milliseconds(400)
    private static let minRestartCooldown: Duration = .milliseconds(1_500)
    private var isRunning = false
    private var isRestarting = false

    private(set) var rawSampleRate: Double = 48_000
    private(set) var aecActive: Bool = false
    /// Bounded 16 kHz-equivalent raw ring buffer (~15 s at 48 kHz = ~2.8 MB).
    private var rawRing = AudioRingBuffer(capacity: 48_000 * 15, sampleRate: 48_000)
    private let ringLock = NSLock()
    private let drainLock = NSLock()
    private var resampler: PCMResampler16k?
    private let outputRing: AudioRingBuffer

    init(
        outputRing: AudioRingBuffer,
        aecEnabled: Bool,
        onWarning: @escaping @Sendable (String) -> Void,
        onDeviceChange: @escaping @Sendable () -> Void
    ) {
        self.outputRing = outputRing
        self.aecRequested = aecEnabled
        self.onWarning = onWarning
        self.onDeviceChange = onDeviceChange
    }

    static func ensureMicrophonePermission() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else { throw CaptureError.microphoneDenied }
        case .denied, .restricted:
            throw CaptureError.microphoneDenied
        @unknown default:
            throw CaptureError.microphoneDenied
        }
    }

    func start() throws {
        try stateQueue.sync {
            guard !isRunning else { return }
            isRunning = true
            do {
                try startEngineLocked()
                installDefaultInputListenerLocked()
            } catch {
                isRunning = false
                tearDownEngineLocked()
                throw error
            }
        }
    }

    func stop() {
        stateQueue.sync {
            isRunning = false
            pendingRestartWorkItem?.cancel()
            pendingRestartWorkItem = nil
            removeDefaultInputListenerLocked()
            tearDownEngineLocked()
        }
    }

    /// Drains raw mic samples through the continuous 16 kHz resampler into `outputRing`.
    func drainToOutputRing(finish: Bool = false) {
        drainLock.withLock {
            let (ring, activeResampler) = ringLock.withLock { (rawRing, resampler) }
            while let popped = ring.pop(maxCount: 16_384) {
                guard let activeResampler else { continue }
                do {
                    let converted = try activeResampler.convert(popped.samples)
                    if !converted.isEmpty {
                        outputRing.push(converted, hostTimeNs: popped.startHostTimeNs)
                    }
                } catch {
                    onWarning("mic_resample_error")
                }
            }
            if finish, let activeResampler {
                if let tail = try? activeResampler.finish(), !tail.isEmpty {
                    outputRing.push(tail, hostTimeNs: HostTimeClock.nowNs())
                }
            }
        }
    }

    func overflowSamples() -> UInt64 {
        let raw = ringLock.withLock { rawRing.stats().overflowSamples }
        return raw + outputRing.stats().overflowSamples
    }

    private func startEngineLocked() throws {
        tearDownEngineLocked()

        let engine = AVAudioEngine()
        let input = engine.inputNode

        if aecRequested {
            do {
                try input.setVoiceProcessingEnabled(true)
                if #available(macOS 14.0, *) {
                    input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                        enableAdvancedDucking: false,
                        duckingLevel: .min
                    )
                }
                aecActive = true
            } catch {
                aecActive = false
                onWarning("aec_enable_failed")
                fputs("[MeetingProbe] Warning: could not enable voice processing (AEC); continuing without AEC.\n", stderr)
            }
        } else {
            aecActive = false
        }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate.isFinite,
              (8_000...192_000).contains(format.sampleRate),
              format.channelCount > 0 else {
            throw CaptureError.microphoneUnavailable("Unsupported input format (\(format.sampleRate) Hz, \(format.channelCount) ch).")
        }

        rawSampleRate = format.sampleRate
        let newRing = AudioRingBuffer(capacity: Int(format.sampleRate * 15), sampleRate: format.sampleRate)
        let newResampler = try PCMResampler16k(inputRate: format.sampleRate, maxBlockFrames: 16_384)
        ringLock.withLock {
            rawRing = newRing
            resampler = newResampler
        }

        let targetRing = newRing
        let useChannelZeroOnly = aecActive
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { block, when in
            let frameLength = Int(block.frameLength)
            guard frameLength > 0, let channelData = block.floatChannelData else { return }
            let channelCount = Int(block.format.channelCount)
            guard channelCount > 0 else { return }

            let hostNs = when.isHostTimeValid ? HostTimeClock.toNs(when.hostTime) : HostTimeClock.nowNs()
            if channelCount == 1 || useChannelZeroOnly {
                // When AEC is enabled, always use channel 0 for a consistent reference signal.
                targetRing.push(UnsafeBufferPointer(start: channelData[0], count: frameLength), hostTimeNs: hostNs)
            } else {
                var selected = 0
                var bestMag: Float = 0
                for ch in 0..<channelCount {
                    let buf = UnsafeBufferPointer(start: channelData[ch], count: frameLength)
                    let mag = vDSP.maximumMagnitude(buf)
                    if mag.isFinite, mag > bestMag {
                        bestMag = mag
                        selected = ch
                    }
                }
                targetRing.push(UnsafeBufferPointer(start: channelData[selected], count: frameLength), hostTimeNs: hostNs)
            }
        }

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleRestart()
        }

        self.engine = engine
        self.input = input

        engine.prepare()
        do {
            try engine.start()
        } catch {
            tearDownEngineLocked()
            throw CaptureError.microphoneUnavailable(error.localizedDescription)
        }
    }

    private func tearDownEngineLocked() {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        input?.removeTap(onBus: 0)
        engine?.stop()
        input = nil
        engine = nil
    }

    private func installDefaultInputListenerLocked() {
        guard deviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRestart()
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            stateQueue,
            block
        ) == noErr {
            deviceListener = block
        }
    }

    private func removeDefaultInputListenerLocked() {
        guard let block = deviceListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            stateQueue,
            block
        )
        deviceListener = nil
    }

    private func scheduleRestart() {
        stateQueue.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.pendingRestartWorkItem?.cancel()

            let workItem = DispatchWorkItem { [weak self] in
                guard let self, self.isRunning, !self.isRestarting else { return }
                let now = ContinuousClock.now
                if let last = self.lastRestartAt, last.duration(to: now) < Self.minRestartCooldown {
                    self.onWarning("mic_restart_rate_limited")
                    let remaining = Self.minRestartCooldown - last.duration(to: now)
                    let delayMs = max(100, Int(Double(remaining.components.seconds) * 1_000.0 + Double(remaining.components.attoseconds) / 1e15))
                    self.scheduleRestartAfter(milliseconds: delayMs)
                    return
                }
                self.pendingRestartWorkItem = nil
                self.isRestarting = true
                self.lastRestartAt = now
                self.onDeviceChange()
                fputs("[MeetingProbe] Default input device or audio config changed; restarting mic...\n", stderr)
                self.drainToOutputRing(finish: true)
                self.tearDownEngineLocked()
                self.stateQueue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                    guard let self else { return }
                    defer { self.isRestarting = false }
                    guard self.isRunning else { return }
                    do {
                        try self.startEngineLocked()
                        fputs("[MeetingProbe] Mic restarted successfully.\n", stderr)
                    } catch {
                        self.onWarning("mic_restart_failed")
                        fputs("[MeetingProbe] Warning: failed to restart mic after device change: \(error.localizedDescription)\n", stderr)
                    }
                }
            }

            self.pendingRestartWorkItem = workItem
            self.stateQueue.asyncAfter(deadline: .now() + Self.restartDebounce, execute: workItem)
        }
    }

    private func scheduleRestartAfter(milliseconds: Int) {
        let retry = DispatchWorkItem { [weak self] in
            self?.scheduleRestart()
        }
        pendingRestartWorkItem = retry
        stateQueue.asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: retry)
    }
}

// MARK: - SystemSource (Core Audio Process Tap)

final class SystemSource: @unchecked Sendable {
    private let onWarning: @Sendable (String) -> Void
    private let outputRing: AudioRingBuffer
    private let callbackQueue = DispatchQueue(label: "app.rasc.meetingprobe.system.io", qos: .userInteractive)
    private let stateQueue = DispatchQueue(label: "app.rasc.meetingprobe.system.state")

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var outputDeviceListener: AudioObjectPropertyListenerBlock?
    private var pendingRestartWorkItem: DispatchWorkItem?
    private var isRunning = false
    private var isRestarting = false

    private let ringLock = NSLock()
    private let drainLock = NSLock()
    private var rawRing = AudioRingBuffer(capacity: 48_000 * 15, sampleRate: 48_000)
    private var resampler: PCMResampler16k?
    private var mixScratch: [Float] = []
    private var rawSampleRate: Double = 48_000
    /// Channels in the tap's own stream; the aggregate can also carry the output device's input streams.
    private var tapChannelCount: Int = 2
    /// The rate the IOProc actually delivers, measured from host time in 2 s windows. Headsets switch rate
    /// when a call opens their microphone (48 → 24/16 kHz), and nominal rates can disagree with the tap.
    private var rateWindowStartNs: UInt64 = 0
    private var rateWindowFrames: Int = 0
    private var rateMismatchWindows = 0
    private(set) var measuredSampleRate: Double = 0
    private var pendingRateNotice: (from: Double, to: Double)?
    private var pendingZeroBuffers: UInt64 = 0
    private var pendingSilentDurationSeconds: Double = 0
    private var pendingTotalBuffers: UInt64 = 0
    private var pendingTotalDurationSeconds: Double = 0
    private var lastBufferWasSilent = true

    private var silentTapDetector = SilentTapDetector(alertThresholdSeconds: 60.0)
    private let detectorLock = NSLock()

    init(
        outputRing: AudioRingBuffer,
        onWarning: @escaping @Sendable (String) -> Void
    ) {
        self.outputRing = outputRing
        self.onWarning = onWarning
    }

    func start() throws {
        try stateQueue.sync {
            guard !isRunning else { return }
            isRunning = true
            do {
                try startTapLocked()
                installDefaultOutputListenerLocked()
            } catch {
                isRunning = false
                tearDownTapLocked()
                throw error
            }
        }
    }

    func stop() {
        stateQueue.sync {
            isRunning = false
            pendingRestartWorkItem?.cancel()
            pendingRestartWorkItem = nil
            removeDefaultOutputListenerLocked()
            tearDownTapLocked()
        }
    }

    func drainToOutputRing(finish: Bool = false) {
        drainLock.withLock {
            let (ring, activeResampler, observations) = ringLock.withLock { () -> (AudioRingBuffer, PCMResampler16k?, (UInt64, Double, UInt64, Double, Bool)) in
                let obs = (pendingZeroBuffers, pendingSilentDurationSeconds, pendingTotalBuffers, pendingTotalDurationSeconds, lastBufferWasSilent)
                pendingZeroBuffers = 0
                pendingSilentDurationSeconds = 0
                pendingTotalBuffers = 0
                pendingTotalDurationSeconds = 0
                return (rawRing, resampler, obs)
            }

            if let notice = takeRateNotice() {
                fputs("System audio rate changed: \(Int(notice.from)) → \(Int(notice.to)) Hz (measured).\n", stderr)
                onWarning("system_rate_changed")
            }

            // Update SilentTapDetector off the real-time IOProc thread.
            let (zeroCount, silentSec, totalCount, totalSec, lastSilent) = observations
            if totalCount > 0 {
                let outputRunning = CoreAudioHelpers.isOutputRunningSomewhere()
                let triggered = detectorLock.withLock { () -> Bool in
                    var didTrigger = false
                    let nonZeroCount = totalCount > zeroCount ? totalCount - zeroCount : 0
                    if nonZeroCount > 0 && zeroCount == 0 {
                        // All buffers in this window carried real audio.
                        didTrigger = silentTapDetector.observe(
                            isSilent: false,
                            durationSeconds: totalSec,
                            isOutputRunningSomewhere: outputRunning
                        )
                    } else if zeroCount > 0 && nonZeroCount == 0 {
                        // Every buffer was zero/near-zero.
                        let perBuf = silentSec / Double(zeroCount)
                        for _ in 0..<zeroCount {
                            if silentTapDetector.observe(
                                isSilent: true,
                                durationSeconds: perBuf,
                                isOutputRunningSomewhere: outputRunning
                            ) {
                                didTrigger = true
                            }
                        }
                    } else {
                        // Mixed window: non-zero audio was definitely present, so flip hasSeenNonZeroBuffer.
                        _ = silentTapDetector.observe(isSilent: false, durationSeconds: 0, isOutputRunningSomewhere: outputRunning)
                        for _ in 0..<zeroCount {
                            _ = silentTapDetector.observe(isSilent: true, durationSeconds: 0, isOutputRunningSomewhere: false)
                        }
                        didTrigger = silentTapDetector.observe(
                            isSilent: lastSilent,
                            durationSeconds: lastSilent ? silentSec : 0,
                            isOutputRunningSomewhere: outputRunning
                        )
                    }
                    return didTrigger
                }
                if triggered {
                    onWarning("silent_tap_alert")
                    fputs("\n\(SilentTapDetector.permissionInstructions)\n\n", stderr)
                }
            }

            while let popped = ring.pop(maxCount: 16_384) {
                guard let activeResampler else { continue }
                do {
                    let converted = try activeResampler.convert(popped.samples)
                    if !converted.isEmpty {
                        outputRing.push(converted, hostTimeNs: popped.startHostTimeNs)
                    }
                } catch {
                    onWarning("system_resample_error")
                }
            }
            if finish, let activeResampler {
                if let tail = try? activeResampler.finish(), !tail.isEmpty {
                    outputRing.push(tail, hostTimeNs: HostTimeClock.nowNs())
                }
            }
        }
    }

    func metricsSnapshot() -> (zeroFilledBuffers: UInt64, silentTapAlertTriggered: Bool, overflows: UInt64) {
        let (zeros, alerted) = detectorLock.withLock {
            (silentTapDetector.zeroFilledBufferCount, silentTapDetector.didTriggerAlert)
        }
        let rawOverflows = ringLock.withLock { rawRing.stats().overflowSamples }
        return (zeros, alerted, rawOverflows + outputRing.stats().overflowSamples)
    }

    private func startTapLocked() throws {
        tearDownTapLocked()

        guard let ownProcessObject = CoreAudioHelpers.ownProcessObjectID() else {
            throw CaptureError.systemTapFailed("Could not translate own PID to Core Audio process object.")
        }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [ownProcessObject])
        description.name = "MeetingProbe System Audio Tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        let tapUUID = UUID()
        description.uuid = tapUUID

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &createdTapID)
        guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
            throw CaptureError.systemTapFailed("AudioHardwareCreateProcessTap failed (OSStatus \(tapStatus)).")
        }
        tapID = createdTapID

        let tapFormat = CoreAudioHelpers.tapFormat(for: createdTapID)
        let tapFormatRate = tapFormat?.mSampleRate
        tapChannelCount = max(1, Int(tapFormat?.mChannelsPerFrame ?? 2))

        guard let outputDeviceID = CoreAudioHelpers.defaultDeviceID(output: true),
              let outputUID = CoreAudioHelpers.deviceUID(for: outputDeviceID) else {
            tearDownTapLocked()
            throw CaptureError.systemTapFailed("Could not determine default output device UID.")
        }

        let aggregateUID = "app.rasc.meetingprobe.tap.\(UUID().uuidString)"
        let aggregateDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MeetingProbe System Tap Aggregate",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceClockDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var createdAggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDesc as CFDictionary, &createdAggregateID)
        guard aggStatus == noErr, createdAggregateID != kAudioObjectUnknown else {
            tearDownTapLocked()
            throw CaptureError.systemTapFailed("AudioHardwareCreateAggregateDevice failed (OSStatus \(aggStatus)).")
        }
        aggregateDeviceID = createdAggregateID

        // Query nominal sample rate on the created aggregate device (Bluetooth headsets may
        // renegotiate sample rate when input/output routes activate).
        let nominalRate = CoreAudioHelpers.nominalSampleRate(for: createdAggregateID)
        let fallbackRate = (tapFormatRate.flatMap { $0.isFinite && (8_000...192_000).contains($0) ? $0 : nil }) ?? 48_000
        let sampleRate = nominalRate ?? fallbackRate
        rawSampleRate = sampleRate
        rateWindowStartNs = 0
        rateWindowFrames = 0
        rateMismatchWindows = 0
        fputs("System audio: tap \(Int(tapFormatRate ?? 0)) Hz, aggregate \(Int(nominalRate ?? 0)) Hz, \(tapChannelCount) ch; using \(Int(sampleRate)) Hz until measured.\n", stderr)

        let newRing = AudioRingBuffer(capacity: Int(sampleRate * 15), sampleRate: sampleRate)
        let newResampler = try PCMResampler16k(inputRate: sampleRate, maxBlockFrames: 16_384)
        ringLock.withLock {
            rawRing = newRing
            resampler = newResampler
            mixScratch = [Float](repeating: 0, count: 4_096)
        }

        var createdIOProcID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(
            &createdIOProcID,
            createdAggregateID,
            callbackQueue
        ) { [weak self] _, inInputData, inInputTime, _, _ in
            self?.handleIOProc(inInputData: inInputData, inInputTime: inInputTime)
        }
        guard ioStatus == noErr, let createdIOProcID else {
            tearDownTapLocked()
            throw CaptureError.systemTapFailed("AudioDeviceCreateIOProcIDWithBlock failed (OSStatus \(ioStatus)).")
        }
        ioProcID = createdIOProcID

        let startStatus = AudioDeviceStart(createdAggregateID, createdIOProcID)
        guard startStatus == noErr else {
            tearDownTapLocked()
            throw CaptureError.systemTapFailed("AudioDeviceStart failed (OSStatus \(startStatus)).")
        }
    }

    private func handleIOProc(
        inInputData: UnsafePointer<AudioBufferList>,
        inInputTime: UnsafePointer<AudioTimeStamp>
    ) {
        let bufferList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        guard !bufferList.isEmpty else { return }

        let hostNs: UInt64
        if (inInputTime.pointee.mFlags.rawValue & AudioTimeStampFlags.hostTimeValid.rawValue) != 0 {
            hostNs = HostTimeClock.toNs(inInputTime.pointee.mHostTime)
        } else {
            hostNs = HostTimeClock.nowNs()
        }

        // Use only the tap's stream: it comes last in the aggregate. Earlier buffers can be the
        // output device's own inputs (a headset microphone), which must not be mixed into Others.
        let tapChannels = tapChannelCount
        var sources: [(ptr: UnsafeMutableRawPointer, channels: Int, frames: Int)] = []
        if let last = bufferList.last, let data = last.mData, Int(last.mNumberChannels) == tapChannels || bufferList.count == 1 {
            let ch = max(1, Int(last.mNumberChannels))
            sources = [(data, ch, Int(last.mDataByteSize) / MemoryLayout<Float>.size / ch)]
        } else if bufferList.count >= tapChannels {
            for index in (bufferList.count - tapChannels)..<bufferList.count {
                let buffer = bufferList[index]
                guard let data = buffer.mData else { continue }
                let ch = max(1, Int(buffer.mNumberChannels))
                sources.append((data, ch, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / ch))
            }
        }
        guard !sources.isEmpty else { return }
        let frameCount = sources.map(\.frames).min() ?? 0
        guard frameCount > 0 else { return }

        ringLock.withLock {
            if mixScratch.count < frameCount {
                mixScratch = [Float](repeating: 0, count: frameCount)
            }
            var maxAbs: Float = 0

            mixScratch.withUnsafeMutableBufferPointer { dst in
                guard let dstBase = dst.baseAddress else { return }
                vDSP_vclr(dstBase, 1, vDSP_Length(frameCount))
                var channelTotal = 0
                for source in sources {
                    let src = source.ptr.assumingMemoryBound(to: Float.self)
                    for ch in 0..<source.channels {
                        vDSP_vadd(dstBase, 1, src.advanced(by: ch), vDSP_Stride(source.channels), dstBase, 1, vDSP_Length(frameCount))
                    }
                    channelTotal += source.channels
                }
                var scale = 1.0 / Float(max(1, channelTotal))
                vDSP_vsmul(dstBase, 1, &scale, dstBase, 1, vDSP_Length(frameCount))
                vDSP_maxmgv(dstBase, 1, &maxAbs, vDSP_Length(frameCount))
                rawRing.push(UnsafeBufferPointer(start: dstBase, count: frameCount), hostTimeNs: hostNs)
            }

            measureRateLocked(frames: frameCount, hostNs: hostNs)
            let sampleRate = rawSampleRate
            let isSilent = !maxAbs.isFinite || maxAbs < 1e-6
            let duration = Double(frameCount) / max(1.0, sampleRate)
            pendingTotalBuffers &+= 1
            pendingTotalDurationSeconds += duration
            if isSilent {
                pendingZeroBuffers &+= 1
                pendingSilentDurationSeconds += duration
            }
            lastBufferWasSilent = isSilent
        }
    }

    /// Called under `ringLock`. Snaps the measured rate to a standard one; after two windows in a row
    /// that disagree with the rate in use, switches the resampler.
    private func measureRateLocked(frames: Int, hostNs: UInt64) {
        if rateWindowStartNs == 0 { rateWindowStartNs = hostNs; rateWindowFrames = 0; return }
        rateWindowFrames += frames
        let elapsed = Double(hostNs &- rateWindowStartNs) / 1e9
        guard elapsed >= 2 else { return }
        let measured = Double(rateWindowFrames) / elapsed
        rateWindowStartNs = hostNs
        rateWindowFrames = 0
        let standard: [Double] = [8_000, 11_025, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000]
        guard let snapped = standard.min(by: { abs($0 - measured) < abs($1 - measured) }),
              abs(snapped - measured) / snapped < 0.05 else { return }
        measuredSampleRate = snapped
        guard abs(snapped - rawSampleRate) / rawSampleRate > 0.03 else { rateMismatchWindows = 0; return }
        rateMismatchWindows += 1
        guard rateMismatchWindows >= 2, let newResampler = try? PCMResampler16k(inputRate: snapped, maxBlockFrames: 16_384) else { return }
        pendingRateNotice = (rawSampleRate, snapped)
        rawSampleRate = snapped
        resampler = newResampler
        rateMismatchWindows = 0
    }

    func takeRateNotice() -> (from: Double, to: Double)? {
        ringLock.withLock { defer { pendingRateNotice = nil }; return pendingRateNotice }
    }

    private func tearDownTapLocked() {
        if aggregateDeviceID != kAudioObjectUnknown, let ioProcID {
            AudioDeviceStop(aggregateDeviceID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func installDefaultOutputListenerLocked() {
        guard outputDeviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRestart()
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            stateQueue,
            block
        ) == noErr {
            outputDeviceListener = block
        }
    }

    private func removeDefaultOutputListenerLocked() {
        guard let block = outputDeviceListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            stateQueue,
            block
        )
        outputDeviceListener = nil
    }

    private func scheduleRestart() {
        stateQueue.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.pendingRestartWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                guard let self, self.isRunning, !self.isRestarting else { return }
                self.pendingRestartWorkItem = nil
                self.isRestarting = true
                fputs("[MeetingProbe] Default output device changed; reattaching system audio tap...\n", stderr)
                self.drainToOutputRing(finish: true)
                self.tearDownTapLocked()
                self.stateQueue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                    guard let self else { return }
                    defer { self.isRestarting = false }
                    guard self.isRunning else { return }
                    do {
                        try self.startTapLocked()
                        fputs("[MeetingProbe] System audio tap reattached.\n", stderr)
                    } catch {
                        self.onWarning("system_tap_restart_failed")
                        fputs("[MeetingProbe] Warning: failed to reattach system audio tap: \(error.localizedDescription)\n", stderr)
                    }
                }
            }
            self.pendingRestartWorkItem = workItem
            self.stateQueue.asyncAfter(deadline: .now() + .milliseconds(400), execute: workItem)
        }
    }
}
