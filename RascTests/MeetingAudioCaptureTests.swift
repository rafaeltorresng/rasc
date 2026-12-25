import CoreAudio
import AppKit
import Foundation
import Testing
@testable import Rasc

@Suite
struct MeetingAudioCaptureTests {
    @Test
    func onlySpeakersPutTheOthersInTheRoom() {
        func room(_ transport: UInt32, _ source: UInt32? = nil, _ uid: String = "") -> Bool {
            MeetingCoreAudioHelpers.outputReachesTheRoom(transport: transport, source: source, uid: uid)
        }
        #expect(room(kAudioDeviceTransportTypeBuiltIn, 0x6973_706B, "BuiltInSpeakerDevice"))
        #expect(!room(kAudioDeviceTransportTypeBuiltIn, 0x6864_706E))
        #expect(!room(kAudioDeviceTransportTypeBuiltIn, nil, "BuiltInHeadphoneOutputDevice"))
        #expect(!room(kAudioDeviceTransportTypeBluetooth))
        #expect(room(kAudioDeviceTransportTypeHDMI))
    }

    @Test
    func voiceModeIsOnlyJoinedWhenACallAlreadyTurnedItOn() {
        // As a browser call leaves it: macOS's own mode would make this person faint to everyone in the call.
        #expect(!MeetingCoreAudioHelpers.isInVoiceMode(transport: kAudioDeviceTransportTypeBuiltIn, inputChannels: 1))
        #expect(MeetingCoreAudioHelpers.isInVoiceMode(transport: kAudioDeviceTransportTypeBuiltIn, inputChannels: 3))
        // A stereo interface always has two channels.
        #expect(!MeetingCoreAudioHelpers.isInVoiceMode(transport: kAudioDeviceTransportTypeUSB, inputChannels: 2))
        #expect(!MeetingCoreAudioHelpers.isInVoiceMode(transport: kAudioDeviceTransportTypeBuiltIn, inputChannels: 0))
    }

    // MARK: - Helpers

    private func makeAudioBufferList(buffers: [AudioBuffer]) -> UnsafeMutablePointer<AudioBufferList> {
        let count = max(1, buffers.count)
        let byteSize = MemoryLayout<AudioBufferList>.size + (count - 1) * MemoryLayout<AudioBuffer>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: byteSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        let listPtr = raw.assumingMemoryBound(to: AudioBufferList.self)
        listPtr.pointee.mNumberBuffers = UInt32(buffers.count)
        let ablPointer = UnsafeMutableAudioBufferListPointer(listPtr)
        for (index, buffer) in buffers.enumerated() {
            ablPointer[index] = buffer
        }
        return listPtr
    }

    private func makeSine(frequency: Double, sampleRate: Double, durationSeconds: Double) -> [Float] {
        let count = Int(sampleRate * durationSeconds)
        return (0..<count).map { index in
            let t = Double(index) / sampleRate
            return Float(sin(2.0 * .pi * frequency * t) * 0.5)
        }
    }

    // MARK: - Ring Buffer

    @Test
    func ringBufferWrapAroundAndHostTimePreservation() {
        let ring = MeetingAudioRingBuffer(capacity: 8, sampleRate: 1_000) // 1 ms per sample
        ring.push([1, 2, 3, 4, 5], hostTimeNs: 10_000_000)
        #expect(ring.availableCount == 5)

        let firstPop = ring.pop(maxCount: 3)
        #expect(firstPop?.samples == [1, 2, 3])
        #expect(firstPop?.startHostTimeNs == 10_000_000)
        #expect(firstPop?.droppedBeforeThisPop == 0)

        // Wraps past capacity edge (head = 3, count = 2, write 5 more -> indices 5..7 then 0..1).
        ring.push([6, 7, 8, 9, 10], hostTimeNs: 15_000_000)
        #expect(ring.availableCount == 7)

        let secondPop = ring.pop()
        #expect(secondPop?.samples == [4, 5, 6, 7, 8, 9, 10])
        #expect(secondPop?.startHostTimeNs == 13_000_000)
        #expect(ring.availableCount == 0)
        #expect(ring.pop() == nil)
    }

