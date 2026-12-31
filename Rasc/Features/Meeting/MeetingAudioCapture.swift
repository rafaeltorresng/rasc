import Accelerate
import AppKit
import AVFoundation
import CoreAudio
import Darwin
import Foundation
import os

// MARK: - Public capture contract

enum MeetingAudioTrack: String, Sendable, CaseIterable {
    case you
    case others
}

struct MeetingAudioChunk: Sendable {
    let track: MeetingAudioTrack
    let samples: [Float]
    let startHostTimeNs: UInt64
    let sampleRate: Double
}

struct MeetingAudioCaptureMetrics: Sendable, Equatable {
    let micRMS: Float
    let systemRMS: Float
    let micSampleRate: Double
    let systemSampleRate: Double
    let systemRateChanges: UInt64
    let micOverflows: UInt64
    let systemOverflows: UInt64
    let micDeviceChanges: UInt64
    let outputDeviceChanges: UInt64
    let aecActive: Bool
    /// False with headphones: what this Mac plays does not come back through the microphone.
    var outputReachesTheRoom: Bool?
}

enum MeetingAudioCaptureEvent: Sendable, Equatable {
    /// macOS refuses system audio, proven by `MeetingSystemAudioCheck`, never inferred from silence.
    case systemAudioDenied
    /// Permission arrived mid-meeting and the tap was reattached.
    case systemAudioAllowed
    case systemRateChanged(from: Double, to: Double)
    case deviceChanged(track: MeetingAudioTrack)
    case systemWillSleep
    case warning(code: String)
}

enum MeetingAudioCaptureError: Error, LocalizedError, Sendable {
    case microphoneDenied
    case microphoneUnavailable(String)
    case systemTapFailed(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            String(localized: "Rasc needs Microphone access to transcribe your voice on this Mac.")
        case .microphoneUnavailable:
            String(localized: "Rasc couldn't open your microphone. Check your audio input, then try again.")
        case .systemTapFailed:
            String(localized: "Rasc couldn't start listening to this Mac's audio. Try again.")
        }
    }
}

enum MeetingMicrophonePermissionStatus: Sendable, Equatable {
    case authorized
    case notDetermined
    case denied
    case restricted
}

// MARK: - Host time & Core Audio helpers

enum MeetingHostTimeClock {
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
        let high = (hostTime >> 32) * numer
        let low = (hostTime & 0xFFFF_FFFF) * numer
        let highRem = high % denom
        let lowTotal = low + (highRem << 32)
        return ((high / denom) << 32) + (lowTotal / denom)
    }
}

enum MeetingCoreAudioHelpers {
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

    /// False when the default output is worn on the ears, so the microphone cannot hear the call.
    static func outputReachesTheRoom() -> Bool {
        guard let device = defaultDeviceID(output: true) else { return true }
        return outputReachesTheRoom(
            transport: number(kAudioDevicePropertyTransportType, of: device, scope: kAudioObjectPropertyScopeGlobal) ?? 0,
            source: number(kAudioDevicePropertyDataSource, of: device, scope: kAudioDevicePropertyScopeOutput),
            uid: deviceUID(for: device) ?? ""
        )
    }

    static func outputReachesTheRoom(transport: UInt32, source: UInt32?, uid: String) -> Bool {
        if transport == kAudioDeviceTransportTypeBuiltIn {
            let headphones: UInt32 = 0x6864_706E // 'hdpn'
            return source != headphones && !uid.localizedCaseInsensitiveContains("headphone")
        }
        // A Bluetooth speaker looks like Bluetooth headphones; the echo guard still catches its echo.
        return transport != kAudioDeviceTransportTypeBluetooth && transport != kAudioDeviceTransportTypeBluetoothLE
    }

    /// True while an app in a call has the built-in microphone in macOS's voice mode. In it, every app that
    /// listens without that mode, Rasc too, hears the voice more than 40 dB softer.
    static func isInVoiceMode(_ microphone: AudioDeviceID) -> Bool {
        isInVoiceMode(
            transport: number(kAudioDevicePropertyTransportType, of: microphone, scope: kAudioObjectPropertyScopeGlobal) ?? 0,
            inputChannels: inputChannelCount(of: microphone)
        )
    }

    /// The built-in microphone has one channel; in voice mode it hands out each of its capsules.
    static func isInVoiceMode(transport: UInt32, inputChannels: Int) -> Bool {
        transport == kAudioDeviceTransportTypeBuiltIn && inputChannels > 1
    }

