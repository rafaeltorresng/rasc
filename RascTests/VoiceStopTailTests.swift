import AVFoundation
import Foundation
import Testing
@testable import Rasc

/// When the microphone may close after Stop.
@Suite
struct VoiceStopTailTests {
    private let tail = VoiceStopTail(
        least: .milliseconds(120), quiet: .milliseconds(200), most: .milliseconds(500), limit: .seconds(1)
    )
    private let stop = ContinuousClock.now

    /// `heard`: milliseconds after Stop up to which sound was received; `silence`: how long it has been quiet.
    private func isOver(
        heard: Int?, silence: Int?, after: Int, isRead: Bool = false, full: Bool = false, switching: Bool = false
    ) -> Bool {
        let status = MicBuffer.Status(
            count: 0, rms: 0, first: nil, last: nil, heardUntil: heard.map { stop.advanced(by: .milliseconds($0)) },
            full: full, elapsedSeconds: 0, remainingSeconds: 0, deadSeconds: 0, isSwitching: switching
        )
        let speech = VoicePauseDetector.Snapshot(analyzed: 160_000, speechEnd: silence.map { 160_000 - $0 * 16 })
        return tail.isOver(
            status, speech, stoppedAt: stop, isRead: isRead, now: stop.advanced(by: .milliseconds(after))
        )
    }

    @Test func timePassingIsNotEnoughWhileTheSoundIsStillOnItsWay() {
        #expect(!isOver(heard: -130, silence: 600, after: 400))
        #expect(!isOver(heard: 119, silence: 600, after: 400))
        #expect(isOver(heard: 120, silence: 600, after: 400))
        #expect(!isOver(heard: nil, silence: nil, after: 400))
    }

    @Test func aWordStillBeingSaidFinishesWithinTheMost() {
        #expect(!isOver(heard: 200, silence: 0, after: 300))
        #expect(!isOver(heard: 300, silence: 190, after: 400))
        #expect(isOver(heard: 310, silence: 200, after: 400))
        #expect(isOver(heard: 500, silence: 0, after: 600))
    }

    @Test func aTextAlreadyReadWaitsOnlyForSoundFromBeforeStop() {
        #expect(!isOver(heard: -10, silence: 600, after: 20, isRead: true))
        #expect(isOver(heard: 0, silence: 600, after: 20, isRead: true))
        #expect(!isOver(heard: 0, silence: 40, after: 20, isRead: true))
    }

    @Test func aSilentRoomAStoppedOrAFullMicrophoneIsNotWaitedFor() {
        #expect(isOver(heard: 120, silence: nil, after: 130))
        #expect(isOver(heard: -400, silence: 0, after: 1_000))
        #expect(isOver(heard: nil, silence: nil, after: 1_000))
        #expect(isOver(heard: -400, silence: 0, after: 0, full: true))
        #expect(isOver(heard: -400, silence: 0, after: 0, switching: true))
    }

    @Test func aBufferKnowsWhenItsNewestSoundWasHeard() throws {
        let buffer = MicBuffer(rate: 16_000)
        let samples = [Float](repeating: 0.1, count: 1_600)
        #expect(buffer.status().heardUntil == nil)
        let before = ContinuousClock.now
        samples.withUnsafeBufferPointer { buffer.append($0, age: .milliseconds(300)) }
        let first = try #require(buffer.status().heardUntil)
        #expect(first >= before - .milliseconds(300))
        #expect(first <= .now - .milliseconds(300))
        // A block with a wrong, older time never moves it back.
        samples.withUnsafeBufferPointer { buffer.append($0, age: .seconds(5)) }
        #expect(buffer.status().heardUntil == first)
    }

    @Test func aBlocksAgeCountsFromItsLastSampleAndTheDevicesDelay() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        block.frameLength = 4_800
        let start = mach_absolute_time() - AVAudioTime.hostTime(forSeconds: 0.4)
        let time = AVAudioTime(hostTime: start)
        // It began 400 ms ago and lasts 100 ms.
        let age = SystemVoiceInputEngine.age(of: block, at: time, deviceDelay: 0) / .milliseconds(1)
        #expect(age >= 299.9 && age < 10_000)
        let headset = SystemVoiceInputEngine.age(of: block, at: time, deviceDelay: 0.15) / .milliseconds(1)
        #expect(headset >= 449.9)
        // A block from the future, or without a time, is taken as just heard.
        let ahead = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 60))
        #expect(SystemVoiceInputEngine.age(of: block, at: ahead, deviceDelay: 0) == .zero)
        #expect(SystemVoiceInputEngine.age(of: block, at: AVAudioTime(sampleTime: 0, atRate: 48_000), deviceDelay: 1) == .zero)
    }
}