    @Test
    func ringBufferOverflowAndOversizedWrite() {
        let ring = MeetingAudioRingBuffer(capacity: 4, sampleRate: 1_000)
        let droppedNone = ring.push([1, 2, 3], hostTimeNs: 1_000_000)
        #expect(droppedNone == 0)

        // Exceeds capacity by 2: drops [1, 2], keeps [3, 4, 5, 6].
        let dropped = ring.push([4, 5, 6], hostTimeNs: 4_000_000)
        #expect(dropped == 2)

        let popped = ring.pop()
        #expect(popped?.samples == [3, 4, 5, 6])
        #expect(popped?.startHostTimeNs == 3_000_000)
        #expect(popped?.droppedBeforeThisPop == 2)

        // Single write larger than capacity keeps newest `capacity` samples.
        let oversizedDropped = ring.push([10, 11, 12, 13, 14, 15], hostTimeNs: 10_000_000)
        #expect(oversizedDropped == 2)
        let oversizedPop = ring.pop()
        #expect(oversizedPop?.samples == [12, 13, 14, 15])
        #expect(oversizedPop?.startHostTimeNs == 12_000_000)

        let stats = ring.stats()
        #expect(stats.capacity == 4)
        #expect(stats.overflowSamples == 4)
        #expect(stats.overflowEvents == 2)
        #expect(stats.totalWrittenSamples == 12)
        #expect(stats.totalReadSamples == 8)
    }

    @Test
    func ringBufferClearResetsQueueAndPreservesCapacity() {
        let ring = MeetingAudioRingBuffer(capacity: 10, sampleRate: 16_000)
        ring.push([1, 2, 3, 4], hostTimeNs: 5_000_000)
        #expect(ring.availableCount == 4)

        ring.clear()
        #expect(ring.availableCount == 0)
        #expect(ring.pop() == nil)

        ring.push([9, 8], hostTimeNs: 99_000_000)
        let popped = ring.pop()
        #expect(popped?.samples == [9, 8])
        #expect(popped?.startHostTimeNs == 99_000_000)
    }

    // MARK: - Bug 1: Tap-only stream extraction

