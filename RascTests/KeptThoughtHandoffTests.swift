import Foundation
import Testing
@testable import Rasc
@testable import RascCore

struct KeptThoughtHandoffTests {
    @Test
    func urlFieldsPercentEncodeSpacesAccentsAndNewlines() {
        let value = "café au lait\nnext & more"
        let encoded = "caf%C3%A9%20au%20lait%0Anext%20%26%20more"
        let obsidian = KeptThoughtHandoff.obsidianURL(title: value, content: value)
        let things = KeptThoughtHandoff.thingsURL(title: value, notes: value)

        #expect(obsidian?.absoluteString == "obsidian://new?name=\(encoded)&content=\(encoded)")
        #expect(things?.absoluteString == "things:///add?title=\(encoded)&notes=\(encoded)")
        #expect(obsidian?.absoluteString.contains("vault=") == false)
        #expect(obsidian?.absoluteString.contains("file=") == false)
        #expect(obsidian?.absoluteString.contains("path=") == false)
        #expect(things?.absoluteString.contains("list=") == false)
    }

    @Test
    func keptNoteBuildsObsidianAndThingsURLsFromTitleAndBody() throws {
        let note = makeNote(content: "hello world\ncafé\nline two", keptAt: Date())
        let prepared = try KeptThoughtHandoff.prepare(note)

        #expect(prepared.title == "hello world")
        #expect(prepared.body == "café\nline two")
        #expect(prepared.plainText == note.content)
        #expect(
            KeptThoughtHandoff.obsidianURL(for: prepared)?.absoluteString
                == "obsidian://new?name=hello%20world&content=hello%20world%0Acaf%C3%A9%0Aline%20two"
        )
        #expect(
            KeptThoughtHandoff.thingsURL(title: prepared.title, notes: prepared.body)?.absoluteString
                == "things:///add?title=hello%20world&notes=caf%C3%A9%0Aline%20two"
        )
    }

    @Test
    func unkeptNoteIsRefused() {
        let note = makeNote(content: "hello world\ncafé\nline two", keptAt: nil)
        #expect(throws: KeptThoughtHandoffError.notKept) {
            try KeptThoughtHandoff.prepare(note)
        }
    }

    @Test
    func sendToSitsNextToShareOnlyForAKeptTextThought() {
        let unkept = PaletteCommand.availableCommands(
            isKept: false,
            hasPersistableContent: true,
            canPerformCompletion: true,
            canSendKeptThought: true
        )
        let kept = PaletteCommand.availableCommands(
            isKept: true,
            hasPersistableContent: true,
            canPerformCompletion: true,
            canSendKeptThought: true
        )
        let images = PaletteCommand.availableCommands(
            isKept: true,
            hasPersistableContent: true,
            canPerformCompletion: true,
            canSendKeptThought: false
        )

        #expect(!unkept.contains(.sendKeptThought))
        #expect(!images.contains(.sendKeptThought))
        let share = kept.firstIndex(of: .shareNote)
        let send = kept.firstIndex(of: .sendKeptThought)
        #expect(share != nil)
        #expect(send == share.map { $0 + 1 })
    }

    @Test
    func imageAndEmptyKeptNotesAreRefused() {
        let image = makeNote(content: "caption", keptAt: Date(), hasImages: true)
        let imageOnly = makeNote(content: "", keptAt: Date(), hasImages: true)
        let blank = makeNote(content: " \n\t", keptAt: Date())

        #expect(throws: KeptThoughtHandoffError.hasImages) {
            try KeptThoughtHandoff.prepare(image)
        }
        #expect(throws: KeptThoughtHandoffError.hasImages) {
            try KeptThoughtHandoff.prepare(imageOnly)
        }
        #expect(throws: KeptThoughtHandoffError.empty) {
            try KeptThoughtHandoff.prepare(blank)
        }
        #expect(!KeptThoughtHandoff.canOffer(image))
        #expect(!KeptThoughtHandoff.canOffer(blank))
        #expect(KeptThoughtHandoff.canOffer(makeNote(content: "caption", keptAt: Date())))
    }

    @Test
    func splitKeepsLeadingBlankLinesOutOfTheTitle() {
        #expect(KeptThoughtHandoff.split("\n\nTitle\r\nbody") == ("Title", "body"))
        #expect(KeptThoughtHandoff.split("Only line") == ("Only line", ""))
        #expect(KeptThoughtHandoff.split(" \n ") == ("", ""))
    }

    @Test
    func imageRefusalDoesNotOfferRetry() {
        #expect(!ScratchpadSession.CompletionFailure.send(.obsidian, .hasImages).allowsRetry)
        #expect(ScratchpadSession.CompletionFailure.send(.things, nil).allowsRetry)
        #expect(!ScratchpadSession.CompletionFailure.send(.appleNotes, .empty).allowsRetry)
        #expect(!ScratchpadSession.CompletionFailure.send(.obsidian, .tooLong).allowsRetry)
        #expect(!ScratchpadSession.CompletionFailure.send(.obsidian, .notKept).allowsRetry)
        #expect(KeptThoughtHandoff.allowsRetry(after: nil))
        #expect(
            KeptThoughtHandoff.failureMessage(for: .obsidian, error: .tooLong)
                == "This thought is too long to send to Obsidian. Use Share or Export instead."
        )
    }

    @Test
    func obsidianNameIsACleanedTitle() {
        let name = KeptThoughtHandoff.obsidianNoteName(from:)
        #expect(name("TODO: call Ana / follow up?") == "TODO call Ana follow up")
        #expect(name("# Plan") == "Plan")
        #expect(name("## [a] b|c^d#e \\ \"f\" <g>*") == "a b c d e f g")
        #expect(name("Ship it 🚀 café 日本語") == "Ship it 🚀 café 日本語")
        #expect(name("") == "Rasc thought")
        #expect(name("###  ") == "Rasc thought")
        #expect(name("???") == "Rasc thought")

        let long = name(String(repeating: "a", count: 300))
        #expect(long.utf8.count == 150)
        let emoji = name(String(repeating: "🚀", count: 100))
        #expect(emoji.utf8.count <= 150)
        #expect(emoji == String(repeating: "🚀", count: 37))
        let cjk = name(String(repeating: "日", count: 100))
        #expect(cjk == String(repeating: "日", count: 50))
    }

    @Test
    func obsidianReceivesTheFullTextNotOnlyAFileName() throws {
        let text = "TODO: call Ana / follow up?\nsecond line"
        let prepared = try KeptThoughtHandoff.prepare(makeNote(content: text, keptAt: Date()))
        let url = try #require(KeptThoughtHandoff.obsidianURL(for: prepared))
        #expect(
            url.absoluteString == "obsidian://new?name=TODO%20call%20Ana%20follow%20up&content="
                + KeptThoughtHandoff.percentEncode(text)
        )
    }

    @Test
    @MainActor
    func paletteOmitsSendToWhenNoDestinationIsInstalled() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "RascSendPalette-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try NoteRepository(databaseURL: directory.appending(path: "notes.sqlite"))
        defer { try? repository.closeForTesting() }
        let defaults = try #require(UserDefaults(suiteName: "RascSendPalette.\(UUID().uuidString)"))
        let hidden = ScratchpadSession(
            repository: repository,
            userDefaults: defaults,
            sendDestinationAvailable: { false }
        )
        hidden.text = "kept thought"
        try await hidden.flush()
        _ = try await hidden.keepActiveNote()
        let keptID = try #require(try await repository.fetchAllNonDeleted().first?.id)
        _ = try await hidden.openNote(id: keptID)
        hidden.openCommandPalette()
        #expect(hidden.isActiveNoteKept)
        #expect(!hidden.filteredCommands.contains(.sendKeptThought))

        let offered = ScratchpadSession(
            repository: repository,
            userDefaults: defaults,
            sendDestinationAvailable: { true }
        )
        _ = try await offered.openNote(id: keptID)
        offered.openCommandPalette()
        #expect(offered.filteredCommands.contains(.sendKeptThought))
    }

    @Test
    func menuBarSendToRequiresTheKeyScratchpad() {
        #expect(KeptThoughtMenuPolicy.shouldShow(panelIsKey: true, thoughtCanSend: true))
        #expect(!KeptThoughtMenuPolicy.shouldShow(panelIsKey: false, thoughtCanSend: true))
        #expect(!KeptThoughtMenuPolicy.shouldShow(panelIsKey: true, thoughtCanSend: false))
    }

    @Test
    @MainActor
    func missingDestinationsAreHidden() {
        let none = KeptThoughtDestinationChecks(
            applicationURL: { _ in nil },
            appleNotesCanPerform: { false }
        )
        #expect(KeptThoughtHandoff.availableDestinations(checks: none).isEmpty)

        let obsidianOnly = KeptThoughtDestinationChecks(
            applicationURL: { url in
                url.scheme == "obsidian" ? URL(fileURLWithPath: "/Applications/Obsidian.app") : nil
            },
            appleNotesCanPerform: { false }
        )
        #expect(KeptThoughtHandoff.availableDestinations(checks: obsidianOnly) == [.obsidian])

        let thingsOnly = KeptThoughtDestinationChecks(
            applicationURL: { url in
                url.scheme == "things" ? URL(fileURLWithPath: "/Applications/Things3.app") : nil
            },
            appleNotesCanPerform: { false }
        )
        #expect(KeptThoughtHandoff.availableDestinations(checks: thingsOnly) == [.things])

        let notesOnly = KeptThoughtDestinationChecks(
            applicationURL: { _ in nil },
            appleNotesCanPerform: { true }
        )
        #expect(KeptThoughtHandoff.availableDestinations(checks: notesOnly) == [.appleNotes])
    }

    @Test
    @MainActor
    func installationCheckUsesSchemeURLs() {
        var seen: [String] = []
        let checks = KeptThoughtDestinationChecks(
            applicationURL: { url in
                seen.append(url.absoluteString)
                return URL(fileURLWithPath: "/Applications/Example.app")
            },
            appleNotesCanPerform: { true }
        )
        #expect(KeptThoughtHandoff.availableDestinations(checks: checks) == KeptThoughtDestination.allCases)
        #expect(seen == ["obsidian://", "things://"])
        #expect(KeptThoughtHandoff.installationURL(for: .obsidian)?.absoluteString == "obsidian://")
        #expect(KeptThoughtHandoff.installationURL(for: .things)?.absoluteString == "things://")
        #expect(KeptThoughtHandoff.installationURL(for: .appleNotes) == nil)
    }

    @Test
    func encodedURLLongerThan8000CharactersIsRefused() {
        #expect(KeptThoughtHandoff.maximumEncodedURLLength == 8000)
        let limit = KeptThoughtHandoff.maximumEncodedURLLength

        let obsidianFixed = "obsidian://new?name=&content=".count
        let obsidianRoom = limit - obsidianFixed
        let obsidianAccepted = KeptThoughtHandoff.obsidianURL(
            title: String(repeating: "a", count: obsidianRoom),
            content: ""
        )
        #expect(obsidianAccepted?.absoluteString.count == limit)
        #expect(
            KeptThoughtHandoff.obsidianURL(
                title: String(repeating: "a", count: obsidianRoom + 1),
                content: ""
            ) == nil
        )

        let thingsFixed = "things:///add?title=&notes=".count
        let thingsRoom = limit - thingsFixed
        let thingsAccepted = KeptThoughtHandoff.thingsURL(
            title: String(repeating: "b", count: thingsRoom),
            notes: ""
        )
        #expect(thingsAccepted?.absoluteString.count == limit)
        #expect(
            KeptThoughtHandoff.thingsURL(
                title: String(repeating: "b", count: thingsRoom + 1),
                notes: ""
            ) == nil
        )
    }

    @Test
    func unparseableDestinationURLIsRefused() {
        #expect(KeptThoughtHandoff.destinationURL("obsidian://%") == nil)
        let over = String(repeating: "a", count: KeptThoughtHandoff.maximumEncodedURLLength + 1)
        #expect(KeptThoughtHandoff.destinationURL(over) == nil)
    }

    @Test
    func aLongNoteIsStillPreparedForAppleNotes() throws {
        let text = String(repeating: "n", count: 9_000)
        let prepared = try KeptThoughtHandoff.prepare(makeNote(content: text, keptAt: Date()))
        #expect(prepared.plainText == text)
        #expect(KeptThoughtHandoff.obsidianURL(for: prepared) == nil)
        #expect(KeptThoughtHandoff.linkRefusal(for: prepared, destination: .obsidian) == .tooLong)
        #expect(KeptThoughtHandoff.linkRefusal(for: prepared, destination: .appleNotes) == nil)
        #expect(KeptThoughtHandoff.thingsURL(title: prepared.title, notes: prepared.body) == nil)
        #expect(KeptThoughtHandoff.failureMessage(for: .obsidian) == "Couldn't send this thought to Obsidian.")
        #expect(KeptThoughtHandoff.failureMessage(for: .things) == "Couldn't send this thought to Things.")
        #expect(KeptThoughtHandoff.failureMessage(for: .appleNotes) == "Couldn't send this thought to Apple Notes.")
    }

    private func makeNote(content: String, keptAt: Date?, hasImages: Bool = false) -> Note {
        let now = Date()
        return Note(
            id: UUID(),
            content: content,
            createdAt: now,
            updatedAt: now,
            deletedAt: nil,
            keptAt: keptAt,
            hasImages: hasImages
        )
    }
}
