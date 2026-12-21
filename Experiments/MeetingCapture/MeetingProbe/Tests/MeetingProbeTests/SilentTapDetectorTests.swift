import Foundation
import MeetingProbeCore
import Testing

@Suite("SilentTapDetector")
struct SilentTapDetectorTests {
    @Test("Triggers once after 60 s of silence while output is running")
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

        // Second 60 triggers alert.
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

    @Test("Resets silence streak when non-silent audio arrives")
    func resetsOnAudio() {
        var detector = SilentTapDetector(alertThresholdSeconds: 60.0)
        for _ in 0..<50 {
            let triggered = detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: true)
            #expect(!triggered)
        }
        let resetTriggered = detector.observe(isSilent: false, durationSeconds: 0.5, isOutputRunningSomewhere: true)
        #expect(!resetTriggered)
        #expect(detector.continuousSilentSeconds == 0)

        for _ in 0..<50 {
            let triggered = detector.observe(isSilent: true, durationSeconds: 1.0, isOutputRunningSomewhere: true)
            #expect(!triggered)
        }
        #expect(!detector.didTriggerAlert)
    }
}
