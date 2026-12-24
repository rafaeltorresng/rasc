import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite(.serialized)
@MainActor
struct OverlayStateTests {
    @Test
    func surfaceLayoutKeepsSharedOrbAnchorWithoutUniversalBodyOrigin() {
        #expect(RascSurfaceLayout.horizontalInset == 20)
        #expect(RascSurfaceLayout.topInset == 2)
        #expect(RascSurfaceLayout.orbSize == 20)
        #expect(RascSurfaceLayout.scratchpadContentGap >= 14)
        #expect(RascSurfaceLayout.scratchpadContentGap <= 18)
        #expect(RascSurfaceLayout.scratchpadEmptySupportingGap >= 6)
        #expect(RascSurfaceLayout.scratchpadEmptySupportingGap <= 12)
        #expect(RascSurfaceMetrics.scratchpadPlaceholderFontSize == RascSurfaceMetrics.noteFontSize)
        #expect(RascSurfaceLayout.scratchpadChromeToBodyGap >= 6)
        #expect(RascSurfaceLayout.scratchpadChromeToBodyGap <= 12)
        #expect(
            RascSurfaceMetrics.scratchpadChromeToBodyGap
                == RascSurfaceLayout.scratchpadChromeToBodyGap
        )
        #expect(
            RascSurfaceMetrics.scratchpadEmptySupportingGap
                == RascSurfaceLayout.scratchpadEmptySupportingGap
        )
        #expect(
            RascSurfaceMetrics.editorTopPadding
                == RascSurfaceLayout.scratchpadEditorContentTopPadding
        )
        #expect(
            RascSurfaceMetrics.scratchpadChromeHeight
                == RascSurfaceLayout.topInset
                    + RascSurfaceLayout.orbSize
                    + RascSurfaceLayout.scratchpadChromeBottomPadding
        )
        #expect(RascSurfaceMetrics.placeholderLeadingInset == RascSurfaceLayout.noteTextLeadingInset)
        #expect(
            RascSurfaceMetrics.placeholderTopInset
                == RascSurfaceLayout.scratchpadEditorContentTopPadding
        )
        #expect(RascSurfaceLayout.orbLeading == 20)
        #expect(RascSurfaceLayout.orbTop == 2)
        #expect(RascSurfaceLayout.orbSize == 20)
        #expect(RascSurfaceLayout.searchFieldOrbVerticalOffset == 6)
    }

    @Test
    func semanticOrbStateStaysOnNoteUnlessRefiningOrSearching() {
        #expect(RascOrbState.resolve(isRefining: false) == .note)
        #expect(RascOrbState.resolve(isRefining: false, isSearching: true) == .searching)
        #expect(RascOrbState.resolve(isRefining: true) == .refining)
        #expect(RascOrbState.resolve(isRefining: true, isSearching: true) == .refining)
    }

    @Test
    func semanticOrbStateOwnsThinkingOrbMappingAndTuning() {
        #expect(RascOrbState.note.thinkingOrbState.rawValue == "solving")
        #expect(RascOrbState.note.speed == 0.5)
        #expect(RascOrbState.searching.thinkingOrbState.rawValue == "searching")
        #expect(RascOrbState.searching.speed == 0.68)
        #expect(RascOrbState.refining.thinkingOrbState.rawValue == "shaping")
        #expect(RascOrbState.refining.speed == 1)
        #expect(RascOrbState.connecting.thinkingOrbState.rawValue == "connecting")
        #expect(RascOrbState.connecting.speed == 0.58)
        #expect(RascOrbState.composing.thinkingOrbState.rawValue == "composing")
        #expect(RascOrbState.composing.speed == 0.48)
        #expect(RascOrbState.listening.thinkingOrbState.rawValue == "listening")
        #expect(RascOrbState.listening.speed == 0.9)
        #expect(RascOrbState.note.isPaused)
        #expect(!RascOrbState.searching.isPaused)
        #expect(!RascOrbState.refining.isPaused)
        #expect(!RascOrbState.connecting.isPaused)
        #expect(RascOrbState.composing.isPaused)
        #expect(!RascOrbState.listening.isPaused)
    }

    @Test
    func openingSearchClosesCommandPalette() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.openCommandPalette()
        #expect(session.surface == .commandPalette)

        try await session.openSearch()

        #expect(session.surface == .search)
        #expect(session.filteredCommands == expectedPaletteCommands(for: session))
    }

    @Test
    func paletteOffersANextStepWithTheTypedTextWhenNothingMatches() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.userDefaults)
        session.text = "Ideia em andamento"

        session.openCommandPalette()
        session.commandPaletteQuery = "xyzzy"
        #expect(session.paletteHasNoMatches)
        #expect(session.filteredCommands == [.searchTypedText, .newScratchWithTypedText])
        #expect(session.attemptSelectedCommandExecution() == .allowed)

        session.commandPaletteQuery = "sett"
        #expect(!session.paletteHasNoMatches)

        // The open thought is saved before a new scratch takes its place.
        try await session.startNewScratch(with: "xyzzy")
        #expect(session.surface == .editor)
        #expect(session.text == "xyzzy")
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["Ideia em andamento"])
    }

    @Test
    func aScratchMadeFromTypedTextIsSavedWithoutTypingMore() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.userDefaults)
        try await session.startNewScratch(with: "xyzzy")
        let deadline = ContinuousClock.now + .seconds(20)
        while try await fixture.repository.fetchAllNonDeleted().isEmpty, .now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["xyzzy"])
    }

    @Test
    func quickSearchStartsAScratchOnlyWhenThereIsNothingToOpen() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        _ = try await fixture.repository.createScratch(content: "Comprar pão")
        let session = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.userDefaults)
        try await session.openSearch(query: "leite")
        #expect(session.searchResults.isEmpty)

        // Typed so fast that the list still shows the last search: the thought exists, so nothing is created.
        session.searchQuery = "pão"
        try await session.startNewScratchFromSearch()
        #expect(session.surface == .search)
        #expect(session.searchResults.count == 1)

        session.searchQuery = "  leite "
        try await session.startNewScratchFromSearch()
        #expect(session.surface == .editor)
        #expect(session.text == "leite")

        try await session.openSearch(query: "   ")
        try await session.startNewScratchFromSearch()
        #expect(session.surface == .search)
    }

    @Test
    func openingCommandPaletteClosesSearch() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        try await session.openSearch()
        session.searchQuery = "queue"

        session.openCommandPalette()

        #expect(session.surface == .commandPalette)
        #expect(session.searchQuery.isEmpty)
    }

    @Test
    func escapeDismissesCommandPaletteBeforeSearch() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.openCommandPalette()
        #expect(session.handleEscape())
        #expect(session.surface == .editor)

        try await session.openSearch()
        #expect(session.handleEscape())
        #expect(session.surface == .editor)
    }

    @Test
    func escapeFromEditorDoesNotConsumeEvent() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        #expect(!session.handleEscape())
        #expect(session.surface == .editor)
    }

    @Test
    func commandPaletteDefaultSelectionIsNeverDiscard() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        // Empty scratch, palette opened from the editor: no completion commands.
        session.openCommandPalette()
        #expect(session.filteredCommands.first == .newScratch)
        #expect(session.selectedCommand() != .discardNote)
        session.closeCommandPalette()

        // Editor with persistable content: Keep is the first command, never Discard.
        session.text = "unfinished thought"
        session.openCommandPalette()
        #expect(session.selectedCommand() == .keep)

        // Explicit filter surfaces Discard Note; clearing the filter is back to Keep.
        session.insertCommandPaletteText("discard")
        #expect(session.filteredCommands == [.discardNote])
        #expect(session.selectedCommandIndex == 0)

        for _ in 0..<"discard".count {
            session.deleteCommandPaletteText()
        }
        #expect(session.commandPaletteQuery.isEmpty)
        #expect(session.selectedCommand() == .keep)
    }

    @Test
    func commandPaletteQueryFindsKeyboardShortcuts() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.openCommandPalette()
        session.insertCommandPaletteText("shortcuts")

        #expect(session.filteredCommands == [.keyboardShortcuts])
        #expect(session.selectedCommandIndex == 0)

        session.deleteCommandPaletteText()
        #expect(session.commandPaletteQuery == "shortcut")
        #expect(session.filteredCommands == [.keyboardShortcuts])
    }

    @Test
    func commandPaletteListsKeepWhenTheEditorHasText() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        #expect(session.filteredCommands.first == .keep)
        #expect(session.filteredCommands.contains(.copyNote))
        #expect(session.filteredCommands.contains(.shareNote))
        #expect(session.filteredCommands.contains(.discardNote))
        #expect(!session.filteredCommands.contains(.unkeep))
    }

    @Test
    func commandPaletteHidesCompletionWhileRefining() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            refinementProvider: ControlledRefinementProvider(),
            userDefaults: fixture.userDefaults
        )
        session.text = "refine this"
        session.startRefinement()
        session.openCommandPalette()

        #expect(session.surface == .commandPalette)
        #expect(!session.filteredCommands.contains(.keep))
        #expect(!session.filteredCommands.contains(.discardNote))
    }

    @Test
    func commandPaletteListsAllCommands() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.openCommandPalette()

        #expect(!session.filteredCommands.contains(.showOlderThanAWeek))
        #expect(session.filteredCommands == expectedPaletteCommands(for: session))

        let hidden = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults,
            isReturnSectionHidden: { true }
        )
        hidden.openCommandPalette()

        #expect(PaletteCommand.showOlderThanAWeek.title == "Show Older than a week")
        #expect(hidden.filteredCommands.contains(.showOlderThanAWeek))
        let home = hidden.filteredCommands.firstIndex(of: .openHome)
        #expect(hidden.filteredCommands.firstIndex(of: .showOlderThanAWeek) == home.map { $0 + 1 })
        #expect(hidden.filteredCommands == expectedPaletteCommands(for: hidden, includesShowOlderThanAWeek: true))
    }

    @Test
    func commandPaletteNavigationStaysWithinAllCommands() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.openCommandPalette()
        let commands = expectedPaletteCommands(for: session)
        session.selectCommand(at: commands.count - 1)

        session.moveCommandSelection(by: 1)
        #expect(session.selectedCommandIndex == commands.count - 1)
    }

    @Test
    func selectedCommandReturnsCurrentChoice() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.openCommandPalette()
        let commands = expectedPaletteCommands(for: session)
        session.selectCommand(at: commands.firstIndex(of: .refine) ?? 0)

        #expect(session.selectedCommand() == .refine)
    }

    @Test
    func startingRefinementClosesCommandPalette() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            refinementProvider: ControlledRefinementProvider(),
            userDefaults: fixture.userDefaults
        )
        session.text = "refine this"

        session.openCommandPalette()
        session.startRefinement()

        #expect(session.surface == .refining)
    }

    @Test
    func focusRequestHelpersIncrementCounters() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }
        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )

        session.requestSearchFocus()
        session.requestCommandPaletteKeyFocus()

        #expect(session.searchFocusRequest == 1)
        #expect(session.commandPaletteKeyFocusRequest == 1)
    }

    private func expectedPaletteCommands(
        for session: ScratchpadSession,
        includesShowOlderThanAWeek: Bool = false
    ) -> [PaletteCommand] {
        PaletteCommand.availableCommands(
            isKept: session.isActiveNoteKept,
            hasPersistableContent: session.hasPersistableContent,
            canPerformCompletion: session.canPerformThoughtCompletion,
            // The session reads the shared voice-enabled state at render time;
            // match it so the expectation is independent of local preferences.
            includesVoiceCapture: VoiceCapture.shared.enabled,
            includesShowOlderThanAWeek: includesShowOlderThanAWeek
        )
    }

    private func makeFixture() throws -> Fixture {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension("sqlite")
        let suiteName = "RascTests.\(UUID().uuidString)"
        let userDefaults = try #require(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
        return Fixture(
            databaseURL: databaseURL,
            repository: try NoteRepository(databaseURL: databaseURL),
            userDefaults: userDefaults,
            suiteName: suiteName
        )
    }
}

