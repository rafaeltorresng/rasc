import CoreAudio
import Foundation
import os

/// Asks Core Audio whether this app may record system audio.
///
/// macOS has no public query for "System Audio Recording Only", and a refused tap delivers zeros
/// instead of an error. Silence is therefore ambiguous: a quiet call looks exactly like a refusal.
/// This check removes the ambiguity: it plays a signal of its own, far below hearing, and looks for
/// it on a tap of this process only. Nothing from other apps is read, and nothing is kept.
enum MeetingSystemAudioCheck {
    enum Verdict: Equatable, Sendable {
        case allowed
        case denied
        /// The check itself could not run. Never reported as a refusal.
        case inconclusive
    }

    /// About -80 dBFS: inaudible, and a hundred times above the detection floor.
    static let signalAmplitude: Float = 0.0001
    static let detectionFloor: Float = 0.000_001
    /// An allowed tap returns the signal within about 80 ms.
    static let timeout: TimeInterval = 1.0
    static let minimumSilentBuffers = 40

    static func verdict(peak: Float, buffers: Int) -> Verdict {
        if peak > detectionFloor { return .allowed }
        return buffers >= minimumSilentBuffers ? .denied : .inconclusive
    }

    private struct Reading {
        var peak: Float = 0
        var buffers = 0
    }

    /// Blocks for up to `timeout`; call it off the main thread.
    static func run() -> Verdict {
        guard let process = MeetingCoreAudioHelpers.ownProcessObjectID(),
              let output = MeetingCoreAudioHelpers.defaultDeviceID(output: true),
              let outputUID = MeetingCoreAudioHelpers.deviceUID(for: output)
        else { return .inconclusive }

        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.name = "Rasc System Audio Check"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.uuid = UUID()

        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return .inconclusive }
        defer { AudioHardwareDestroyProcessTap(tap) }

        // Without auto-start: the tapped process is this one, and it only starts playing below.
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Rasc System Audio Check",
            kAudioAggregateDeviceUIDKey: "app.rasc.meeting.check.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregate) == noErr
        else { return .inconclusive }
        defer { AudioHardwareDestroyAggregateDevice(aggregate) }

        let reading = OSAllocatedUnfairLock(initialState: Reading())
        let tapChannels = max(1, Int(MeetingCoreAudioHelpers.tapFormat(for: tap)?.mChannelsPerFrame ?? 2))
        let queue = DispatchQueue(label: "app.rasc.meeting.check.io", qos: .userInitiated)
        var ioProc: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, queue, { _, input, _, output, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = max(1, Int(buffer.mNumberChannels))
                for index in 0..<(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) {
                    samples[index] = (index / channels) % 96 < 48 ? signalAmplitude : -signalAmplitude
                }
            }
            // Only the tap's trailing stream: a headset's microphone is also an input here.
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var peak: Float = 0
            if let last = inputs.last, Int(last.mNumberChannels) == tapChannels,
               let samples = last.mData?.assumingMemoryBound(to: Float.self) {
                for index in 0..<(Int(last.mDataByteSize) / MemoryLayout<Float>.size) {
                    peak = max(peak, abs(samples[index]))
                }
            }
            let loudest = peak
            reading.withLock {
                $0.peak = max($0.peak, loudest)
                $0.buffers += 1
            }
        }) == noErr, let ioProc else { return .inconclusive }
        defer {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        guard AudioDeviceStart(aggregate, ioProc) == noErr else { return .inconclusive }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
            if reading.withLock({ $0.peak }) > detectionFloor { return .allowed }
        }
        let final = reading.withLock { $0 }
        return verdict(peak: final.peak, buffers: final.buffers)
    }
}