    @Test
    func tapChannelSelectionIgnoresLeadingInputStreams() {
        // Non-interleaved aggregate: [headsetMicCh0, tapCh0, tapCh1]
        #expect(
            MeetingTapStreamExtractor.selectTapChannels(bufferChannelCounts: [1, 1, 1], tapChannelCount: 2) == [
                .init(bufferIndex: 1, startChannel: 0, channelCount: 1),
                .init(bufferIndex: 2, startChannel: 0, channelCount: 1),
            ]
        )
        // Mixed aggregate: [headsetMic (1 ch), tapStereo (2 ch interleaved)]
        #expect(
            MeetingTapStreamExtractor.selectTapChannels(bufferChannelCounts: [1, 2], tapChannelCount: 2) == [
                .init(bufferIndex: 1, startChannel: 0, channelCount: 2),
            ]
        )
        // Single over-wide interleaved buffer: [headsetMic, tapL, tapR]
        #expect(
            MeetingTapStreamExtractor.selectTapChannels(bufferChannelCounts: [3], tapChannelCount: 2) == [
                .init(bufferIndex: 0, startChannel: 1, channelCount: 2),
            ]
        )
        // Standard stereo interleaved tap only
        #expect(
            MeetingTapStreamExtractor.selectTapChannels(bufferChannelCounts: [2], tapChannelCount: 2) == [
                .init(bufferIndex: 0, startChannel: 0, channelCount: 2),
            ]
        )
        // Mono fallback when aggregate delivers fewer channels than tap requested
        #expect(
            MeetingTapStreamExtractor.selectTapChannels(bufferChannelCounts: [1], tapChannelCount: 2) == [
                .init(bufferIndex: 0, startChannel: 0, channelCount: 1),
            ]
        )
    }

    @Test
    func tapExtractionNonInterleavedIgnoresHeadsetMicBuffer() {
        let frames = 64
        var headsetMic = [Float](repeating: 100.0, count: frames)
        var tapLeft = [Float](repeating: 0.2, count: frames)
        var tapRight = [Float](repeating: 0.6, count: frames)
        var output = [Float](repeating: -999.0, count: frames)

        let written = headsetMic.withUnsafeMutableBufferPointer { micPtr in
            tapLeft.withUnsafeMutableBufferPointer { leftPtr in
                tapRight.withUnsafeMutableBufferPointer { rightPtr in
                    output.withUnsafeMutableBufferPointer { outPtr in
                        let byteCount = UInt32(frames * MemoryLayout<Float>.size)
                        let listPtr = makeAudioBufferList(buffers: [
                            AudioBuffer(mNumberChannels: 1, mDataByteSize: byteCount, mData: micPtr.baseAddress),
                            AudioBuffer(mNumberChannels: 1, mDataByteSize: byteCount, mData: leftPtr.baseAddress),
                            AudioBuffer(mNumberChannels: 1, mDataByteSize: byteCount, mData: rightPtr.baseAddress),
                        ])
                        defer { listPtr.deallocate() }
                        return MeetingTapStreamExtractor.downmixToMono(
                            bufferList: UnsafeMutableAudioBufferListPointer(listPtr),
                            tapChannelCount: 2,
                            destination: outPtr
                        )
                    }
                }
            }
        }

        #expect(written == frames)
        for sample in output {
            #expect(abs(sample - 0.4) < 1e-5)
        }
    }

    @Test
    func tapExtractionInterleavedAfterHeadsetMicIgnoresHeadsetMic() {
        let frames = 48
        var headsetMic = [Float](repeating: -75.0, count: frames)
        var tapInterleaved = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            tapInterleaved[i * 2] = 0.1
            tapInterleaved[i * 2 + 1] = 0.5
        }
        var output = [Float](repeating: -999.0, count: frames)

        let written = headsetMic.withUnsafeMutableBufferPointer { micPtr in
            tapInterleaved.withUnsafeMutableBufferPointer { tapPtr in
                output.withUnsafeMutableBufferPointer { outPtr in
                    let listPtr = makeAudioBufferList(buffers: [
                        AudioBuffer(
                            mNumberChannels: 1,
                            mDataByteSize: UInt32(frames * MemoryLayout<Float>.size),
                            mData: micPtr.baseAddress
                        ),
                        AudioBuffer(
                            mNumberChannels: 2,
                            mDataByteSize: UInt32(frames * 2 * MemoryLayout<Float>.size),
                            mData: tapPtr.baseAddress
                        ),
                    ])
                    defer { listPtr.deallocate() }
                    return MeetingTapStreamExtractor.downmixToMono(
                        bufferList: UnsafeMutableAudioBufferListPointer(listPtr),
                        tapChannelCount: 2,
                        destination: outPtr
                    )
                }
            }
        }

        #expect(written == frames)
        for sample in output {
            #expect(abs(sample - 0.3) < 1e-5)
        }
    }

    @Test
    func tapExtractionSingleInterleavedBufferWithLeadingMicChannelIgnoresMic() {
        let frames = 32
        var combined = [Float](repeating: 0, count: frames * 3)
        for i in 0..<frames {
            combined[i * 3] = 500.0 // headset mic channel 0
            combined[i * 3 + 1] = 0.25 // tap L
            combined[i * 3 + 2] = 0.75 // tap R
        }
        var output = [Float](repeating: -999.0, count: frames)

        let written = combined.withUnsafeMutableBufferPointer { srcPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                let listPtr = makeAudioBufferList(buffers: [
                    AudioBuffer(
                        mNumberChannels: 3,
                        mDataByteSize: UInt32(frames * 3 * MemoryLayout<Float>.size),
                        mData: srcPtr.baseAddress
                    ),
                ])
                defer { listPtr.deallocate() }
                return MeetingTapStreamExtractor.downmixToMono(
                    bufferList: UnsafeMutableAudioBufferListPointer(listPtr),
                    tapChannelCount: 2,
                    destination: outPtr
                )
            }
        }

        #expect(written == frames)
        for sample in output {
            #expect(abs(sample - 0.5) < 1e-5)
        }
    }

    // MARK: - Bug 1: Host-time real sample rate monitor & resampler switching

    private func feedRateWindow(
        monitor: inout MeetingSampleRateMonitor,
        hostTimeNs: inout UInt64,
        actualRate: Double,
        durationSeconds: Double,
        blockFrames: Int = 512
    ) -> [MeetingSampleRateMonitor.RateChange] {
        var changes: [MeetingSampleRateMonitor.RateChange] = []
        let totalBlocks = Int((actualRate * durationSeconds) / Double(blockFrames))
        let stepNs = UInt64((Double(blockFrames) / actualRate) * 1_000_000_000.0)
        for _ in 0..<totalBlocks {
            hostTimeNs += stepNs
            if let change = monitor.observe(frames: blockFrames, hostTimeNs: hostTimeNs) {
                changes.append(change)
            }
        }
        return changes
    }

    @Test
    func sampleRateMonitorSwitches48kTo24kAfterTwoConsecutiveWindows() throws {
        var monitor = MeetingSampleRateMonitor(initialSampleRate: 48_000)
        var t: UInt64 = 1_000_000_000 // non-zero start
        // Prime the initial window timestamp.
        let primed = monitor.observe(frames: 512, hostTimeNs: t)
        #expect(primed == nil)

        // Window 1 at 24 kHz: disagrees with 48 kHz, must NOT switch yet.
        let first = feedRateWindow(monitor: &monitor, hostTimeNs: &t, actualRate: 24_000, durationSeconds: 1.05)
        #expect(first.isEmpty)
        #expect(monitor.activeSampleRate == 48_000)
        #expect(monitor.lastMeasuredSampleRate == 24_000)
        #expect(monitor.rateChangeCount == 0)

        // Window 2 at 24 kHz: second consecutive agreeing window -> MUST switch to 24 kHz.
        let second = feedRateWindow(monitor: &monitor, hostTimeNs: &t, actualRate: 24_000, durationSeconds: 1.05)
        #expect(second == [.init(from: 48_000, to: 24_000)])
        #expect(monitor.activeSampleRate == 24_000)
        #expect(monitor.rateChangeCount == 1)

        // Verify resampler switched to 24 kHz produces ~duration * 16_000 samples.
        let duration = 2.0
        let input24k = makeSine(frequency: 440, sampleRate: 24_000, durationSeconds: duration)
        let resampler = try MeetingPCMResampler(inputRate: monitor.activeSampleRate)
        var output = try resampler.convert(input24k)
        output.append(contentsOf: try resampler.finish())
        let expected = Int(duration * 16_000)
        #expect(abs(output.count - expected) <= 160) // within 10 ms / 0.5%
    }

    @Test
    func sampleRateMonitorSwitches48kTo16kAfterTwoConsecutiveWindows() throws {
        var monitor = MeetingSampleRateMonitor(initialSampleRate: 48_000)
        var t: UInt64 = 1_000_000_000
        let primed = monitor.observe(frames: 512, hostTimeNs: t)
        #expect(primed == nil)

        let changes = feedRateWindow(monitor: &monitor, hostTimeNs: &t, actualRate: 16_000, durationSeconds: 4.4)
        #expect(changes == [.init(from: 48_000, to: 16_000)])
        #expect(monitor.activeSampleRate == 16_000)
        #expect(monitor.rateChangeCount == 1)

        let input16k = makeSine(frequency: 440, sampleRate: 16_000, durationSeconds: 1.5)
        let resampler = try MeetingPCMResampler(inputRate: monitor.activeSampleRate)
        let output = try resampler.convert(input16k)
        #expect(output.count == input16k.count)
    }

    @Test
    func sampleRateMonitorIgnoresSingleJitteryWindow() {
        var monitor = MeetingSampleRateMonitor(initialSampleRate: 48_000)
        var t: UInt64 = 1_000_000_000
        let primed = monitor.observe(frames: 512, hostTimeNs: t)
        #expect(primed == nil)

        // One spurious 24 kHz window followed by recovery to 48 kHz.
        let jitter = feedRateWindow(monitor: &monitor, hostTimeNs: &t, actualRate: 24_000, durationSeconds: 1.05)
        let recovery = feedRateWindow(monitor: &monitor, hostTimeNs: &t, actualRate: 48_000, durationSeconds: 1.05)
        let steady = feedRateWindow(monitor: &monitor, hostTimeNs: &t, actualRate: 48_000, durationSeconds: 1.05)

        #expect(jitter.isEmpty)
        #expect(recovery.isEmpty)
        #expect(steady.isEmpty)
        #expect(monitor.activeSampleRate == 48_000)
        #expect(monitor.rateChangeCount == 0)
    }

    @Test
    func resamplerSwitchFrom48kTo24kProducesExpectedSampleCounts() throws {
        let duration = 2.0
        let r48 = try MeetingPCMResampler(inputRate: 48_000)
        var out48 = try r48.convert(makeSine(frequency: 440, sampleRate: 48_000, durationSeconds: duration))
        out48.append(contentsOf: try r48.finish())
        #expect(abs(out48.count - Int(duration * 16_000)) <= 160)

        let r24 = try MeetingPCMResampler(inputRate: 24_000)
        var out24 = try r24.convert(makeSine(frequency: 440, sampleRate: 24_000, durationSeconds: duration))
        out24.append(contentsOf: try r24.finish())
        #expect(abs(out24.count - Int(duration * 16_000)) <= 160)
    }

    @Test
    func resamplerSanitizesNonFiniteSamplesInPassthrough() throws {
        let r16 = try MeetingPCMResampler(inputRate: 16_000)
        let out = try r16.convert([0.25, .nan, .infinity, -.infinity, -0.5])
        #expect(out == [0.25, 0, 0, 0, -0.5])
    }

    // MARK: - System Audio Permission

    @Test
    func onlyALostSignalProvesARefusal() {
        // A quiet call is never evidence: the check listens for its own signal.
        #expect(MeetingSystemAudioCheck.verdict(peak: MeetingSystemAudioCheck.signalAmplitude, buffers: 1) == .allowed)
        #expect(MeetingSystemAudioCheck.verdict(peak: 0, buffers: 90) == .denied)
        #expect(MeetingSystemAudioCheck.verdict(peak: 0, buffers: 0) == .inconclusive)
        #expect(MeetingSystemAudioCheck.verdict(peak: 0, buffers: 3) == .inconclusive)
    }

    @Test
    func finishedResamplerStaysSilentAtTheSameRate() throws {
        let resampler = try MeetingPCMResampler(inputRate: 48_000)
        let second = [Float](repeating: 0.25, count: 48_000)
        #expect(try !resampler.convert(second).isEmpty)
        _ = try resampler.finish()
        // Why the sources must discard a finished converter instead of reusing it.
        #expect((try? resampler.convert(second))?.isEmpty ?? true)
    }

    @Test
    func microphoneKeepsResamplingAfterSameRateRestart() {
        let output = MeetingAudioRingBuffer(capacity: 16_000 * 10, sampleRate: 16_000)
        let source = MeetingMicSource(outputRing: output, preferredInputUID: { nil }, onEvent: { _ in })
        let second = [Float](repeating: 0.25, count: 48_000)
        source.pushRawForTesting(second)
        source.drainToOutputRing(finish: true)
        _ = output.pop()

        source.pushRawForTesting(second)
        source.drainToOutputRing()
        #expect((output.pop()?.samples.count ?? 0) > 8_000)
    }

    @Test
    func systemTapKeepsResamplingAfterSameRateReattach() {
        let output = MeetingAudioRingBuffer(capacity: 16_000 * 10, sampleRate: 16_000)
        let source = MeetingSystemSource(outputRing: output, onEvent: { _ in })
        let second = [Float](repeating: 0.25, count: 48_000)
        source.pushRawForTesting(second)
        source.drainToOutputRing(finish: true)
        _ = output.pop()

        source.pushRawForTesting(second)
        source.drainToOutputRing()
        #expect((output.pop()?.samples.count ?? 0) > 8_000)
    }

    @Test
    func aTapThatStopsDeliveringIsLookedIntoAndOneThatRestsIsNot() {
        let source = MeetingSystemSource(outputRing: MeetingAudioRingBuffer(capacity: 16_000, sampleRate: 16_000)) { _ in }
        let second: UInt64 = 1_000_000_000
        #expect(!source.reportsStall(at: 100 * second))
        source.deliverForTesting(at: 100 * second)
        #expect(!source.reportsStall(at: 104 * second))
        #expect(source.reportsStall(at: 106 * second))
        #expect(!source.reportsStall(at: 108 * second))
        #expect(source.reportsStall(at: 112 * second))
        source.deliverForTesting(at: 112 * second)
        #expect(!source.reportsStall(at: 116 * second))
    }

    @Test
    func aFailedDeviceRestartIsTriedAgainSoonAndThenNowAndAgain() {
        let waits = (1...8).map { MeetingAudioCapture.restartRetryMs(afterFailures: $0) }
        #expect(waits == [250, 500, 1_000, 2_000, 4_000, 8_000, 8_000, 8_000])
    }

    @Test
    func onlySystemSleepEndsAMeeting() {
        #expect(MeetingAudioCapture.sleepNotification == NSWorkspace.willSleepNotification)
    }

}