private struct Fixture {
    let databaseURL: URL
    let repository: NoteRepository
    let userDefaults: UserDefaults
    let suiteName: String

    func remove() {
        userDefaults.removePersistentDomain(forName: suiteName)
    }
}

private struct ControlledRefinementProvider: RefinementProvider {
    let metadata = RefinementMetadata(
        provider: "test",
        modelIdentifier: "test",
        promptVersion: "test"
    )

    func availability(for _: RefinementRequest) async -> RefinementAvailability {
        .available
    }

    func refine(_ request: RefinementRequest) async throws -> RefinementResult {
        try await Task.sleep(for: .milliseconds(50))
        return RefinementResult(
            decision: .changed,
            kind: .messyText,
            text: "Refined \(request.inputText)"
        )
    }
}

@MainActor
@Suite
struct CommandPaletteDestructiveGateTests {
    private func makeFixture() throws -> Fixture {
        let databaseURL = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension("sqlite")
        let suiteName = "RascTests.\(UUID().uuidString)"
        let userDefaults = try #require(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
        return Fixture(
            databaseURL: databaseURL,
            repository: try NoteRepository(databaseURL: databaseURL),
            userDefaults: userDefaults,
            suiteName: suiteName
        )
    }

    @Test
    func discardReachedByFilteringRequiresConfirmation() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        #expect(session.filteredCommands == [.discardNote])
        #expect(session.selectedCommand() == .discardNote)
        #expect(!session.selectionWasDeliberate)

        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)
        #expect(session.destructiveConfirmationRequested)

        // The second Return executes.
        #expect(session.attemptSelectedCommandExecution() == .allowed)
        #expect(!session.destructiveConfirmationRequested)
    }

    @Test
    func typingAgainResetsThePendingConfirmation() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)

        session.deleteCommandPaletteText()
        #expect(session.filteredCommands == [.discardNote])
        #expect(!session.destructiveConfirmationRequested)
        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)
    }

    @Test
    func deliberateNavigationExecutesDiscardInOneStep() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        session.moveCommandSelection(by: 1)
        #expect(session.selectionWasDeliberate)

        #expect(session.attemptSelectedCommandExecution() == .allowed)
    }

    @Test
    func pointerSelectionExecutesDiscardInOneStep() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        session.selectCommand(at: 0)
        #expect(session.attemptSelectedCommandExecution() == .allowed)
    }

    @Test
    func navigationAlsoClearsTheConfirmation() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)
        session.moveCommandSelection(by: 1)
        #expect(session.selectionWasDeliberate)
        #expect(!session.destructiveConfirmationRequested)
    }

    @Test
    func closeAndReopenStartsWithoutPendingConfirmation() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)
        session.closeCommandPalette()

        session.openCommandPalette()
        #expect(!session.destructiveConfirmationRequested)
        #expect(!session.selectionWasDeliberate)
        #expect(session.attemptSelectedCommandExecution() == .allowed)
    }

    @Test
    func escapeCancelsPendingDiscardConfirmationBeforeClosingPalette() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "unfinished thought"
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)
        #expect(session.destructiveConfirmationRequested)

        // First Escape cancels only the confirmation; palette stays open.
        #expect(session.handleEscape())
        #expect(session.surface == .commandPalette)
        #expect(!session.destructiveConfirmationRequested)

        // Second Escape closes the palette.
        #expect(session.handleEscape())
        #expect(session.surface == .editor)
    }

    @Test
    func substantialNoteRequiresDiscardConfirmationEvenAfterDeliberateNavigation() throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = String(repeating: "a", count: 260)
        session.openCommandPalette()

        session.insertCommandPaletteText("discard")
        session.moveCommandSelection(by: 1)
        #expect(session.selectionWasDeliberate)
        #expect(session.isSubstantialContentForDiscardConfirmation)

        // Substantial note still asks for Return confirmation once.
        #expect(session.attemptSelectedCommandExecution() == .requiresConfirmation)
        #expect(session.destructiveConfirmationRequested)
        #expect(session.attemptSelectedCommandExecution() == .allowed)
    }

    @Test
    func escapeDismissesEditorFeedbackBannersBeforeHidingPanel() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            userDefaults: fixture.userDefaults
        )
        session.text = "draft to discard"
        try await session.flush()
        try await session.discardActiveNote()
        #expect(session.lastDiscard != nil)

        let focusBefore = session.focusRequest
        #expect(session.handleEscape())
        #expect(session.lastDiscard == nil)
        #expect(session.focusRequest == focusBefore + 1)
        #expect(!session.handleEscape())
    }

    @Test
    func openCommandPaletteIsIgnoredWhileRefinementPreviewIsActive() async throws {
        let fixture = try makeFixture()
        defer { fixture.remove() }

        let session = ScratchpadSession(
            repository: fixture.repository,
            refinementProvider: PaletteGuardRefinementProvider(),
            userDefaults: fixture.userDefaults
        )
        session.text = "raw sentence"
        session.startRefinement()

        let deadline = Date().addingTimeInterval(60)
        while session.surface != .refinementPreview, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(session.surface == .refinementPreview)

        session.openCommandPalette()
        #expect(session.surface == .refinementPreview)
        #expect(session.refinementPreview != nil)
    }
}

private struct PaletteGuardRefinementProvider: RefinementProvider {
    let metadata = RefinementMetadata(
        provider: "test",
        modelIdentifier: "test-v1",
        promptVersion: "test"
    )

    func availability(for _: RefinementRequest) async -> RefinementAvailability {
        .available
    }

    func refine(_: RefinementRequest) async throws -> RefinementResult {
        RefinementResult(decision: .changed, kind: .messyText, text: "Refined sentence.")
    }
}
