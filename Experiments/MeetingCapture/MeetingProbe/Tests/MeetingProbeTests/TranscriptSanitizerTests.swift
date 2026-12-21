import Foundation
import MeetingProbeCore
import Testing

@Suite("TranscriptSanitizer")
struct TranscriptSanitizerTests {
    @Test("Strips artifacts, hesitations, stutters, and pause ellipses")
    func cleansArtifactsAndFillers() {
        let raw = "Uh, the the release <unk> is... ready [silence]"
        #expect(TranscriptSanitizer.clean(raw) == "The release is ready")
    }

    @Test("Preserves ordinary text, identifiers, and numbers")
    func preservesMeaning() {
        let raw = "Deploy v2.4.1 to staging via foo...bar at 14:30."
        #expect(TranscriptSanitizer.clean(raw) == raw)
    }
}