    private static func inputChannelCount(of device: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { list.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, list) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self))
            .reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func number(
        _ selector: AudioObjectPropertySelector, of device: AudioDeviceID, scope: AudioObjectPropertyScope
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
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

// MARK: - MeetingMicSource

final class MeetingMicSource: @unchecked Sendable {
    private static let logger = Logger(subsystem: "app.rasc", category: "MeetingAudioCapture")
    private static let restartDebounce: DispatchTimeInterval = .milliseconds(400)
    private static let minRestartCooldown: Duration = .milliseconds(1_500)
    private static let voiceModeSettles: Duration = .milliseconds(600)
    /// A microphone delivers sound all the time, silence included. When it stops, it has to be reopened.
    private static let stalledAfterNs: UInt64 = 3_000_000_000

    private struct RingState {
        var rawRing: MeetingAudioRingBuffer
        var rawSampleRate: Double
        var latestRMS: Float = 0
        var aecActive: Bool = false
        var outputReachesTheRoom = true
        var deviceChangeCount: UInt64 = 0
        var lastFrameNs: UInt64 = 0
    }

    private let outputRing: MeetingAudioRingBuffer
    private let aecRequested: Bool
    private let onEvent: @Sendable (MeetingAudioCaptureEvent) -> Void

    private let stateQueue = DispatchQueue(label: "app.rasc.meeting.mic.state")
    private var engine: AVAudioEngine?
    private var input: AVAudioInputNode?
    private var configObserver: (any NSObjectProtocol)?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var pendingRestartWorkItem: DispatchWorkItem?
    private var lastRestartAt: ContinuousClock.Instant?
    private var failedRestarts = 0
    private var isRunning = false
    private var isRestarting = false
    private var startedFormat: AVAudioFormat?
    private var microphone: AudioDeviceID?
    private var channelsListener: AudioObjectPropertyListenerBlock?
    private var leftVoiceMode = false
    private var outputListener: AudioObjectPropertyListenerBlock?
    private let preferredInputUID: @Sendable () -> String?

    // Lock order: stateQueue -> drainLock -> ringLock
    private let drainLock = OSAllocatedUnfairLock()
    private let ringState: OSAllocatedUnfairLock<RingState>
    private var resampler: MeetingPCMResampler?

    init(
        outputRing: MeetingAudioRingBuffer,
        aecEnabled: Bool = true,
        preferredInputUID: @escaping @Sendable () -> String? = {
            UserDefaults.standard.string(forKey: VoiceInputDevices.uidPreferenceKey)
        },
        onEvent: @escaping @Sendable (MeetingAudioCaptureEvent) -> Void
    ) {
        self.outputRing = outputRing
        self.aecRequested = aecEnabled
        self.preferredInputUID = preferredInputUID
        self.onEvent = onEvent
        self.ringState = OSAllocatedUnfairLock(
            initialState: RingState(
                rawRing: MeetingAudioRingBuffer(capacity: 48_000 * 15, sampleRate: 48_000),
                rawSampleRate: 48_000
            )
        )
    }

    static func permissionStatus() -> MeetingMicrophonePermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .denied
        }
    }

    static func ensureMicrophonePermission() async throws {
        switch permissionStatus() {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else { throw MeetingAudioCaptureError.microphoneDenied }
        case .denied, .restricted:
            throw MeetingAudioCaptureError.microphoneDenied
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
        MeetingAudioCapture.close(on: stateQueue) { [self] in
            isRunning = false
            pendingRestartWorkItem?.cancel()
            pendingRestartWorkItem = nil
            removeDefaultInputListenerLocked()
            tearDownEngineLocked()
        }
    }

    #if DEBUG
    /// Queues raw audio as the input tap would, without opening the microphone.
    func pushRawForTesting(_ samples: [Float]) {
        ringState.withLock { $0.rawRing }.push(samples, hostTimeNs: MeetingHostTimeClock.nowNs())
    }
    #endif

    func drainToOutputRing(finish: Bool = false) {
        if !finish, reportsStall() {
            Self.logger.warning("mic stopped delivering; reopening it")
            scheduleRestart()
        }
        drainLock.withLock {
            let (rawRing, currentRate) = ringState.withLock { ($0.rawRing, $0.rawSampleRate) }
            if resampler == nil || resampler?.inputRate != currentRate {
                resampler = try? MeetingPCMResampler(inputRate: currentRate, maxBlockFrames: 16_384)
            }
            while let popped = rawRing.pop(maxCount: 16_384) {
                guard let activeResampler = resampler else { continue }
                do {
                    let converted = try activeResampler.convert(popped.samples)
                    if !converted.isEmpty {
                        outputRing.push(converted, hostTimeNs: popped.startHostTimeNs)
                    }
                } catch {
                    onEvent(.warning(code: "mic_resample_error"))
                }
            }
            if finish, let activeResampler = resampler {
                if let tail = try? activeResampler.finish(), !tail.isEmpty {
                    outputRing.push(tail, hostTimeNs: MeetingHostTimeClock.nowNs())
                }
                // End-of-stream is terminal for the converter: the next drain needs a new one,
                // even when the next device runs at the same sample rate.
                resampler = nil
            }
        }
    }

    /// True once per stall, so one silent device asks for one reopening at a time.
    private func reportsStall() -> Bool {
        let now = MeetingHostTimeClock.nowNs()
        return ringState.withLock { state in
            guard state.lastFrameNs > 0, now > state.lastFrameNs, now - state.lastFrameNs > Self.stalledAfterNs else { return false }
            state.lastFrameNs = now
            state.latestRMS = 0
            return true
        }
    }

    func metricsSnapshot() -> (
        rms: Float, sampleRate: Double, overflows: UInt64, deviceChanges: UInt64, aecActive: Bool, outputReachesTheRoom: Bool
    ) {
        let snapshot = ringState.withLock { state in
            (
                state.latestRMS,
                state.rawSampleRate,
                state.rawRing.stats().overflowSamples,
                state.deviceChangeCount,
                state.aecActive,
                state.outputReachesTheRoom
            )
        }
        return (
            snapshot.0,
            snapshot.1,
            snapshot.2 &+ outputRing.stats().overflowSamples,
            snapshot.3,
            snapshot.4,
            snapshot.5
        )
    }

    private func startEngineLocked() throws {
        tearDownEngineLocked()

        let engine = AVAudioEngine()
        let input = engine.inputNode

        let chosenMicrophone = preferredInputUID().flatMap(VoiceInputDevices.deviceID(forUID:))
        let reachesTheRoom = MeetingCoreAudioHelpers.outputReachesTheRoom()
        // macOS's echo cancellation puts the microphone in voice mode for every app: turned on by Rasc, the
        // people in a Chrome call would barely hear this person. So Rasc never turns it on; it only joins
        // when the call already did. Otherwise `MeetingEchoGuard` alone keeps the others out of You.
        var aecActive = false
        microphone = chosenMicrophone ?? MeetingCoreAudioHelpers.defaultDeviceID(output: false)
        if aecRequested, let microphone, callHasVoiceMode(on: microphone) {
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
                Self.logger.warning("mic AEC enable failed; continuing without AEC")
                onEvent(.warning(code: "aec_enable_failed"))
            }
        }

        // The microphone chosen in Settings → Voice, as in Dictate; the default one while it is away.
        // With echo cancellation the unit has two devices: element 0 is what plays, 1 is what listens.
        if var device = chosenMicrophone, let unit = input.audioUnit,
           AudioUnitSetProperty(
               unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, aecActive ? 1 : 0,
               &device, UInt32(MemoryLayout<AudioDeviceID>.size)
           ) != noErr {
            Self.logger.warning("chosen microphone refused; using the default")
        }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate.isFinite,
              (8_000...192_000).contains(format.sampleRate),
              format.channelCount > 0 else {
            throw MeetingAudioCaptureError.microphoneUnavailable(
                "Unsupported input format (\(Int(format.sampleRate)) Hz, \(format.channelCount) ch)."
            )
        }

        let resolvedAECActive = aecActive
        let newRing = MeetingAudioRingBuffer(capacity: Int(format.sampleRate * 15), sampleRate: format.sampleRate)
        let newResampler = try MeetingPCMResampler(inputRate: format.sampleRate, maxBlockFrames: 16_384)
        ringState.withLock { state in
            state.rawRing = newRing
            state.rawSampleRate = format.sampleRate
            state.aecActive = resolvedAECActive
            state.outputReachesTheRoom = reachesTheRoom
            state.lastFrameNs = MeetingHostTimeClock.nowNs()
        }
        drainLock.withLock {
            resampler = newResampler
        }

        let targetRing = newRing
        let useChannelZeroOnly = resolvedAECActive
        let ringStateLock = self.ringState
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { block, when in
            let frameLength = Int(block.frameLength)
            guard frameLength > 0, let channelData = block.floatChannelData else { return }
            let channelCount = Int(block.format.channelCount)
            guard channelCount > 0 else { return }

            let hostNs = when.isHostTimeValid ? MeetingHostTimeClock.toNs(when.hostTime) : MeetingHostTimeClock.nowNs()
            let selectedChannel: Int
            if channelCount == 1 || useChannelZeroOnly {
                selectedChannel = 0
            } else {
                var bestChannel = 0
                var bestMag: Float = 0
                for ch in 0..<channelCount {
                    let buf = UnsafeBufferPointer(start: channelData[ch], count: frameLength)
                    let mag = vDSP.maximumMagnitude(buf)
                    if mag.isFinite, mag > bestMag {
                        bestMag = mag
                        bestChannel = ch
                    }
                }
                selectedChannel = bestChannel
            }

            let samples = UnsafeBufferPointer(start: channelData[selectedChannel], count: frameLength)
            targetRing.push(samples, hostTimeNs: hostNs)
            let rms = vDSP.rootMeanSquare(samples)
            let safeRMS = rms.isFinite ? rms : 0
            ringStateLock.withLock {
                $0.latestRMS = safeRMS
                $0.lastFrameNs = MeetingHostTimeClock.nowNs()
            }
        }

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.restartIfNoLongerListening()
        }

        self.engine = engine
        self.input = input
        startedFormat = format
        listenForVoiceModeLocked()

        engine.prepare()
        do {
            try engine.start()
            Self.logger.info("mic started rate=\(Int(format.sampleRate), privacy: .public) ch=\(format.channelCount, privacy: .public) aec=\(aecActive, privacy: .public)")
        } catch {
            tearDownEngineLocked()
            throw MeetingAudioCaptureError.microphoneUnavailable(error.localizedDescription)
        }
    }

    /// macOS also reports a change right after every start that changed nothing. Reopening for that one loses half
    /// a second of speech, every two seconds. A change that matters stops the engine, gives it another format, or is a call
    /// turning on voice mode, in which this microphone would go on but faintly.
    private func restartIfNoLongerListening() {
        stateQueue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
            guard let self, let engine = self.engine, let input = self.input else { return }
            let isFaint = !input.isVoiceProcessingEnabled && self.microphone.map(MeetingCoreAudioHelpers.isInVoiceMode) == true
            if engine.isRunning, input.outputFormat(forBus: 0) == self.startedFormat, !isFaint { return }
            self.scheduleRestart()
        }
    }

    /// The engine is not told when a call turns on voice mode; the microphone's channels are.
    private func listenForVoiceModeLocked() {
        guard let microphone else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.restartIfNoLongerListening() }
        var address = Self.channelsAddress
        if AudioObjectAddPropertyListenerBlock(microphone, &address, stateQueue, block) == noErr { channelsListener = block }
    }

    private static let channelsAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Whether some other app has the microphone in voice mode. After Rasc was in it too, the microphone
    /// takes a moment to leave, and Rasc must not take its own trace for a call's.
    private func callHasVoiceMode(on microphone: AudioDeviceID) -> Bool {
        let deadline = ContinuousClock.now + (leftVoiceMode ? Self.voiceModeSettles : .zero)
        leftVoiceMode = false
        while MeetingCoreAudioHelpers.isInVoiceMode(microphone) {
            guard ContinuousClock.now < deadline else { return true }
            usleep(20_000)
        }
        return false
    }

    private func tearDownEngineLocked() {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        if let channelsListener, let microphone {
            var address = Self.channelsAddress
            AudioObjectRemovePropertyListenerBlock(microphone, &address, stateQueue, channelsListener)
            self.channelsListener = nil
        }
        input?.removeTap(onBus: 0)
        engine?.stop()
        if input?.isVoiceProcessingEnabled == true {
            try? input?.setVoiceProcessingEnabled(false)
            leftVoiceMode = true
        }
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
        // Headphones plugged in or out: the microphone starts or stops hearing the others.
        address.mSelector = kAudioHardwarePropertyDefaultOutputDevice
        let outputBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            let reachesTheRoom = MeetingCoreAudioHelpers.outputReachesTheRoom()
            self?.ringState.withLock { $0.outputReachesTheRoom = reachesTheRoom }
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, stateQueue, outputBlock
        ) == noErr {
            outputListener = outputBlock
        }
    }

    private func removeDefaultInputListenerLocked() {
        if let outputListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, stateQueue, outputListener
            )
            self.outputListener = nil
        }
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
                    self.onEvent(.warning(code: "mic_restart_rate_limited"))
                    let remaining = Self.minRestartCooldown - last.duration(to: now)
                    let delayMs = max(
                        100,
                        Int(Double(remaining.components.seconds) * 1_000.0 + Double(remaining.components.attoseconds) / 1e15)
                    )
                    self.scheduleRestartAfter(milliseconds: delayMs)
                    return
                }
                self.pendingRestartWorkItem = nil
                self.isRestarting = true
                self.lastRestartAt = now
                self.ringState.withLock { $0.deviceChangeCount &+= 1 }
                self.onEvent(.deviceChanged(track: .you))
                Self.logger.info("mic restarting after device or config change")
                self.drainToOutputRing(finish: true)
                self.tearDownEngineLocked()
                self.stateQueue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                    guard let self else { return }
                    defer { self.isRestarting = false }
                    guard self.isRunning else { return }
                    do {
                        try self.startEngineLocked()
                        self.failedRestarts = 0
                    } catch {
                        // Headphones that are still connecting refuse for a moment, so try again.
                        self.failedRestarts += 1
                        Self.logger.warning("mic restart failed attempt=\(self.failedRestarts, privacy: .public)")
                        if self.failedRestarts == 2 { self.onEvent(.warning(code: "mic_restart_failed")) }
                        self.scheduleRestartAfter(milliseconds: MeetingAudioCapture.restartRetryMs(afterFailures: self.failedRestarts))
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

// MARK: - MeetingSystemSource (Core Audio Process Tap)

final class MeetingSystemSource: @unchecked Sendable {
    private static let logger = Logger(subsystem: "app.rasc", category: "MeetingAudioCapture")
    private static let restartDebounce: DispatchTimeInterval = .milliseconds(400)

    private struct IOState {
        var rawRing: MeetingAudioRingBuffer
        var mixScratch: [Float]
        var rawSampleRate: Double
        var tapChannelCount: Int = 2
        var rateMonitor: MeetingSampleRateMonitor
        var pendingRateNotice: MeetingSampleRateMonitor.RateChange?
        var latestRMS: Float = 0
        var lastFrameNs: UInt64 = 0
        /// When to look again whether the tap has gone quiet for no reason.
        var nextStallCheckNs: UInt64 = 0
        var deviceChangeCount: UInt64 = 0
    }

    private let outputRing: MeetingAudioRingBuffer
    private let onEvent: @Sendable (MeetingAudioCaptureEvent) -> Void
    private let callbackQueue = DispatchQueue(label: "app.rasc.meeting.system.io", qos: .userInteractive)
    private let stateQueue = DispatchQueue(label: "app.rasc.meeting.system.state")

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var outputDeviceListener: AudioObjectPropertyListenerBlock?
    private var pendingRestartWorkItem: DispatchWorkItem?
    private var isRunning = false
    private var isRestarting = false
    private var failedRestarts = 0
    private var isDenied = false
    private let checkPermission: @Sendable () -> MeetingSystemAudioCheck.Verdict
    private let checkQueue = DispatchQueue(label: "app.rasc.meeting.system.check", qos: .userInitiated)
    /// While refused, how often to look again, so allowing Rasc in Settings takes effect by itself.
    private static let deniedRecheckInterval: DispatchTimeInterval = .seconds(2)
    private static let answerLimit: DispatchTimeInterval = .seconds(10)
    /// A tap rests while nothing plays. While something does, this long without sound means it is dead.
    static let stalledAfterNs: UInt64 = 5_000_000_000
    private static let stallRetryNs: UInt64 = 30_000_000_000
    private let isSoundPlaying: @Sendable () -> Bool

    // Lock order: stateQueue -> drainLock -> ioState
    private let drainLock = OSAllocatedUnfairLock()
    private let ioState: OSAllocatedUnfairLock<IOState>
    private var resampler: MeetingPCMResampler?

    init(
        outputRing: MeetingAudioRingBuffer,
        checkPermission: @escaping @Sendable () -> MeetingSystemAudioCheck.Verdict = MeetingSystemAudioCheck.run,
        isSoundPlaying: @escaping @Sendable () -> Bool = {
            CallAudioProcesses.snapshot().contains { $0.playsAudio && $0.bundleID != Bundle.main.bundleIdentifier }
        },
        onEvent: @escaping @Sendable (MeetingAudioCaptureEvent) -> Void
    ) {
        self.outputRing = outputRing
        self.checkPermission = checkPermission
        self.isSoundPlaying = isSoundPlaying
        self.onEvent = onEvent
        self.ioState = OSAllocatedUnfairLock(
            initialState: IOState(
                rawRing: MeetingAudioRingBuffer(capacity: 48_000 * 15, sampleRate: 48_000),
                mixScratch: [Float](repeating: 0, count: 16_384),
                rawSampleRate: 48_000,
                rateMonitor: MeetingSampleRateMonitor(initialSampleRate: 48_000)
            )
        )
    }

    /// A tap that cannot start is tried again like one that is lost: the microphone's side goes on meanwhile.
    /// It goes on too while macOS asks whether Rasc may record this Mac's sound, or never answers.
    func start() {
        let hasAnswered = OSAllocatedUnfairLock(initialState: false)
        let onEvent = self.onEvent
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.answerLimit) {
            if !hasAnswered.withLock({ $0 }) { onEvent(.warning(code: "system_tap_restart_failed")) }
        }
        stateQueue.async { [self] in
            defer { hasAnswered.withLock { $0 = true } }
            guard !isRunning else { return }
            isRunning = true
            installDefaultOutputListenerLocked()
            do {
                try startTapLocked()
            } catch {
                tearDownTapLocked()
                onEvent(.warning(code: "system_tap_restart_failed"))
                failedRestarts = 2
                retryAfterFailureLocked()
            }
        }
        verifyPermission()
    }

    private func retryAfterFailureLocked() {
        let retry = DispatchWorkItem { [weak self] in self?.scheduleRestart() }
        pendingRestartWorkItem = retry
        stateQueue.asyncAfter(
            deadline: .now() + .milliseconds(MeetingAudioCapture.restartRetryMs(afterFailures: failedRestarts)), execute: retry
        )
    }

    /// Whether to look into a tap that delivers nothing. True once per interval.
    func reportsStall(at now: UInt64) -> Bool {
        ioState.withLock { state in
            guard state.lastFrameNs > 0, now > state.lastFrameNs + Self.stalledAfterNs, now >= state.nextStallCheckNs else { return false }
            state.nextStallCheckNs = now + Self.stalledAfterNs
            return true
        }
    }

    private func reopenIfStalled() {
        guard reportsStall(at: MeetingHostTimeClock.nowNs()) else { return }
        stateQueue.async { [weak self] in
            guard let self, self.isRunning, !self.isRestarting, self.failedRestarts == 0, self.isSoundPlaying() else { return }
            self.ioState.withLock { $0.nextStallCheckNs = MeetingHostTimeClock.nowNs() + Self.stallRetryNs }
            Self.logger.warning("system tap stopped delivering; reattaching it")
            self.scheduleRestart()
        }
    }

    /// The tap starts either way; this only decides whether to say that Others can't be heard.
    private func verifyPermission() {
        checkQueue.async { [weak self] in
            guard let self, self.stateQueue.sync(execute: { self.isRunning }) else { return }
            let verdict = self.checkPermission()
            self.stateQueue.async { [weak self] in
                self?.applyLocked(verdict)
            }
        }
    }

    private func applyLocked(_ verdict: MeetingSystemAudioCheck.Verdict) {
        guard isRunning else { return }
        switch verdict {
        case .allowed:
            guard isDenied else { return }
            isDenied = false
            Self.logger.info("system audio allowed during the meeting")
            // A tap created while refused can stay silent, so take a new one.
            onEvent(.systemAudioAllowed)
            scheduleRestart()
        case .denied:
            if !isDenied {
                isDenied = true
                Self.logger.warning("system audio refused by macOS")
                onEvent(.systemAudioDenied)
            }
            recheckLater()
        case .inconclusive:
            Self.logger.warning("system audio permission check could not run")
            if isDenied { recheckLater() }
        }
    }

    private func recheckLater() {
        stateQueue.asyncAfter(deadline: .now() + Self.deniedRecheckInterval) { [weak self] in
            guard let self, self.isRunning else { return }
            self.verifyPermission()
        }
    }

    func stop() {
        MeetingAudioCapture.close(on: stateQueue) { [self] in
            isRunning = false
            isDenied = false
            pendingRestartWorkItem?.cancel()
            pendingRestartWorkItem = nil
            removeDefaultOutputListenerLocked()
            tearDownTapLocked()
        }
    }

    #if DEBUG
    /// Queues raw audio as the IOProc would, without creating a process tap.
    func pushRawForTesting(_ samples: [Float]) {
        ioState.withLock { $0.rawRing }.push(samples, hostTimeNs: MeetingHostTimeClock.nowNs())
    }

    func deliverForTesting(at now: UInt64) { ioState.withLock { $0.lastFrameNs = now } }
    #endif

    func drainToOutputRing(finish: Bool = false) {
        if !finish { reopenIfStalled() }
        drainLock.withLock {
            let drained = ioState.withLock { state -> (
                rawRing: MeetingAudioRingBuffer,
                currentRate: Double,
                rateNotice: MeetingSampleRateMonitor.RateChange?
            ) in
                let result = (
                    state.rawRing,
                    state.rawSampleRate,
                    state.pendingRateNotice
                )
                state.pendingRateNotice = nil
                return result
            }

            // Switch the resampler off the real-time IOProc thread BEFORE draining buffered audio.
            if resampler == nil || resampler?.inputRate != drained.currentRate {
                resampler = try? MeetingPCMResampler(inputRate: drained.currentRate, maxBlockFrames: 16_384)
            }

            if let notice = drained.rateNotice {
                Self.logger.info("system sample rate changed from=\(Int(notice.from), privacy: .public) to=\(Int(notice.to), privacy: .public)")
                onEvent(.systemRateChanged(from: notice.from, to: notice.to))
            }

            while let popped = drained.rawRing.pop(maxCount: 16_384) {
                guard let activeResampler = resampler else { continue }
                do {
                    let converted = try activeResampler.convert(popped.samples)
                    if !converted.isEmpty {
                        outputRing.push(converted, hostTimeNs: popped.startHostTimeNs)
                    }
                } catch {
                    onEvent(.warning(code: "system_resample_error"))
                }
            }
            if finish, let activeResampler = resampler {
                if let tail = try? activeResampler.finish(), !tail.isEmpty {
                    outputRing.push(tail, hostTimeNs: MeetingHostTimeClock.nowNs())
                }
                // End-of-stream is terminal for the converter: the next drain needs a new one,
                // even when the next device runs at the same sample rate.
                resampler = nil
            }
        }
    }

    func metricsSnapshot() -> (
        rms: Float,
        sampleRate: Double,
        rateChanges: UInt64,
        overflows: UInt64,
        outputDeviceChanges: UInt64
    ) {
        let now = MeetingHostTimeClock.nowNs()
        let io = ioState.withLock { state in
            (
                // A tap may stop delivering when nothing plays: the last level heard is then over.
                now > state.lastFrameNs + 1_000_000_000 ? 0 : state.latestRMS,
                state.rawSampleRate,
                state.rateMonitor.rateChangeCount,
                state.rawRing.stats().overflowSamples,
                state.deviceChangeCount
            )
        }
        return (io.0, io.1, io.2, io.3 &+ outputRing.stats().overflowSamples, io.4)
    }

    private func startTapLocked() throws {
        tearDownTapLocked()

        guard let ownProcessObject = MeetingCoreAudioHelpers.ownProcessObjectID() else {
            throw MeetingAudioCaptureError.systemTapFailed("Could not translate own PID to Core Audio process object.")
        }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [ownProcessObject])
        description.name = "Rasc Meeting Audio Tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        let tapUUID = UUID()
        description.uuid = tapUUID

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &createdTapID)
        guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
            Self.logger.error("AudioHardwareCreateProcessTap failed status=\(tapStatus, privacy: .public)")
            throw MeetingAudioCaptureError.systemTapFailed("AudioHardwareCreateProcessTap failed (OSStatus \(tapStatus)).")
        }
        tapID = createdTapID

        let tapFormat = MeetingCoreAudioHelpers.tapFormat(for: createdTapID)
        let tapFormatRate = tapFormat?.mSampleRate
        let tapChannels = max(1, Int(tapFormat?.mChannelsPerFrame ?? 2))

        guard let outputDeviceID = MeetingCoreAudioHelpers.defaultDeviceID(output: true),
              let outputUID = MeetingCoreAudioHelpers.deviceUID(for: outputDeviceID) else {
            tearDownTapLocked()
            throw MeetingAudioCaptureError.systemTapFailed("Could not determine default output device UID.")
        }

        let aggregateUID = "app.rasc.meeting.tap.\(UUID().uuidString)"
        let aggregateDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Rasc Meeting System Tap Aggregate",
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
            Self.logger.error("AudioHardwareCreateAggregateDevice failed status=\(aggStatus, privacy: .public)")
            tearDownTapLocked()
            throw MeetingAudioCaptureError.systemTapFailed("AudioHardwareCreateAggregateDevice failed (OSStatus \(aggStatus)).")
        }
        aggregateDeviceID = createdAggregateID

        let nominalRate = MeetingCoreAudioHelpers.nominalSampleRate(for: createdAggregateID)
        let fallbackRate = (tapFormatRate.flatMap { $0.isFinite && (8_000...192_000).contains($0) ? $0 : nil }) ?? 48_000
        let sampleRate = nominalRate ?? fallbackRate

        let newRing = MeetingAudioRingBuffer(capacity: Int(sampleRate * 15), sampleRate: sampleRate)
        let newResampler = try MeetingPCMResampler(inputRate: sampleRate, maxBlockFrames: 16_384)
        ioState.withLock { state in
            state.rawRing = newRing
            state.rawSampleRate = sampleRate
            state.tapChannelCount = tapChannels
            state.rateMonitor.reset(activeSampleRate: sampleRate)
            state.lastFrameNs = MeetingHostTimeClock.nowNs()
            state.pendingRateNotice = nil
        }
        drainLock.withLock {
            resampler = newResampler
        }

        Self.logger.info("system tap configured tapRate=\(Int(tapFormatRate ?? 0), privacy: .public) aggRate=\(Int(nominalRate ?? 0), privacy: .public) ch=\(tapChannels, privacy: .public) activeRate=\(Int(sampleRate), privacy: .public)")

        var createdIOProcID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(
            &createdIOProcID,
            createdAggregateID,
            callbackQueue
        ) { [weak self] _, inInputData, inInputTime, _, _ in
            self?.handleIOProc(inInputData: inInputData, inInputTime: inInputTime)
        }
        guard ioStatus == noErr, let createdIOProcID else {
            Self.logger.error("AudioDeviceCreateIOProcIDWithBlock failed status=\(ioStatus, privacy: .public)")
            tearDownTapLocked()
            throw MeetingAudioCaptureError.systemTapFailed("AudioDeviceCreateIOProcIDWithBlock failed (OSStatus \(ioStatus)).")
        }
        ioProcID = createdIOProcID

        let startStatus = AudioDeviceStart(createdAggregateID, createdIOProcID)
        guard startStatus == noErr else {
            Self.logger.error("AudioDeviceStart failed status=\(startStatus, privacy: .public)")
            tearDownTapLocked()
            throw MeetingAudioCaptureError.systemTapFailed("AudioDeviceStart failed (OSStatus \(startStatus)).")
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
            hostNs = MeetingHostTimeClock.toNs(inInputTime.pointee.mHostTime)
        } else {
            hostNs = MeetingHostTimeClock.nowNs()
        }

        let bufferListBox = UncheckedSendableBox(value: bufferList)
        ioState.withLock { state in
            // Extract ONLY the tap's trailing stream; never mix headset mic inputs into Others.
            let frameCount = state.mixScratch.withUnsafeMutableBufferPointer { dst in
                MeetingTapStreamExtractor.downmixToMono(
                    bufferList: bufferListBox.value,
                    tapChannelCount: state.tapChannelCount,
                    destination: dst
                )
            }
            guard frameCount > 0 else { return }

            var rms: Float = 0
            state.mixScratch.withUnsafeBufferPointer { dst in
                guard let dstBase = dst.baseAddress else { return }
                vDSP_rmsqv(dstBase, 1, &rms, vDSP_Length(frameCount))
                state.rawRing.push(UnsafeBufferPointer(start: dstBase, count: frameCount), hostTimeNs: hostNs)
            }
            state.latestRMS = rms.isFinite ? rms : 0
            state.lastFrameNs = MeetingHostTimeClock.nowNs()

            // Measure real delivered sample rate from host time (zero allocation on IOProc thread).
            // Resampler recreation happens off-thread on the next `drainToOutputRing()`.
            if let change = state.rateMonitor.observe(frames: frameCount, hostTimeNs: hostNs) {
                state.rawSampleRate = change.to
                state.rawRing.updateSampleRate(change.to)
                state.pendingRateNotice = change
            }
        }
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
                self.ioState.withLock { $0.deviceChangeCount &+= 1 }
                self.onEvent(.deviceChanged(track: .others))
                Self.logger.info("system tap reattaching after default output change")
                self.drainToOutputRing(finish: true)
                self.tearDownTapLocked()
                self.stateQueue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                    guard let self else { return }
                    defer { self.isRestarting = false }
                    guard self.isRunning else { return }
                    do {
                        try self.startTapLocked()
                        self.failedRestarts = 0
                    } catch {
                        self.failedRestarts += 1
                        Self.logger.warning("system tap reattach failed attempt=\(self.failedRestarts, privacy: .public)")
                        if self.failedRestarts == 2 { self.onEvent(.warning(code: "system_tap_restart_failed")) }
                        self.retryAfterFailureLocked()
                    }
                }
            }
            self.pendingRestartWorkItem = workItem
            self.stateQueue.asyncAfter(deadline: .now() + Self.restartDebounce, execute: workItem)
        }
    }
}

