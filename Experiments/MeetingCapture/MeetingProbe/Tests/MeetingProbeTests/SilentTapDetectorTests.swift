import Foundation
import MeetingProbeCore
import Testing

@Suite("SilentTapDetector")
struct SilentTapDetectorTests {
    @Test("Triggers once after 60 s of silence from start while output is running")
    func triggersAfter60sWhileOutputRunning() {
        var detector = SilentTapDetector(alertThresholdSeconds: 60.0)
        var triggerCount = 0
        for _ in 0..<59 {
            if detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: true) {
                triggerCount += 1
            }
        }
        #expect(triggerCount == 0)
        #expect(!detector.didTriggerAlert)
        #expect(!detector.hasSeenNonZeroBuffer)

        if detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: true) {
            triggerCount += 1
        }
        #expect(triggerCount == 1)
        #expect(detector.didTriggerAlert)

        // Subsequent silent buffers do not re-trigger.
        if detector.observe(isSilent: true, durationSeconds: 10.0, isOutputRunningSomewhere: true) {
            triggerCount += 1
        }
        #expect(triggerCount == 1)
        #expect(detector.zeroFilledBufferCount == 61)
    }

    @Test("Does not trigger when silent while output is idle")
    func doesNotTriggerWhenOutputIdle() {
        var detector = SilentTapDetector(alertThresholdSeconds: 60.0)
        for _ in 0..<120 {
            let triggered = detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: false)
            #expect(!triggered)
        }
        #expect(!detector.didTriggerAlert)
        #expect(detector.zeroFilledBufferCount == 120)
    }

    @Test("Never triggers for mid-call silence once any non-zero buffer has been seen")
    func ignoresMidCallSilenceAfterNonZeroAudio() {
        var detector = SilentTapDetector(alertThresholdSeconds: 60.0)
        for _ in 0..<30 {
            let triggered = detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: true)
            #expect(!triggered)
        }

        // One non-zero buffer arrives: tap permission is clearly working.
        let audioTriggered = detector.observe(isSilent: false, durationSeconds: 0.5, isOutputRunningSomewhere: true)
        #expect(!audioTriggered)
        #expect(detector.hasSeenNonZeroBuffer)
        #expect(detector.continuousSilentSeconds == 0)

        // Even 120 s of muted silence afterward with output running must NOT alert.
        for _ in 0..<120 {
            let triggered = detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: true)
            #expect(!triggered)
        }
        #expect(!detector.didTriggerAlert)
    }
}
