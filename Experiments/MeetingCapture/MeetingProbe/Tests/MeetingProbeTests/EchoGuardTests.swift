import Foundation
import MeetingProbeCore
import Testing

@Suite("EchoGuard")
struct EchoGuardTests {
    @Test("Drops overlapping You segment with similarity >= 0.8")
    func dropsEchoSegment() {
        var guardFilter = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
        let others = [
            TranscriptLine(
                track: .others,
                startMs: 10_000,
                endMs: 14_000,
                text: "Let's ship the release on Friday afternoon."
            )
        ]
        let you = TranscriptLine(
            track: .you,
            startMs: 10_200,
            endMs: 14_150,
            text: "Lets ship the release on Friday afternoon"
        )
        let evaluation = guardFilter.checkAndRecord(candidate: you, against: others)
        #expect(evaluation.shouldDrop)
        #expect(evaluation.similarity >= 0.95)
        #expect(guardFilter.dropCount == 1)
    }

    @Test("Compares against concatenated Others text across overlapping window")
    func matchesConcatenatedOverlappingOthers() {
        var guardFilter = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
        let others = [
            TranscriptLine(track: .others, startMs: 10_000, endMs: 12_000, text: "We should review the rollout plan"),
            TranscriptLine(track: .others, startMs: 12_100, endMs: 14_000, text: "before merging this pull request."),
            // Non-overlapping line should be ignored.
            TranscriptLine(track: .others, startMs: 20_000, endMs: 22_000, text: "Unrelated later comment.")
        ]
        let you = TranscriptLine(
            track: .you,
            startMs: 10_100,
            endMs: 14_100,
            text: "We should review the rollout plan before merging this pull request"
        )
        let evaluation = guardFilter.checkAndRecord(candidate: you, against: others)
        #expect(evaluation.shouldDrop)
        #expect(evaluation.similarity >= 0.95)
        #expect(guardFilter.dropCount == 1)
    }

    @Test("Keeps You segment when time ranges do not overlap")
    func keepsNonOverlapping() {
        var guardFilter = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
        let others = [
            TranscriptLine(track: .others, startMs: 1_000, endMs: 4_000, text: "Sounds good to me")
        ]
        let you = TranscriptLine(track: .you, startMs: 6_000, endMs: 8_000, text: "Sounds good to me")
        let dropped = guardFilter.shouldDrop(candidate: you, against: others)
        #expect(!dropped)
        #expect(guardFilter.dropCount == 0)
    }

    @Test("Keeps overlapping You segment with different text")
    func keepsDifferentText() {
        var guardFilter = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
        let others = [
            TranscriptLine(track: .others, startMs: 5_000, endMs: 9_000, text: "We need to check the database migration")
        ]
        let you = TranscriptLine(track: .you, startMs: 5_500, endMs: 7_500, text: "Yes, I will run the tests now")
        let dropped = guardFilter.shouldDrop(candidate: you, against: others)
        #expect(!dropped)
        #expect(guardFilter.dropCount == 0)
    }

    @Test("Never drops Others segments")
    func neverDropsOthers() {
        var guardFilter = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
        let others = [
            TranscriptLine(track: .others, startMs: 1_000, endMs: 3_000, text: "Same sentence")
        ]
        let same = TranscriptLine(track: .others, startMs: 1_000, endMs: 3_000, text: "Same sentence")
        let dropped = guardFilter.shouldDrop(candidate: same, against: others)
        #expect(!dropped)
    }

    @Test("Handles diacritics and case when checking echo similarity")
    func foldsDiacriticsAndCase() {
        var guardFilter = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
        let others = [
            TranscriptLine(track: .others, startMs: 2_000, endMs: 5_000, text: "A reunião começa às três horas.")
        ]
        let you = TranscriptLine(track: .you, startMs: 2_100, endMs: 5_100, text: "a reuniao comeca as tres horas")
        let dropped = guardFilter.shouldDrop(candidate: you, against: others)
        #expect(dropped)
    }
}