private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
}

// MARK: - MeetingAudioCapture Coordinator

/// Coordinates dual-track in-memory meeting audio capture (`you` via microphone + `others` via
/// Core Audio process tap). Zero audio is ever written to disk.
final class MeetingAudioCapture: @unchecked Sendable {
    static let outputSampleRate: Double = 16_000
    /// System sleep (including lid close) ends a meeting; the display turning off does not.
    static let sleepNotification = NSWorkspace.willSleepNotification
    static let outputRingCapacityFrames: Int = 16_000 * 30 // ~1.92 MB per track

    /// Quick at first, for headphones that are connecting, then every 8 s for as long as the meeting runs.
    static func restartRetryMs(afterFailures count: Int) -> Int {
        min(8_000, 250 << min(5, max(0, count - 1)))
    }

    /// Closing is immediate, unless macOS holds an audio call: the queue then closes once it is let go,
    /// and nobody waits for that.
    static func close(on queue: DispatchQueue, _ work: @escaping @Sendable () -> Void) {
        let item = DispatchWorkItem(block: work)
        queue.async(execute: item)
        _ = item.wait(timeout: .now() + .milliseconds(1_500))
    }

    private struct CoordinatorState: Sendable {
        var isRunning = false
        var didEmitSleep = false
        var micSource: MeetingMicSource?
        var systemSource: MeetingSystemSource?
        var micOutputRing: MeetingAudioRingBuffer?
        var systemOutputRing: MeetingAudioRingBuffer?
        var sleepObservers: [UncheckedSendableBox<any NSObjectProtocol>] = []
        var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)?
    }

    private let state = OSAllocatedUnfairLock(initialState: CoordinatorState())

    var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)? {
        get { state.withLock { $0.onEvent } }
        set { state.withLock { $0.onEvent = newValue } }
    }

    deinit {
        stop()
    }

    static func microphonePermissionStatus() -> MeetingMicrophonePermissionStatus {
        MeetingMicSource.permissionStatus()
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func start(aecEnabled: Bool = true) async throws {
        try await MeetingMicSource.ensureMicrophonePermission()
        try Task.checkCancellation()

        let alreadyRunning = state.withLock { $0.isRunning }
        if alreadyRunning { return }

        let micRing = MeetingAudioRingBuffer(capacity: Self.outputRingCapacityFrames, sampleRate: Self.outputSampleRate)
        let systemRing = MeetingAudioRingBuffer(capacity: Self.outputRingCapacityFrames, sampleRate: Self.outputSampleRate)

        let eventForwarder: @Sendable (MeetingAudioCaptureEvent) -> Void = { [weak self] event in
            self?.emit(event)
        }

        let mic = MeetingMicSource(outputRing: micRing, aecEnabled: aecEnabled, onEvent: eventForwarder)
        let system = MeetingSystemSource(outputRing: systemRing, onEvent: eventForwarder)

        try mic.start()
        system.start()

        let center = NSWorkspace.shared.notificationCenter
        let willSleep = UncheckedSendableBox(value: center.addObserver(
            forName: Self.sleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emitSleepOnce()
        })

        state.withLock { s in
            s.isRunning = true
            s.didEmitSleep = false
            s.micSource = mic
            s.systemSource = system
            s.micOutputRing = micRing
            s.systemOutputRing = systemRing
            s.sleepObservers = [willSleep]
        }
    }

    func stop() {
        let resources = state.withLock { s -> (MeetingMicSource?, MeetingSystemSource?, [UncheckedSendableBox<any NSObjectProtocol>]) in
            let result = (s.micSource, s.systemSource, s.sleepObservers)
            s.isRunning = false
            s.micSource = nil
            s.systemSource = nil
            s.sleepObservers = []
            return result
        }

        let center = NSWorkspace.shared.notificationCenter
        for observer in resources.2 {
            center.removeObserver(observer.value)
        }

        resources.0?.stop()
        resources.1?.stop()
        resources.0?.drainToOutputRing(finish: true)
        resources.1?.drainToOutputRing(finish: true)
    }

    /// Resamples queued raw audio off the real-time callbacks and returns any available 16 kHz chunks.
    func drainChunks() -> [MeetingAudioChunk] {
        let refs = state.withLock { s in
            (s.micSource, s.systemSource, s.micOutputRing, s.systemOutputRing)
        }
        refs.0?.drainToOutputRing()
        refs.1?.drainToOutputRing()

        var chunks: [MeetingAudioChunk] = []
        if let micPop = refs.2?.pop(), !micPop.samples.isEmpty {
            chunks.append(
                MeetingAudioChunk(
                    track: .you,
                    samples: micPop.samples,
                    startHostTimeNs: micPop.startHostTimeNs,
                    sampleRate: micPop.sampleRate
                )
            )
        }
        if let sysPop = refs.3?.pop(), !sysPop.samples.isEmpty {
            chunks.append(
                MeetingAudioChunk(
                    track: .others,
                    samples: sysPop.samples,
                    startHostTimeNs: sysPop.startHostTimeNs,
                    sampleRate: sysPop.sampleRate
                )
            )
        }
        return chunks
    }

    func metricsSnapshot() -> MeetingAudioCaptureMetrics {
        let refs = state.withLock { s in
            (s.micSource, s.systemSource)
        }
        let source = refs.0?.metricsSnapshot()
        let mic = source ?? (rms: 0, sampleRate: 0, overflows: 0, deviceChanges: 0, aecActive: false, outputReachesTheRoom: true)
        let sys = refs.1?.metricsSnapshot() ?? (
            rms: 0,
            sampleRate: 0,
            rateChanges: 0,
            overflows: 0,
            outputDeviceChanges: 0
        )
        return MeetingAudioCaptureMetrics(
            micRMS: mic.rms,
            systemRMS: sys.rms,
            micSampleRate: mic.sampleRate,
            systemSampleRate: sys.sampleRate,
            systemRateChanges: sys.rateChanges,
            micOverflows: mic.overflows,
            systemOverflows: sys.overflows,
            micDeviceChanges: mic.deviceChanges,
            outputDeviceChanges: sys.outputDeviceChanges,
            aecActive: mic.aecActive,
            outputReachesTheRoom: source?.outputReachesTheRoom
        )
    }

    private func emit(_ event: MeetingAudioCaptureEvent) {
        let handler = state.withLock { $0.onEvent }
        handler?(event)
    }

    private func emitSleepOnce() {
        let handler: (@Sendable (MeetingAudioCaptureEvent) -> Void)? = state.withLock { s in
            guard s.isRunning, !s.didEmitSleep else { return nil }
            s.didEmitSleep = true
            return s.onEvent
        }
        handler?(.systemWillSleep)
    }
}
