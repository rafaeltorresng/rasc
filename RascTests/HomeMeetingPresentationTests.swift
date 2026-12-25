import Foundation
import RascCore
import Testing
@testable import Rasc

struct HomeMeetingPresentationTests {
    private let locale = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!

    private func note(_ content: String, origin: Note.Origin = .meeting, hasImages: Bool = false) -> Note {
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        return Note(
            id: UUID(), content: content, createdAt: date, updatedAt: date,
            deletedAt: nil, keptAt: nil, hasImages: hasImages, origin: origin
        )
    }

    @Test
    func onlyAMeetingWithoutANameGetsADerivedTitle() {
        let title = HomeMeetingPresentation.title(for: note(" \n"), locale: locale, timeZone: utc)
        #expect(title.hasPrefix("Meeting, 8:53"))
        let called = MeetingRowInfo(duration: 60, callApp: "Zoom")
        #expect(HomeMeetingPresentation.title(for: note(""), info: called, locale: locale, timeZone: utc).hasPrefix("Zoom, 8:53"))
        #expect(HomeMeetingPresentation.title(for: note("Roadmap\nmore")) == "Roadmap")
        #expect(HomeMeetingPresentation.title(for: note("", hasImages: true)) == "Image")
        #expect(HomeMeetingPresentation.title(for: note("", origin: .scratch)) == "Empty thought")
    }

    @Test
    func metadataShowsDurationOnlyWhenTheMeetingEnded() {
        #expect(HomeMeetingPresentation.metadata(for: MeetingRowInfo(duration: 2_520)) == "42 min")
        #expect(HomeMeetingPresentation.metadata(for: MeetingRowInfo(duration: nil)) == nil)
        #expect(HomeMeetingPresentation.metadata(for: nil) == nil)
    }

    @Test
    func excerptShowsHowAMeetingBeganNamedOrNot() {
        let info = MeetingRowInfo(duration: 60, firstTrack: .others, firstText: "Ship it\nFriday")
        #expect(HomeMeetingPresentation.excerpt(for: note(""), info: info, otherwise: nil) == "Others: Ship it Friday")
        #expect(HomeMeetingPresentation.excerpt(for: note("Named"), info: info, otherwise: "body") == "Others: Ship it Friday")
        #expect(HomeMeetingPresentation.excerpt(for: note("Typed", origin: .scratch), info: info, otherwise: "body") == "body")
        #expect(HomeMeetingPresentation.excerpt(for: note(""), info: MeetingRowInfo(duration: 60), otherwise: "x") == nil)

        let named = MeetingRowInfo(duration: 60, firstTrack: .others, firstText: "Hi", firstName: "Marina")
        #expect(HomeMeetingPresentation.excerpt(for: note(""), info: named, otherwise: nil) == "Marina: Hi")

        let long = MeetingRowInfo(duration: 60, firstTrack: .you, firstText: String(repeating: "a", count: 200))
        #expect(HomeMeetingPresentation.excerpt(for: note(""), info: long, otherwise: nil)?.count == 120)
    }

    @Test
    func aMeetingWithATranscriptOrNotesCanBeKept() {
        let spoken = MeetingRowInfo(duration: 60, firstTrack: .you, firstText: "Hi")
        #expect(HomeMeetingPresentation.canKeep(note(""), info: spoken))
        #expect(!HomeMeetingPresentation.canKeep(note(""), info: MeetingRowInfo(duration: 60)))
        #expect(HomeMeetingPresentation.canKeep(note(""), info: MeetingRowInfo(duration: 60, hasNotes: true)))
        #expect(!HomeMeetingPresentation.canKeep(note("", origin: .scratch), info: spoken))
        #expect(HomeMeetingPresentation.canKeep(note("Typed"), info: nil))
    }
}
