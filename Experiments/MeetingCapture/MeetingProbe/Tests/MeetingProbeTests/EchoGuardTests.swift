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
        let dropped = guardFilter.shouldDrop(candidate: you, against: others)
        #expect(dropped)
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
