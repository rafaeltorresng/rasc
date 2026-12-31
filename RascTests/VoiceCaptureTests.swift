import Accelerate
import AppKit
import AVFoundation
import Combine
import Foundation
import FluidAudio
import GRDB
import KeyboardShortcuts
import SwiftUI
import Testing
@testable import Rasc
@testable import RascCore

@MainActor
@Suite(.serialized)
struct VoiceCaptureTests {
    @Test func outputPreferenceDefaultsToScratchpadAndPersists() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(enabled: false)
        #expect(capture.output == .scratchpad)
        #expect(capture.dictationAlsoCopiesToClipboard)
        #expect(capture.standaloneKeepsHistory)
        capture.setOutput(.insertAtCursor)
        #expect(capture.output == .insertAtCursor)
        capture.setOutput(.clipboard)
        #expect(capture.output == .clipboard)
        #expect(fixture.defaults.string(forKey: VoiceCapture.outputPreferenceKey) == "clipboard")
        capture.setDictationAlsoCopiesToClipboard(false)
        #expect(!capture.dictationAlsoCopiesToClipboard)
        #expect(fixture.defaults.object(forKey: VoiceCapture.dictationAlsoClipboardPreferenceKey) as? Bool == false)
        capture.setStandaloneKeepsHistory(false)
        #expect(!capture.standaloneKeepsHistory)
        #expect(fixture.defaults.object(forKey: VoiceCapture.standaloneHistoryPreferenceKey) as? Bool == false)
        capture.setStandaloneKeepsHistory(true)
        #expect(capture.standaloneKeepsHistory)
        #expect(fixture.defaults.bool(forKey: VoiceCapture.standaloneHistoryPreferenceKey))
    }

    @Test func clipboardModeCopiesTranscriptWithoutSavingNoteOrOpeningScratch() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        var openedScratch = false
        capture.onOpenScratch = { _, _ in openedScratch = true; return true }
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(!openedScratch)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func aTranscriptIsCleanedCorrectedWhereDoubtedAndItsAddressesJoined() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let said = "Did you did you ask Shoakim to write to ana.silva arroba empresa.com? Shoakim knows."
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: {},
            transcribe: { _, ready in
                await ready()
                let words = said.split(separator: " ").enumerated().map { index, word in
                    VoiceReading.Word(text: String(word), confidence: index == 5 ? 0.4 : 0.95)
                }
                return VoiceReading(said, words: words)
            },
            release: {}
        ), pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        #expect(await capture.addCustomWord(term: "Joaquim", alias: "") == nil)
        capture.activate()
        try await wait {
            if capture.phase == .listening { capture.finish() }
            return pasteboard.string(forType: .string) != nil
        }
        #expect(pasteboard.string(forType: .string) == "Did you ask Joaquim to write to ana.silva@empresa.com? Shoakim knows.")
    }

    @Test func customWordsCorrectTranscriptsAfterFillerRemovalOnlyOnceSaved() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(pasteboard: pasteboard, decode: { _ in "Uh, we schedule it with Kubeflo jobs." })
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        // The fake microphone delivers once, so on a slow machine the capture can finish by itself
        // before a poll sees it listening. The copied text is what matters.
        func dictate() async throws -> String? {
            let before = pasteboard.changeCount
            capture.activate()
            try await wait {
                if capture.phase == .listening { capture.finish() }
                return pasteboard.changeCount != before && (capture.phase == .copied || capture.phase == .idle)
            }
            let text = pasteboard.string(forType: .string)
            capture.cancel()
            try await wait { capture.phase == .idle }
            return text
        }

        // No custom words: the transcript is unchanged apart from filler removal.
        #expect(try await dictate() == "We schedule it with Kubeflo jobs.")

        #expect(await capture.addCustomWord(term: "Kubeflow", alias: "") == nil)
        #expect(await capture.addCustomWord(term: "kubeflow", alias: "") == "“Kubeflow” is already in your list.")
        #expect(try await dictate() == "We schedule it with Kubeflow jobs.")
        #expect(try await fixture.repository.voiceCustomWords().map(\.term) == ["Kubeflow"])

        // A fresh capture loads the saved list from the database.
        let reloaded = fixture.capture(pasteboard: pasteboard)
        try await wait { reloaded.customWords.map(\.term) == ["Kubeflow"] }

        let id = try #require(capture.customWords.first?.id)
        #expect(await capture.removeCustomWord(id: id) == nil)
        #expect(capture.customWords.isEmpty)
        #expect(try await dictate() == "We schedule it with Kubeflo jobs.")
    }

    @Test func clipboardModeSavesStandaloneHistoryOnlyWhenEnabled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(true)
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(await capture.flushForTermination())
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
        #expect(!notes[0].isKept)
    }

    @Test func insertModeFallsBackToClipboardWhenInsertionUnavailable() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.insertAtCursor)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        // No accessible target application in tests; must fall back cleanly.
        try await wait { capture.phase == .copiedFallback }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func fallbackDismissesAfterFourSecondsAndKeepsClipboard() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.insertAtCursor)
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .copiedFallback }
        try await Task.sleep(for: .seconds(4.3))
        #expect(capture.phase == .idle)
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
    }

    @Test func fallbackPreservesClipboardChangedDuringRecordingUntilExplicitCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard,
                                      insertResult: .copiedToClipboard(.insertionFailed))
        capture.setOutput(.insertAtCursor)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        pasteboard.clearContents()
        pasteboard.setString("new clipboard content", forType: .string)
        capture.finish()
        try await wait { capture.phase == .copiedFallback }
        #expect(capture.fallbackNeedsCopy)
        #expect(pasteboard.string(forType: .string) == "new clipboard content")
        capture.copyPendingClipboardTranscript()
        #expect(!capture.fallbackNeedsCopy)
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
    }

    @Test func successfulInsertionPreservesClipboardChangedDuringRecording() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard, insertResult: .inserted)
        capture.setOutput(.insertAtCursor)
        capture.setDictationAlsoCopiesToClipboard(true)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        pasteboard.clearContents()
        pasteboard.setString("new clipboard content", forType: .string)
        capture.finish()
        try await wait { capture.phase == .inserted }
        #expect(pasteboard.string(forType: .string) == "new clipboard content")
    }

    @Test func insertModeTransitionsToInsertedAndAllowsImmediateRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(
            presentWindows: false,
            pasteboard: pasteboard,
            insertResult: .inserted
        )
        capture.setOutput(.insertAtCursor)
        capture.setDictationAlsoCopiesToClipboard(false)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .inserted }
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)

        capture.activate()
        try await wait { capture.phase == .listening }
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func dictationDefaultsKeepClipboardAndLocalCopyEnabled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(
            presentWindows: false,
            pasteboard: pasteboard,
            insertResult: .inserted
        )
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(await capture.flushForTermination())
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
        #expect(!notes[0].isKept)
    }

    @Test func flushForTerminationWaitsForPendingStandaloneHistorySave() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let gate = NoteRepositoryTestGate()
        await fixture.repository.installTestGate(gate)
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(true)

        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        // Clipboard delivery must not block on SQLite standalone history persistence.
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")

        let flushTask = Task { await capture.flushForTermination() }
        await gate.waitForFirstEntry()
        gate.release()
        let flushed = await flushTask.value
        #expect(flushed)
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
    }

    @Test func voiceTextInsertionHandlesEmptyTrustAndMissingTarget() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        #expect(VoiceTextInsertion.insert("", target: nil, pasteboard: pasteboard, isTrusted: { true }) == .copiedToClipboard(.emptyText))
        #expect(pasteboard.string(forType: .string) == nil)

        #expect(VoiceTextInsertion.insert("Sem permissão", target: nil, pasteboard: pasteboard, isTrusted: { false }) == .copiedToClipboard(.noAccessibilityPermission))
        #expect(pasteboard.string(forType: .string) == "Sem permissão")

        #expect(VoiceTextInsertion.insert("Sem alvo", target: nil, pasteboard: pasteboard, isTrusted: { true }) == .copiedToClipboard(.noTargetApplication))
        #expect(pasteboard.string(forType: .string) == "Sem alvo")

        #expect(VoiceTextInsertion.insert("Próprio app", target: .current, pasteboard: pasteboard, isTrusted: { true }) == .copiedToClipboard(.noTargetApplication))
        #expect(pasteboard.string(forType: .string) == "Próprio app")
    }

    @Test func keyboardEventDetectionReadsTheBundleFrameworkNotItsIdentifier() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let electron = root.appendingPathComponent("Chat.app", isDirectory: true)
        let cef = root.appendingPathComponent("Browser.app", isDirectory: true)
        let chrome = root.appendingPathComponent("Chrome.app", isDirectory: true)
        let firefox = root.appendingPathComponent("Firefox.app", isDirectory: true)
        let native = root.appendingPathComponent("Notes.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: electron.appendingPathComponent("Contents/Frameworks/Electron Framework.framework", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: cef.appendingPathComponent("Contents/Frameworks/Chromium Embedded Framework.framework", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: chrome.appendingPathComponent("Contents/Frameworks/Google Chrome Framework.framework", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: firefox.appendingPathComponent("Contents/MacOS", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data().write(to: firefox.appendingPathComponent("Contents/MacOS/XUL"))
        try FileManager.default.createDirectory(
            at: native.appendingPathComponent("Contents/Frameworks", isDirectory: true),
            withIntermediateDirectories: true
        )

        #expect(VoiceTextInsertion.isElectronBundle(at: electron))
        #expect(VoiceTextInsertion.isElectronBundle(at: cef))
        #expect(VoiceTextInsertion.isElectronBundle(at: chrome))
        #expect(VoiceTextInsertion.isElectronBundle(at: firefox))
        #expect(!VoiceTextInsertion.isElectronBundle(at: native))
        #expect(!VoiceTextInsertion.isElectronBundle(at: root.appendingPathComponent("Missing.app")))
    }

    @Test func expectedValueHandlesSelectionsEmojiAndElectronPlaceholder() {
        #expect(VoiceTextInsertion.expectedValue(
            afterInserting: "there", in: "hello world", selectionLocation: 6, selectionLength: 5
        ) == "hello there")
        #expect(VoiceTextInsertion.expectedValue(
            afterInserting: "🙂", in: "Hi 👋", selectionLocation: 3, selectionLength: 2
        ) == "Hi 🙂")
        #expect(VoiceTextInsertion.expectedValue(
            afterInserting: "line\nbreak", in: "", selectionLocation: 0, selectionLength: 0
        ) == "line\nbreak")
        #expect(VoiceTextInsertion.expectedValue(
            afterInserting: "text", in: "a", selectionLocation: 5, selectionLength: 0
        ) == nil)
        #expect(VoiceTextInsertion.expectedValue(
            afterInserting: "text", in: "\n", selectionLocation: 0, selectionLength: 0,
            treatsLoneNewlineAsPlaceholder: true
        ) == "text")
        #expect(VoiceTextInsertion.expectedValue(
            afterInserting: "text", in: "\n", selectionLocation: 0, selectionLength: 0
        ) == "text\n")
    }

    @Test func outputNeedsAccessibilityTracksOutputAndTrustState() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let untrusted = fixture.capture(enabled: false, accessibilityTrusted: false)
        #expect(!untrusted.outputNeedsAccessibility)
        untrusted.setOutput(.insertAtCursor)
        #expect(untrusted.outputNeedsAccessibility)

        let trusted = fixture.capture(enabled: false, accessibilityTrusted: true)
        trusted.setOutput(.insertAtCursor)
        #expect(!trusted.outputNeedsAccessibility)
    }

    @Test func assignedShortcutRegistersOnlyWhileVoiceCaptureIsEnabled() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let previous = KeyboardShortcuts.getShortcut(for: .voiceCapture)
        let capture = fixture.capture(enabled: false, presentWindows: true)
        defer {
            capture.setEnabled(false)
            KeyboardShortcuts.removeHandler(for: .voiceCapture)
            KeyboardShortcuts.setShortcut(previous, for: .voiceCapture)
            KeyboardShortcuts.enable(.voiceCapture)
        }

        KeyboardShortcuts.setShortcut(nil, for: .voiceCapture)
        capture.setEnabled(true)
        #expect(!capture.shortcutIsActive)

        let chord = KeyboardShortcuts.Shortcut(.f18, modifiers: [.control, .option, .shift, .command])
        KeyboardShortcuts.setShortcut(chord, for: .voiceCapture)
        capture.refreshShortcut()
        #expect(capture.shortcutIsActive)
        #expect(KeyboardShortcuts.isEnabled(for: .voiceCapture))

        capture.setEnabled(false)
        #expect(!capture.shortcutIsActive)
        #expect(!KeyboardShortcuts.isEnabled(for: .voiceCapture))
        #expect(KeyboardShortcuts.getShortcut(for: .voiceCapture) == chord)

        capture.setEnabled(true)
        #expect(capture.shortcutIsActive)
    }

    @Test func disabledCaptureLeavesMicrophoneIdle() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(enabled: false)
        capture.activate(fromShortcut: true)
        #expect(capture.phase == .idle)
        #expect(await fixture.input.starts == 0)
        #expect(await fixture.input.requests == 0)
    }

    @Test func enabledLaunchPreparesSpeechAndDefersMemoryReleaseUntilAfterCapture() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let model = ModelReadinessProbe()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: { try await model.prepare() },
            transcribe: { _, ready in
                try await model.waitUntilReady()
                await ready()
                return "Prepared during capture."
            }, release: { await model.release() }
        ))
        try await wait { capture.setup == .installed }
        #expect(await model.preparations == 0)
        capture.prepareModel()
        try await wait { capture.setup == .preparing }
        await model.waitUntilPrepared()
        #expect(await model.preparations == 1)
        #expect(await fixture.input.starts == 0)
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.releaseModelWhenSafe()
        capture.finish()
        try await wait { capture.phase == .waitingForModel }
        #expect(await model.releases == 0)
        #expect(await fixture.input.active == nil)
        await model.makeReady()
        try await wait { capture.phase == .idle }
        #expect(await model.preparations == 1)
        #expect(await model.releases == 1)
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["Prepared during capture."])
    }

    @Test func modelTimeoutRetainsAudioForRetryAndIgnoresLateResults() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let stale = DecodeGate()
        let attempts = ModelReadinessProbe()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: {}, transcribe: { _, ready in
                if await attempts.nextAttempt() == 1 { return VoiceReading(await stale.wait()) }
                await ready()
                return "Recovered from the same recording."
            }, release: {}
        ), modelTimeout: .milliseconds(110))
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        await stale.waitUntilEntered()
        try await wait { capture.phase == .issue(.modelTimeout) }
        #expect(capture.canRetryAudio)
        capture.recover()
        try await wait { capture.phase == .idle }
        await stale.release()
        #expect(await fixture.input.starts == 1)
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["Recovered from the same recording."])
    }

    @Test func lowDiskFailureKeepsTheRecordingReadyToRetry() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let attempts = ModelReadinessProbe()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: {}, transcribe: { _, ready in
                if await attempts.nextAttempt() == 1 { throw VoiceModel.PreparationError.lowDiskSpace }
                await ready()
                return "Saved after freeing space."
            }, release: {}
        ))
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .issue(.lowDiskSpace) }
        #expect(capture.canRetryAudio)
        capture.recover()
        try await wait { capture.phase == .idle }
        #expect(await fixture.input.starts == 1)
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["Saved after freeing space."])
    }

    @Test func downloadModelReportsProgressInstallsPreparesAndAllowsRemoval() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = DownloadStateProbe()
        let gate = DecodeGate()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { store.available },
            hasInstalledAssets: { store.installed },
            downloadSizeBytes: { 1000 },
            download: { progress in
                progress(400, 1000)
                _ = await gate.wait()
                progress(1000, 1000)
                store.markInstalled()
            },
            removeInstalled: { store.markRemoved() },
            prepare: { store.recordPrepare() },
            transcribe: { _, ready in await ready(); return "Downloaded." },
            release: { store.recordRelease() }
        ))
        try await wait { capture.setup == .missing }
        #expect(!capture.canRemoveInstalledModel)
        capture.downloadModel()
        await gate.waitUntilEntered()
        try await wait {
            if case .downloading(let downloaded, let total) = capture.setup {
                return downloaded >= 400 && total == 1000
            }
            return false
        }
        await gate.release()
        try await wait { capture.setup == .installed }
        #expect(capture.canRemoveInstalledModel)
        #expect(store.prepares == 1)

        capture.removeInstalledModel()
        try await wait { capture.setup == .missing }
        #expect(!capture.canRemoveInstalledModel)
        #expect(store.releases == 1)
        #expect(store.removals == 1)
    }

    @Test func cancellingModelDownloadRestoresMissingWithoutPreparing() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = DownloadStateProbe()
        let gate = DecodeGate()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { store.available },
            hasInstalledAssets: { store.installed },
            downloadSizeBytes: { 1000 },
            download: { progress in
                progress(250, 1000)
                _ = await gate.wait()
                try Task.checkCancellation()
            },
            removeInstalled: {},
            prepare: { store.recordPrepare() },
            transcribe: { _, ready in await ready(); return "" },
            release: {}
        ))
        try await wait { capture.setup == .missing }
        capture.downloadModel()
        await gate.waitUntilEntered()
        try await wait {
            if case .downloading = capture.setup { return true }
            return false
        }
        capture.cancelModelDownload()
        await gate.release()
        try await wait { capture.setup == .missing }
        #expect(store.prepares == 0)
    }

    @Test func interruptedDownloadRecoversOnRetryAndLowDiskMapsCorrectly() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = DownloadStateProbe()
        let attempts = ModelReadinessProbe()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { store.available },
            hasInstalledAssets: { store.installed },
            downloadSizeBytes: { 1000 },
            download: { _ in
                switch await attempts.nextAttempt() {
                case 1: throw VoiceModel.PreparationError.lowDiskSpace
                case 2: throw URLError(.networkConnectionLost)
                default: store.markInstalled()
                }
            },
            removeInstalled: {},
            prepare: { store.recordPrepare() },
            transcribe: { _, ready in await ready(); return "" },
            release: {}
        ))
        try await wait { capture.setup == .missing }
        capture.downloadModel()
        try await wait { capture.setup == .lowDiskSpace }

        capture.downloadModel()
        try await wait { capture.setup == .downloadFailed }

        capture.downloadModel()
        try await wait { capture.setup == .installed }
        #expect(capture.canRemoveInstalledModel)
        #expect(store.prepares == 1)
    }

    @Test func resourceConstraintReleasesAndRepreparesWhenPressureSubsides() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = DownloadStateProbe()
        store.markInstalled()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { store.available },
            hasInstalledAssets: { store.installed },
            prepare: { store.recordPrepare() },
            transcribe: { _, ready in await ready(); return "" },
            release: { store.recordRelease() }
        ))
        try await wait { capture.setup == .installed }
        #expect(store.prepares == 0)
        capture.prepareModel()
        try await wait { store.prepares == 1 }

        capture.handleResourceConstraint()
        try await wait { store.releases == 1 }

        // A second constraint before reprepare completes cancels the pending reprepare.
        capture.scheduleReprepareAfterConstraint(delay: .milliseconds(80))
        capture.handleResourceConstraint()
        try await wait { store.releases == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.prepares == 1)

        // Once normal/wake arrives without another constraint, the model re-prepares.
        capture.scheduleReprepareAfterConstraint(delay: .milliseconds(20))
        try await wait { store.prepares == 2 }
    }

    @Test func repeatedSleepWakeAndFluctuatingMemoryPressureAvoidsReloadLoops() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = DownloadStateProbe()
        store.markInstalled()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { store.available },
            hasInstalledAssets: { store.installed },
            prepare: { store.recordPrepare() },
            transcribe: { _, ready in await ready(); return "" },
            release: { store.recordRelease() }
        ))
        try await wait { capture.setup == .installed }
        #expect(store.prepares == 0)
        capture.prepareModel()
        try await wait { store.prepares == 1 }

        // Spurious .normal memory pressure while already prepared must be a no-op.
        capture.scheduleReprepareAfterConstraint(delay: .milliseconds(15))
        try await Task.sleep(for: .milliseconds(40))
        #expect(store.prepares == 1)

        // Repeated sleep/wake cycles stay 1:1 with zero extra reloads.
        for cycle in 1...10 {
            capture.handleResourceConstraint()
            try await wait { store.releases == cycle }
            capture.scheduleReprepareAfterConstraint(delay: .milliseconds(15))
            try await wait { store.prepares == cycle + 1 }
        }

        // Rapidly fluctuating pressure bursts coalesce into a single re-prepare after settling.
        let baseReleases = store.releases
        let basePrepares = store.prepares
        for _ in 0..<5 {
            capture.handleResourceConstraint()
            capture.scheduleReprepareAfterConstraint(delay: .milliseconds(150))
        }
        try await wait { store.releases == baseReleases + 5 }
        try await wait { store.prepares == basePrepares + 1 }
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.prepares == basePrepares + 1)
    }

    @Test func repeatedPreparationFailuresDoNotLoopOnWakeOrNormalPressure() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let store = DownloadStateProbe()
        store.markInstalled()
        let attempts = ModelReadinessProbe()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { store.available },
            hasInstalledAssets: { store.installed },
            prepare: {
                store.recordPrepare()
                switch await attempts.nextAttempt() {
                case 1: throw VoiceModel.PreparationError.unavailable
                case 2: throw VoiceModel.PreparationError.lowDiskSpace
                default: break
                }
            },
            transcribe: { _, ready in await ready(); return "" },
            release: { store.recordRelease() }
        ))
        try await wait { capture.setup == .installed }
        #expect(store.prepares == 0)
        capture.prepareModel()
        try await wait { capture.setup == .failed }
        #expect(store.prepares == 1)

        // Wake / .normal pressure must not re-trigger failed preparation.
        capture.handleResourceConstraint()
        capture.scheduleReprepareAfterConstraint(delay: .milliseconds(15))
        try await Task.sleep(for: .milliseconds(40))
        #expect(store.prepares == 1)
        #expect(capture.setup == .failed)

        // Explicit retry hitting lowDiskSpace also does not loop on subsequent wake.
        capture.prepareModel()
        try await wait { capture.setup == .lowDiskSpace }
        #expect(store.prepares == 2)
        capture.handleResourceConstraint()
        capture.scheduleReprepareAfterConstraint(delay: .milliseconds(15))
        try await Task.sleep(for: .milliseconds(40))
        #expect(store.prepares == 2)
        #expect(capture.setup == .lowDiskSpace)

        // Explicit recovery succeeds and restores adaptive lifecycle.
        capture.prepareModel()
        try await wait { capture.setup == .installed }
        #expect(store.prepares == 3)
        capture.handleResourceConstraint()
        capture.scheduleReprepareAfterConstraint(delay: .milliseconds(15))
        try await wait { store.prepares == 4 }
    }

    @Test func voiceModelRepeatedFailuresLeaveNoStuckLoadingState() async throws {
        let model = VoiceModel()
        for _ in 1...3 {
            await #expect(throws: VoiceModel.PreparationError.unavailable) {
                try await model.prepare()
            }
        }
        await model.releaseForMemoryPressure()
        await #expect(throws: VoiceModel.PreparationError.unavailable) {
            try await model.prepare()
        }
    }

    @Test func meterUpdatesStayLocalToTheRecordingMeter() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        var coordinatorChanges = 0
        var meterChanges = 0
        let coordinator = capture.objectWillChange.sink { coordinatorChanges += 1 }
        let meter = capture.inputLevel.objectWillChange.sink { meterChanges += 1 }
        withExtendedLifetime((coordinator, meter)) {
            capture.inputLevel.update(0.2)
            capture.inputLevel.update(0.2)
            capture.inputLevel.update(0.4)
            #expect(meterChanges == 2)
            #expect(coordinatorChanges == 0)
        }
    }

    @Test func opensAnOrdinaryScratchThatCanBeEditedRefinedAndKept() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let provider = VoiceHandoffRefinementProvider()
        let session = ScratchpadSession(repository: fixture.repository, refinementProvider: provider,
                                        userDefaults: fixture.defaults)
        session.text = "An unfinished typed thought"
        let capture = fixture.capture()
        capture.onOpenScratch = { id, _ in (try? await session.openNote(id: id)) == true }
        capture.activate()
        try await wait { capture.phase == .listening }
        #expect(capture.hasUnsavedAudio)
        capture.finish()
        capture.finish()
        try await wait { capture.phase == .idle }

        let transcript = "Talvez não fazer o deploy ainda."
        #expect(session.text == transcript)
        #expect(session.surface == .editor)
        #expect(session.editorSelection == nil)
        #expect(!session.isActiveNoteKept)
        #expect(await provider.requests.isEmpty)
        let saved = try await fixture.repository.fetchAllNonDeleted()
        #expect(saved.count == 2)
        let typed = try #require(saved.first { $0.content == "An unfinished typed thought" })
        let voice = try #require(saved.first { $0.content == transcript })
        #expect(!voice.isKept)
        #expect(!capture.hasUnsavedAudio)
        #expect(await fixture.input.active == nil)

        session.text = "Talvez não fazer o deploy hoje."
        session.scheduleAutosave()
        try await session.flush()
        #expect(try await fixture.repository.fetch(id: voice.id)?.content == session.text)
        session.startRefinement()
        try await wait { session.surface == .refinementPreview }
        #expect(await provider.requests.first?.snapshot.text == session.text)
        try await session.acceptRefinement()
        let outcome = try await session.keepActiveNote()
        #expect(outcome == .keptShouldHide)
        #expect(try await fixture.repository.fetch(id: voice.id)?.content == VoiceHandoffRefinementProvider.suggestion)
        #expect(try await fixture.repository.fetch(id: voice.id)?.isKept == true)
        #expect(try await fixture.repository.fetch(id: typed.id) == typed)
    }

    @Test func repeatedCancellationStopsInputWithoutKeepingAnything() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        for _ in 0..<40 {
            capture.activate()
            try await wait { capture.phase == .listening }
            capture.cancel()
            capture.cancel()
            try await wait { capture.phase == .idle }
        }
        #expect(await fixture.input.starts == 40)
        #expect(await fixture.input.stops == 40)
        #expect(await fixture.input.active == nil)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func lateDecodeCannotReplaceANewSession() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let gate = DecodeGate()
        let capture = fixture.capture(decode: { _ in await gate.wait() })
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        await gate.waitUntilEntered()
        capture.cancel()
        try await wait { capture.phase == .idle }
        capture.activate()
        try await wait { capture.phase == .listening }
        await gate.release()
        try await Task.sleep(for: .milliseconds(40))
        #expect(capture.phase == .listening)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func routesDenialAndSilenceWithoutWriting() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let denied = fixture.capture(authorization: .denied)
        denied.activate()
        try await wait { denied.phase == .issue(.permission) }
        #expect(await fixture.input.starts == 0)
        #expect(await fixture.input.requests == 0)
        let silence = fixture.capture(audible: false)
        silence.activate()
        try await wait { silence.phase == .listening }
        silence.finish()
        try await wait { silence.phase == .issue(.noSpeech) }
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
        #expect(await fixture.input.active == nil)
    }

    @Test func systemPermissionIsRequestedOnlyOnExplicitStart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(authorization: .notDetermined)
        #expect(await fixture.input.requests == 0)
        capture.activate()
        try await wait { capture.phase == .listening }
        #expect(await fixture.input.requests == 1)
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func interruptionOpensRecoverableTextAndDiscardUsesTheScratchpad() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let session = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.defaults)
        var interrupted = false
        let capture = fixture.capture()
        capture.onOpenScratch = { id, endedEarly in
            interrupted = endedEarly
            return (try? await session.openNote(id: id)) == true
        }
        capture.activate()
        try await wait { capture.phase == .listening }
        await fixture.input.interrupt()
        try await wait { capture.phase == .idle }
        #expect(interrupted)
        #expect(session.text == "Talvez não fazer o deploy ainda.")

        session.text = "Ainda não."
        try await session.flush()
        let restarted = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.defaults)
        try await restarted.restore()
        #expect(restarted.text == "Ainda não.")
        #expect(await fixture.input.starts == 1)
        try await restarted.discardActiveNote()
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func disableCancelsCaptureAndPreventsRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.setEnabled(false)
        try await wait { capture.phase == .idle }
        capture.activate(fromShortcut: true)
        #expect(await fixture.input.active == nil)
        #expect(await fixture.input.starts == 1)
    }

    @Test func blockedHandoffPersistsTheThoughtAndRetriesOpeningTheSameNote() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let session = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.defaults)
        session.text = "Typed text stays in front"
        var canOpen = false
        let capture = fixture.capture()
        capture.onOpenScratch = { id, _ in
            (try? await session.openNote(id: id, canOpen: { canOpen })) == true
        }

        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .ready }
        #expect(session.text == "Typed text stays in front")
        let saved = try await fixture.repository.search("deploy", limit: 10)
        #expect(saved.count == 1)
        #expect(saved.first?.isKept == false)

        canOpen = true
        capture.activate()
        capture.activate()
        try await wait { capture.phase == .idle }
        #expect(session.text == saved.first?.content)
        #expect(try await fixture.repository.search("deploy", limit: 10).map(\.id) == saved.map(\.id))
        #expect(await fixture.input.starts == 1)
    }

    @Test func failedTranscriptSaveCanBeRetriedWithoutReopeningTheMicrophone() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let queue = try DatabaseQueue(path: fixture.database.path)
        defer { try? queue.close() }
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_note_insert BEFORE INSERT ON notes
                BEGIN SELECT RAISE(ABORT, 'injected'); END
                """)
        }
        let capture = fixture.capture()
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .issue(.persistence) }
        #expect(!capture.canChangeEnabled)
        #expect(!capture.hasUnsavedAudio)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)

        try await queue.write { db in try db.execute(sql: "DROP TRIGGER fail_note_insert") }
        capture.recover()
        try await wait { capture.phase == .idle }
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
        #expect(notes.first?.isKept == false)
        #expect(await fixture.input.starts == 1)
    }

    @Test func typingDuringHandoffKeepsTheCurrentEditorAndBothThoughts() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let session = ScratchpadSession(repository: fixture.repository, userDefaults: fixture.defaults)
        session.text = "Typed draft"
        let gate = NoteRepositoryTestGate()
        let capture = fixture.capture()
        capture.onOpenScratch = { id, _ in
            await fixture.repository.installTestGate(gate)
            return (try? await session.openNote(id: id)) == true
        }

        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .opening }
        await gate.waitForFirstEntry()
        session.text = "Typed draft with a new edit"
        gate.release()
        try await wait { capture.phase == .ready }

        #expect(session.text == "Typed draft with a new edit")
        try await session.flush()
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(Set(notes.map(\.content)) == ["Typed draft with a new edit", "Talvez não fazer o deploy ainda."])
    }

    @Test func migrationRecoversTheLegacyReviewAsAnUnfinishedSearchableThought() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "RascVoiceMigration-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "rasc.sqlite")
        let oldQueue = try DatabaseQueue(path: url.path)
        let pending = UUID()
        let typed = UUID()
        try AppDatabase.migrator.migrate(oldQueue, upTo: "v9_voice_review")
        try await oldQueue.write { db in
            let now = Date()
            try db.execute(
                sql: """
                    INSERT INTO notes (id, content, created_at, updated_at, deleted_at, kept_at, has_images)
                    VALUES (?, ?, ?, ?, NULL, NULL, 0)
                    """,
                arguments: [typed, "Typed scratch", now, now]
            )
            try db.execute(sql: "INSERT INTO voice_review (slot, id, content) VALUES (1, ?, ?)",
                           arguments: [pending, "Legacy voice draft"])
        }
        try oldQueue.close()

        let repository = try NoteRepository(databaseURL: url)
        defer { try? repository.closeForTesting() }
        let matches = try await repository.search("legacy", limit: 5)
        #expect(matches.map(\.id) == [pending])
        #expect(matches.first?.isKept == false)
        #expect(try await repository.fetch(id: typed)?.content == "Typed scratch")
    }

    @Test func shortBufferPreservesBoundarySamplesAndSealsAfterFinish() throws {
        let samples = [-0.2 as Float] + Array(repeating: 0.1 as Float, count: 1598) + [0.25]
        let buffer = MicBuffer(rate: 16_000)
        samples.withUnsafeBufferPointer { buffer.append($0) }
        let audio = buffer.audio()
        #expect(try audio.mono16k() == samples)
        #expect(audio.activitySeconds == 0.1)
        samples.withUnsafeBufferPointer { buffer.append($0) }
        #expect(buffer.status().count == 1600)
    }

    @Test func nativeRecordingStatusIsNonKeyAndRendersInBothAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        let windows = VoiceCaptureWindows(capture: capture)
        defer { windows.hideStatus() }
        capture.activate()
        try await wait { capture.phase == .listening }
        let app = NSApplication.shared
        let keyWindow = app.keyWindow
        windows.showStatus()
        let status = try #require(windows.status)
        #expect(status.isVisible)
        #expect(!status.canBecomeKey)
        #expect(app.keyWindow === keyWindow)
        #expect(status.collectionBehavior.contains(.fullScreenAuxiliary))
        windows.hideStatus()
        try await wait { !status.isVisible }

        for scheme in [ColorScheme.light, .dark] {
            let renderer = HomeSnapshotTests()
            try renderer.renderPNG(VoiceStatusView(capture: capture), width: 472, height: 78,
                                   scheme: scheme, name: "voice-listening-\(scheme)")
        }
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func escapeCancelUnderThresholdDiscardsImmediatelyWithoutPersistence() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var openedScratch = false
        let capture = fixture.capture(
            presentWindows: false,
            cancelConfirmationThreshold: .seconds(30),
            pasteboard: pasteboard
        )
        capture.onOpenScratch = { _, _ in openedScratch = true; return true }

        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .listening }
        capture.requestCancel(fromEscape: true)
        #expect(!capture.isConfirmingCancel)
        try await wait { capture.phase == .idle }
        #expect(!openedScratch)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func escapeCancelOverThresholdPromptsConfirmationRespectsGuardAndDiscardsOnSecondEscape() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            presentWindows: false,
            cancelConfirmationThreshold: .milliseconds(30),
            escapeConfirmGuard: .milliseconds(120),
            cancelConfirmationTimeout: .seconds(5)
        )

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(45))

        // First Escape triggers non-focus-stealing confirmation instead of discarding.
        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)
        #expect(capture.phase == .listening)
        #expect(capture.confirmCancelDurationSeconds >= 1)

        // Second Escape inside guard window is ignored to prevent accidental double-tap discard.
        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)
        #expect(capture.phase == .listening)

        // Second Escape after guard confirms discard cleanly.
        try await Task.sleep(for: .milliseconds(140))
        capture.requestCancel(fromEscape: true)
        try await wait { capture.phase == .idle }
        #expect(!capture.isConfirmingCancel)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func keepRecordingReleasesHeldTranscriptAndConfirmDiscardDropsItCleanly() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let probe = SpeechGate()
        let capture = fixture.capture(
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return VoiceReading(try await probe.waitResult("Confirmado com segurança."))
                },
                release: {}
            ),
            cancelConfirmationThreshold: .milliseconds(25),
            escapeConfirmGuard: .milliseconds(20),
            cancelConfirmationTimeout: .seconds(5),
            pasteboard: pasteboard
        )
        capture.setDictationDelivery(.clipboard)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(40))
        capture.finish()
        try await wait { capture.phase == .transcribing }

        // Ask to cancel >= threshold while transcribing, then let decode finish while dialog is up.
        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)
        await probe.finish(with: "Confirmado com segurança.")
        try await Task.sleep(for: .milliseconds(30))

        // Transcript must be held back while awaiting user confirmation.
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(capture.phase == .transcribing)

        // Keeping releases the held transcript cleanly.
        capture.keepRecording()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Confirmado com segurança.")
        #expect(!capture.isConfirmingCancel)
    }

    @Test func confirmDiscardDuringTranscribingPreventsLateDeliveryAndPersistence() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let probe = SpeechGate()
        let capture = fixture.capture(
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return VoiceReading(try await probe.waitResult("Texto descartado."))
                },
                release: {}
            ),
            cancelConfirmationThreshold: .milliseconds(25),
            escapeConfirmGuard: .milliseconds(20),
            cancelConfirmationTimeout: .seconds(5),
            pasteboard: pasteboard
        )
        capture.setDictationDelivery(.clipboard)
        capture.setStandaloneKeepsHistory(true)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(40))
        capture.finish()
        try await wait { capture.phase == .transcribing }

        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)
        await probe.finish(with: "Texto descartado.")
        try await Task.sleep(for: .milliseconds(25))
        capture.confirmDiscard()
        try await wait { capture.phase == .idle }

        #expect(pasteboard.string(forType: .string) == nil)
        #expect(await capture.flushForTermination())
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func confirmationTimeoutDefaultsSafelyToKeep() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            presentWindows: false,
            cancelConfirmationThreshold: .milliseconds(20),
            cancelConfirmationTimeout: .milliseconds(80)
        )

        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(35))
        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)

        try await wait { !capture.isConfirmingCancel }
        #expect(capture.phase == .listening)
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func dualIntentsSeparateDictationAndScratchpadAndSupportInsertedAndCopied() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var openedScratch = false
        let capture = fixture.capture(
            presentWindows: false,
            pasteboard: pasteboard,
            insertResult: .inserted
        )
        capture.onOpenScratch = { _, _ in openedScratch = true; return true }
        capture.setDictationDelivery(.insertAtCursor)
        capture.setDictationAlsoCopiesToClipboard(true)
        capture.setStandaloneKeepsHistory(false)

        // 1. Dictate inserts AND copies to clipboard without opening Scratchpad or saving a note.
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(!openedScratch)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)

        // 2. Voice to Scratchpad saves a thought and opens Scratchpad independently of Dictation delivery.
        pasteboard.clearContents()
        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .idle }
        #expect(openedScratch)
        #expect(pasteboard.string(forType: .string) == nil)
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
    }

    @Test func voiceConfirmationAndSettingsRenderInLightAndDarkAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            cancelConfirmationThreshold: .milliseconds(15),
            cancelConfirmationTimeout: .seconds(10)
        )
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(30))
        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)

        let renderer = HomeSnapshotTests()
        for scheme in [ColorScheme.light, .dark] {
            try renderer.renderPNG(
                VoiceStatusView(capture: capture),
                width: 472,
                height: 78,
                scheme: scheme,
                name: "voice-confirm-discard-\(scheme)"
            )
            try renderer.renderPNG(
                SettingsView(initialTab: .general),
                width: 540,
                height: 680,
                scheme: scheme,
                name: "settings-general-\(scheme)"
            )
            try renderer.renderPNG(
                SettingsView(initialTab: .shortcuts),
                width: 540,
                height: 680,
                scheme: scheme,
                name: "settings-shortcuts-\(scheme)"
            )
            try renderer.renderPNG(
                SettingsView(voiceCapture: capture, initialTab: .voice),
                width: 550,
                height: 680,
                scheme: scheme,
                name: "settings-voice-\(scheme)"
            )
            try renderer.renderPNG(
                SettingsView(initialTab: .refine),
                width: 550,
                height: 680,
                scheme: scheme,
                name: "settings-refine-\(scheme)"
            )
        }
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func voiceModelTranscriptionTimingComputesUnclampedRealTimeFactor() {
        let zero = VoiceModel.TranscriptionTiming(audioPrepareMs: 1.5, inferenceMs: 120, audioSeconds: 0)
        #expect(zero.audioPrepareMs == 1.5)
        #expect(zero.realTimeFactor == nil)

        let measured = VoiceModel.TranscriptionTiming(inferenceMs: 75, audioSeconds: 10)
        #expect(measured.realTimeFactor == 0.0075)
    }

    @Test func micBufferCompactsShortRecordingExcessCapacityAfterStop() {
        let rate = 48_000.0
        let buffer = MicBuffer(rate: rate)
        let sampleCount = 24_000 // 0.5 s vs 90 s (4,320,000) capacity
        let input = (0..<sampleCount).map { Float($0 % 97) * 0.001 }
        input.withUnsafeBufferPointer { buffer.append($0) }

        let audio = buffer.audio()
        #expect(audio.samples == input)
        #expect(audio.samples.capacity < Int(rate * 90) / 2)
    }

    @Test func dictateInsertsIntoInAppKeyWindowEditorAndKeepsClipboardAndLocalCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        textView.isEditable = true
        window.contentView = textView
        window.makeFirstResponder(textView)

        let capture = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { id, route in await fixture.input.start(id, audible: true, route: route) },
                stop: { id in await fixture.input.stop(id) }
            ),
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return "Hello inline dictation"
                },
                release: {}
            ),
            accessibilityTrusted: { false },
            pasteboard: pasteboard,
            insertText: { _, _, _ in
                Issue.record("External AX fallback should not run when in-app editor accepted text")
                return .copiedToClipboard(.noTargetApplication)
            },
            insertInCurrentApp: { text, _, _ in
                VoiceTextInsertion.insertIntoWindowEditor(text, window: window)
            },
            isCurrentAppFrontmost: { true }
        )
        capture.setEnabled(true)
        capture.connect(repository: fixture.repository)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }

        #expect(textView.string == "Hello inline dictation")
        #expect(pasteboard.string(forType: .string) == "Hello inline dictation")
        #expect(await capture.flushForTermination())
        let saved = try await fixture.repository.fetchAllNonDeleted()
        #expect(saved.map(\.content) == ["Hello inline dictation"])
        #expect(saved.map(\.origin) == [.dictation])
    }

    @Test func enableAndDownloadIfMissingTransitionsUncheckedThroughCheckToDownload() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let probe = DownloadStateProbe()
        probe.allowDownloadCompletion = false

        let capture = fixture.capture(
            enabled: false,
            speech: .init(
                assetsAvailable: { probe.available },
                hasInstalledAssets: { probe.installed },
                downloadSizeBytes: { 652_304_885 },
                download: { progress in
                    progress(326_152_442, 652_304_885)
                    while !probe.allowDownloadCompletion {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                    probe.markInstalled()
                },
                prepare: { probe.recordPrepare() },
                transcribe: { _, _ in "" },
                release: { probe.recordRelease() }
            )
        )

        capture.enableAndDownloadIfMissing()
        #expect(capture.enabled)
        try await wait {
            if case .downloading = capture.setup { return true }
            return false
        }
        probe.allowDownloadCompletion = true
        try await wait { capture.setup == .installed }
        #expect(probe.installed)
        #expect(probe.prepares == 1)
    }

    @Test func transcriptSanitizerStripsArtifactsAndUnknownOnlyTranscriptBecomesNoSpeech() async throws {
        let cleaned = VoiceTranscriptSanitizer.clean(
            "<unk> [BLANK_AUDIO]  <|en|>Hello   world\n  [silence] (silence) \n\nNext\t\tline  [unk]"
        )
        #expect(cleaned == "Hello world\n\nNext line")
        #expect(VoiceTranscriptSanitizer.clean("Line 1   here\nLine 2  [unk]") == "Line 1 here\nLine 2")
        #expect(VoiceTranscriptSanitizer.clean("  <unk> [silence]  ").isEmpty)

        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            presentWindows: false,
            decode: { _ in "  <unk> [BLANK_AUDIO] <|nospeech|> " }
        )
        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .issue(.noSpeech) }
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func dictateAndScratchpadDeliverTranscriptWithoutHesitations() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(
            presentWindows: false,
            pasteboard: pasteboard,
            insertResult: .inserted,
            decode: { _ in "Um, talvez não fazer o deploy uh ainda." }
        )
        capture.onOpenScratch = { _, _ in true }
        capture.setDictationDelivery(.insertAtCursor)
        capture.setDictationAlsoCopiesToClipboard(true)
        capture.setStandaloneKeepsHistory(false)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")

        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .idle }
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
    }

    @Test func micBufferEnforcesItsCapAndPicksActiveUsbChannel() throws {
        let buffer = MicBuffer(rate: 100)
        #expect(buffer.maxDurationSeconds == 1_800)
        #expect(buffer.status().remainingSeconds == 1_800)
        let overCap = Array(repeating: Float(0.2), count: 180_150)
        overCap.withUnsafeBufferPointer { buffer.append($0) }
        #expect(buffer.status().full)
        #expect(buffer.status().count == 180_000)

        let limited = MicBuffer(rate: 100, maxDurationSeconds: 1.0)
        let samples = Array(repeating: Float(0.2), count: 150)
        samples.withUnsafeBufferPointer { limited.append($0) }
        let status = limited.status()
        #expect(status.full)
        #expect(status.count == 100)
        #expect(status.remainingSeconds == 0)

        let format = try #require(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 2, interleaved: false)
        )
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64))
        pcm.frameLength = 64
        let ch0 = try #require(pcm.floatChannelData?[0])
        let ch1 = try #require(pcm.floatChannelData?[1])
        for i in 0..<64 {
            ch0[i] = 0
            ch1[i] = 0.25
        }
        let multiBuffer = MicBuffer(rate: 16_000)
        multiBuffer.append(pcm)
        let recorded = multiBuffer.audio()
        #expect(recorded.samples == Array(repeating: Float(0.25), count: 64))
        #expect(recorded.peak == 0.25)
    }

    /// A slow Mac takes as long as it needs: only a model that stops reading is given up on.
    @Test func aSlowTranscriptionGoesOnWhileItMakesProgress() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: {},
            transcribe: { _, sign in
                for _ in 0..<10 { await sign(); try await Task.sleep(for: .milliseconds(100)) }
                return "Slow but whole."
            }, release: {}
        ), readingTimeout: .milliseconds(600))
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .idle }
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["Slow but whole."])
    }

    @Test func aModelThatStopsReadingKeepsTheRecording() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: {},
            transcribe: { _, sign in await sign(); try await Task.sleep(for: .seconds(60)); return "" }, release: {}
        ), readingTimeout: .milliseconds(200))
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .issue(.transcription) }
        #expect(capture.canRetryAudio)
        #expect(VoiceHUDPresentation.closeTitle(issue: .transcription, canRetryAudio: true) == "Discard recording")
    }

    @Test func theShortcutPressedWhileTheLastDictationIsReadSaysSo() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let gate = DecodeGate()
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { true }, prepare: {},
            transcribe: { _, ready in await ready(); return VoiceReading(await gate.wait()) }, release: {}
        ))
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        await gate.waitUntilEntered()
        try await wait { capture.phase == .transcribing }
        #expect(!capture.isStillReading)
        try await Task.sleep(for: .milliseconds(250)) // shortcut debounce
        capture.shortcutPressed(intent: .dictate)
        #expect(capture.isStillReading)
        #expect(capture.phase == .transcribing)
        #expect(await fixture.input.starts == 1)
        await gate.release()
        try await wait { capture.phase != .transcribing }
        #expect(!capture.isStillReading)
    }

    /// Long enough to have been talk, a hold in which nothing was heard is not dropped in silence.
    @Test func aLongHoldInWhichNothingWasHeardSaysSo() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(input: Self.microphone(holding: 12), decode: { _ in "" })
        capture.setOutput(.clipboard)
        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        try await wait { capture.phase == .listening }
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(900)))
        try await wait { capture.phase == .issue(.noSpeech) }
    }

    @Test func stopSaysWhenTheMicrophoneHadStoppedSendingSound() {
        let stop = ContinuousClock.now
        func reason(_ heard: Duration?, switching: Bool = false, full: Bool = false) -> VoiceCaptureInterruptionReason {
            VoiceCapture.interruption(in: .init(
                count: 1, rms: 0, first: nil, last: nil, heardUntil: heard.map { stop.advanced(by: $0) }, full: full,
                elapsedSeconds: 1, remainingSeconds: 1, deadSeconds: 0, isSwitching: switching
            ), stoppedAt: stop)
        }
        #expect(reason(.milliseconds(120)) == .none)
        #expect(reason(.milliseconds(-300)) == .none)
        #expect(reason(.seconds(-2)) == .inputSilence)
        #expect(reason(.seconds(-2), full: true) == .none)
        #expect(reason(.milliseconds(0), switching: true) == .hardwareInterrupted)
        #expect(reason(nil) == .none)
    }

    @Test func softSoundAfterThePauseDecodeIsNotSkipped() {
        let soft = [Float](repeating: 0.004, count: 3 * 16_000)
        #expect(VoicePauseReuse.leavesSoundUnread(soft[...]))
        #expect(!VoicePauseReuse.leavesSoundUnread(soft[..<16_000]))
        #expect(!VoicePauseReuse.leavesSoundUnread([Float](repeating: 0.0001, count: 5 * 16_000)[...]))
    }

    @Test func levelQuietBlocksBoostsUltraSoftSpeechUnderHighGainContrast() {
        let rate = 16_000
        let phaseStep = 2.0 * Double.pi * 220.0 / Double(rate)
        let softAmp = 0.00052 * sqrt(2.0)
        var loud: [Float] = []
        var ultraSoft: [Float] = []
        loud.reserveCapacity(rate)
        ultraSoft.reserveCapacity(rate)
        for i in 0..<rate {
            let s = sin(phaseStep * Double(i))
            loud.append(Float(0.12 * s))
            ultraSoft.append(Float(softAmp * s))
        }
        let combined = loud + ultraSoft
        let (leveled, didLevel) = VoiceRecordingTranscription.levelQuietBlocks(combined[...])
        #expect(didLevel)
        let boostedTail = leveled[rate...].map(abs).max() ?? 0
        #expect(boostedTail > 0.01)

        let (uniformOut, uniformDidLevel) = VoiceRecordingTranscription.levelQuietBlocks(loud[...])
        #expect(!uniformDidLevel)
        #expect(uniformOut == loud)
    }

    @Test func frontmostRascWithoutFocusedEditorFallsBackToClipboardWithoutLeakingToBackgroundApp() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let capture = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { id, route in await fixture.input.start(id, audible: true, route: route) },
                stop: { id in await fixture.input.stop(id) }
            ),
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return "Stay inside Rasc"
                },
                release: {}
            ),
            accessibilityTrusted: { true },
            pasteboard: pasteboard,
            insertText: { _, _, _ in
                Issue.record("Background target app must not receive dictation when Rasc is frontmost")
                return .inserted
            },
            insertInCurrentApp: { _, _, _ in false },
            isCurrentAppFrontmost: { true }
        )
        capture.setEnabled(true)
        capture.connect(repository: fixture.repository)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .copiedFallback }

        #expect(capture.lastFallbackReason == .noFocusedTextField)
        #expect(pasteboard.string(forType: .string) == "Stay inside Rasc")
        #expect(capture.isEscapeCancelArmed)
        capture.requestCancel(fromEscape: true)
        try await wait { capture.phase == .idle }
    }

    @Test func issueFeedbackCapsuleArmsEscapeAndReturnConfirmsLongDiscard() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }

        // 1. Microphone error capsule arms Esc and dismisses cleanly.
        let failingDefaults = fixture.defaults
        failingDefaults.set(true, forKey: VoiceCapture.preferenceKey)
        let failingCapture = VoiceCapture(
            preferences: failingDefaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { _, _ in throw VoiceAudioIssue.noInput },
                stop: { _ in }
            ),
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                hasInstalledAssets: { true },
                download: { _ in },
                prepare: {},
                transcribe: { _, _ in "" },
                release: {}
            ),
            accessibilityTrusted: { true },
            isCurrentAppFrontmost: { false }
        )
        failingCapture.connect(repository: fixture.repository)
        failingCapture.activate(intent: .dictate)
        try await wait { failingCapture.phase == .issue(.microphone) }
        #expect(failingCapture.isEscapeCancelArmed)
        #expect(!failingCapture.handleReturnKey())
        failingCapture.requestCancel(fromEscape: true)
        try await wait { failingCapture.phase == .idle }

        // 2. Long recording confirmation accepts Return/Enter to confirm discard.
        let confirmCapture = fixture.capture(
            presentWindows: false,
            cancelConfirmationThreshold: .milliseconds(50),
            escapeConfirmGuard: .milliseconds(400)
        )
        confirmCapture.activate(intent: .scratchpad)
        try await wait { confirmCapture.phase == .listening }
        try await Task.sleep(for: .milliseconds(90))
        confirmCapture.requestCancel(fromEscape: true)
        #expect(confirmCapture.isConfirmingCancel)
        #expect(confirmCapture.handleReturnKey())
        try await wait { confirmCapture.phase == .idle }
    }

    /// Nothing is inserted, copied or saved, but what was said waits for an explicit Copy.
    @Test func secureInputHoldsTheTextWithoutInsertingCopyingOrSavingIt() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let directResult = VoiceTextInsertion.insert(
            "s3cr3t",
            target: nil,
            pasteboard: pasteboard,
            isTrusted: { true },
            isSecureInputEnabled: { true }
        )
        #expect(directResult == .blockedBySecureInput)
        #expect(pasteboard.string(forType: .string) == nil)

        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            presentWindows: false,
            pasteboard: pasteboard,
            insertResult: .blockedBySecureInput,
            isCurrentAppFrontmost: false
        )
        capture.setStandaloneKeepsHistory(true)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .copiedFallback }

        #expect(capture.fallbackNeedsCopy)
        #expect(capture.lastFallbackReason == .secureInput)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)

        // Neither Escape, the next shortcut nor turning Voice off drops the only copy.
        #expect(!capture.isEscapeCancelArmed)
        #expect(!capture.canChangeEnabled)
        capture.requestCancel(fromEscape: true)
        capture.activate(intent: .dictate)
        #expect(capture.phase == .copiedFallback)
        #expect(pasteboard.string(forType: .string) == nil)

        capture.copyPendingClipboardTranscript()
        #expect(capture.phase == .copied)
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func aLockedScreenFinishesTheRecordingAndHoldsItsText() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        nonisolated(unsafe) var deliveries = 0
        let capture = fixture.capture(pasteboard: pasteboard, deliverExternalText: { _, _, _, _, _ in
            deliveries += 1
            return .inserted
        })
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.handleSessionLocked()
        try await wait { capture.phase == .copiedFallback }
        #expect(await fixture.input.active == nil)
        #expect(capture.fallbackNeedsCopy)
        #expect(deliveries == 0)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
        capture.copyPendingClipboardTranscript()
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")

        // The next dictation is delivered as usual.
        capture.cancel()
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .inserted }
        #expect(deliveries == 1)
    }

    @Test func aLockedScreenWithNothingSaidLeavesNothingBehind() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(audible: false)
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.handleSessionLocked()
        try await wait { capture.phase == .idle }
        #expect(await fixture.input.active == nil)
    }

    @Test func fallbackCapsuleOnlyOffersAccessibilityWhenPermissionIsMissing() {
        #expect(VoiceFallbackPresentation.showsAccessibilityAction(
            reason: .noAccessibilityPermission,
            hasAccessibilityAccess: false
        ))
        #expect(!VoiceFallbackPresentation.showsAccessibilityAction(
            reason: .noAccessibilityPermission,
            hasAccessibilityAccess: true
        ))
        #expect(!VoiceFallbackPresentation.showsAccessibilityAction(
            reason: .insertionFailed,
            hasAccessibilityAccess: false
        ))
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: .noAccessibilityPermission,
            hasAccessibilityAccess: false,
            reachedLimit: false
        ) == "Accessibility needed — copied")
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: .noFocusedTextField,
            hasAccessibilityAccess: true,
            reachedLimit: false
        ) == "No field focused — copied")
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: .insertionFailed,
            hasAccessibilityAccess: true,
            reachedLimit: false
        ) == "Can't insert here — copied")
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: .noTargetApplication,
            hasAccessibilityAccess: true,
            reachedLimit: false
        ) == "No target app — copied")
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: nil,
            hasAccessibilityAccess: true,
            reachedLimit: true
        ) == "30 min limit — ⌘V to paste")
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: nil,
            hasAccessibilityAccess: true,
            reachedLimit: false
        ) == "Copied — press ⌘V")
        #expect(VoiceFallbackPresentation.fallbackTitle(
            reason: .noAccessibilityPermission,
            hasAccessibilityAccess: false,
            reachedLimit: false,
            needsManualGrant: true
        ) == "Enable Rasc in Accessibility")
    }

    @Test func accessibilityRequestPromptsFirstAndOpensSettingsOnTheSecondClick() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let flow = AccessibilityFlowBox()

        let capture = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { id, route in await fixture.input.start(id, audible: true, route: route) },
                stop: { id in await fixture.input.stop(id) }
            ),
            accessibilityTrusted: { false },
            accessibilityPrompt: { flow.prompts += 1 },
            accessibilitySettingsOpener: { flow.settingsOpens += 1 }
        )

        capture.requestAccessibilityForInsertion()
        #expect(capture.accessibilitySetupGuidance)
        #expect(flow.prompts == 1)
        #expect(flow.settingsOpens == 0)
        capture.requestAccessibilityForInsertion()
        #expect(flow.prompts == 1)
        #expect(flow.settingsOpens == 1)
        #expect(capture.accessibilitySetupInstructions.contains("Accessibility"))
    }

    @Test func trustRefreshClearsAccessibilityGuidance() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let flow = AccessibilityFlowBox()

        let capture = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { id, route in await fixture.input.start(id, audible: true, route: route) },
                stop: { id in await fixture.input.stop(id) }
            ),
            accessibilityTrusted: { flow.trusted },
            accessibilityPrompt: { flow.prompts += 1 },
            accessibilitySettingsOpener: { flow.settingsOpens += 1 }
        )

        capture.requestAccessibilityForInsertion()
        capture.openAccessibilitySettings()
        #expect(capture.accessibilitySetupGuidance)
        #expect(flow.settingsOpens == 1)

        flow.trusted = true
        capture.refreshAccessibilityStatus()
        #expect(capture.hasAccessibilityAccess)
        #expect(capture.modifierShortcutHasAccess)
        #expect(!capture.accessibilitySetupGuidance)
    }

    @Test func micPermissionRefreshDismissesIssueAndDictateOverridesReadyPhase() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let micBox = AccessibilityFlowBox()

        let capture = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { micBox.trusted ? .authorized : .denied },
                requestAccess: { micBox.trusted },
                start: { id, route in await fixture.input.start(id, audible: true, route: route) },
                stop: { id in await fixture.input.stop(id) }
            ),
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                hasInstalledAssets: { true },
                download: { _ in },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return "Ready test"
                },
                release: {}
            ),
            accessibilityTrusted: { true },
            isCurrentAppFrontmost: { false }
        )
        capture.setEnabled(true)
        capture.connect(repository: fixture.repository)

        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .issue(.permission) }

        micBox.trusted = true
        capture.refreshMicrophonePermissionStatusIfNeeded()
        try await wait { capture.phase == .idle }

        // When `.ready` is open for Scratchpad, invoking Dictate starts Dictation instead of opening Scratchpad.
        capture.onOpenScratch = { _, _ in false }
        capture.activate(intent: .scratchpad)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .ready }

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening && capture.activeIntent == .dictate }
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func dictateDeliversToCurrentActiveExternalTargetEvenAfterFocusSwitch() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let initialApp = NSWorkspace.shared.runningApplications.first { $0 != .current } ?? NSRunningApplication.current
        let switchedApp = NSWorkspace.shared.runningApplications.last { $0 != .current && $0 != initialApp } ?? initialApp
        final class TargetHolder: @unchecked Sendable {
            var active: NSRunningApplication?
            var delivered: NSRunningApplication?
            init(active: NSRunningApplication?) { self.active = active }
        }
        let holder = TargetHolder(active: initialApp)

        let capture = fixture.capture(
            presentWindows: false,
            accessibilityTrusted: true,
            pasteboard: pasteboard,
            deliverExternalText: { text, target, pb, alsoCopy, _ in
                holder.delivered = target
                if alsoCopy {
                    VoiceTextInsertion.copy(text, to: pb)
                    return .insertedAndCopied
                }
                return .inserted
            },
            isCurrentAppFrontmost: false,
            frontmostApplicationProvider: { holder.active }
        )

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening && capture.activeIntent == .dictate }
        holder.active = switchedApp
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(holder.delivered == switchedApp)
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
    }

    @Test func atomicPastePreservesNonStringClipboardAndHandlesMultilineText() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let customType = NSPasteboard.PasteboardType("com.rafaeltorres.rasc.test-rich")
        let originalItem = NSPasteboardItem()
        originalItem.setString("clipboard anterior", forType: .string)
        originalItem.setData(Data([0x01, 0x02, 0x03]), forType: customType)
        pasteboard.clearContents()
        pasteboard.writeObjects([originalItem])
        let initialChangeCount = pasteboard.changeCount

        nonisolated(unsafe) var sawTransientMarker = false
        nonisolated(unsafe) var sawAutoGeneratedMarker = false
        nonisolated(unsafe) var pastedPayload: String?

        let target = NSRunningApplication.current
        let result = await VoiceTextInsertion.atomicPaste(
            cleanText: "Linha 1\nLinha 2",
            preparedText: " Linha 1\nLinha 2",
            app: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: false,
            initialChangeCount: initialChangeCount,
            isSecureInputEnabled: { false },
            frontmostApplication: { target },
            modifierFlagsProvider: { [] },
            postCommandV: { _ in
                pastedPayload = pasteboard.string(forType: .string)
                let item = pasteboard.pasteboardItems?.first
                sawTransientMarker = item?.types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) == true
                sawAutoGeneratedMarker = item?.types.contains(NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")) == true
                return true
            },
            pasteSettleDelay: .milliseconds(5),
            modifierPollDelay: .milliseconds(1)
        )

        await VoiceTextInsertion.clipboardRestored()
        #expect(result == .inserted)
        #expect(pastedPayload == " Linha 1\nLinha 2")
        #expect(sawTransientMarker)
        #expect(sawAutoGeneratedMarker)
        #expect(pasteboard.string(forType: .string) == "clipboard anterior")
        #expect(pasteboard.data(forType: customType) == Data([0x01, 0x02, 0x03]))
    }

    @Test func atomicPasteNeverEmptiesAClipboardItMayNotRead() async throws {
        // Lists a type and hands over no data, as a denied read does.
        final class Withheld: NSObject, NSPasteboardItemDataProvider {
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
        }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let provider = Withheld()
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])

        let target = NSRunningApplication.current
        let result = await VoiceTextInsertion.atomicPaste(
            cleanText: "ditado",
            preparedText: " ditado",
            app: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: false,
            initialChangeCount: pasteboard.changeCount,
            isSecureInputEnabled: { false },
            frontmostApplication: { target },
            modifierFlagsProvider: { [] },
            postCommandV: { _ in pasteboard.string(forType: .string) == " ditado" },
            pasteSettleDelay: .milliseconds(5),
            modifierPollDelay: .milliseconds(1)
        )
        await VoiceTextInsertion.clipboardRestored()

        // The person is told a copy stayed, and it is what they said, without the space that fitted the field.
        #expect(result == .insertedAndCopied)
        #expect(pasteboard.string(forType: .string) == "ditado")
        withExtendedLifetime(provider) {}
    }

    @Test func atomicPasteWithKeepCopyWritesCleanTextAndPreservesUserChanges() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let cleanCount = pasteboard.changeCount
        let target = NSRunningApplication.current
        let keepCopyResult = await VoiceTextInsertion.atomicPaste(
            cleanText: "mundo",
            preparedText: " mundo",
            app: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: true,
            initialChangeCount: cleanCount,
            isSecureInputEnabled: { false },
            frontmostApplication: { target },
            modifierFlagsProvider: { [] },
            postCommandV: { _ in pasteboard.string(forType: .string) == " mundo" },
            pasteSettleDelay: .milliseconds(5),
            modifierPollDelay: .milliseconds(1)
        )
        await VoiceTextInsertion.clipboardRestored()
        #expect(keepCopyResult == .insertedAndCopied)
        #expect(pasteboard.string(forType: .string) == "mundo")

        // User modified clipboard mid-recording: atomicPaste keeps the user's new clipboard item intact.
        VoiceTextInsertion.copy("copiado pelo usuário", to: pasteboard)
        let modifiedResult = await VoiceTextInsertion.atomicPaste(
            cleanText: "ditado",
            preparedText: "ditado",
            app: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: true,
            initialChangeCount: cleanCount,
            isSecureInputEnabled: { false },
            frontmostApplication: { target },
            modifierFlagsProvider: { [] },
            postCommandV: { _ in pasteboard.string(forType: .string) == "ditado" },
            pasteSettleDelay: .milliseconds(5),
            modifierPollDelay: .milliseconds(1)
        )
        await VoiceTextInsertion.clipboardRestored()
        #expect(modifiedResult == .inserted)
        #expect(pasteboard.string(forType: .string) == "copiado pelo usuário")
    }

    @Test func atomicPasteFailureFallbackAndDeliverSecurityBoundaries() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let target = NSRunningApplication.current

        // Failing Command-V restores fallback text cleanly when user didn't touch clipboard.
        VoiceTextInsertion.copy("antigo", to: pasteboard)
        let unchangedCount = pasteboard.changeCount
        let failResult = await VoiceTextInsertion.atomicPaste(
            cleanText: "texto recuperado",
            preparedText: "texto recuperado",
            app: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: false,
            initialChangeCount: unchangedCount,
            isSecureInputEnabled: { false },
            frontmostApplication: { target },
            modifierFlagsProvider: { [] },
            postCommandV: { _ in false },
            pasteSettleDelay: .milliseconds(5),
            modifierPollDelay: .milliseconds(1)
        )
        #expect(failResult == .copiedToClipboard(.insertionFailed))
        #expect(pasteboard.string(forType: .string) == "texto recuperado")

        // Secure Input blocks delivery without touching clipboard.
        let secureCount = pasteboard.changeCount
        let secureResult = await VoiceTextInsertion.deliver(
            "segredo",
            target: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: true,
            initialPasteboardChangeCount: secureCount,
            isTrusted: { true },
            isSecureInputEnabled: { true }
        )
        #expect(secureResult == .blockedBySecureInput)
        #expect(pasteboard.string(forType: .string) == "texto recuperado")

        // Untrusted Accessibility falls back cleanly to clipboard.
        let untrustedResult = await VoiceTextInsertion.deliver(
            "sem permissão",
            target: target,
            pasteboard: pasteboard,
            alsoCopyToClipboard: true,
            initialPasteboardChangeCount: secureCount,
            isTrusted: { false },
            isSecureInputEnabled: { false }
        )
        #expect(untrustedResult == .copiedToClipboard(.noAccessibilityPermission))
        #expect(pasteboard.string(forType: .string) == "sem permissão")

        // Missing external target falls back to clipboard with noTargetApplication reason.
        let missingTargetCount = pasteboard.changeCount
        let missingTargetResult = await VoiceTextInsertion.deliver(
            "sem alvo",
            target: nil,
            pasteboard: pasteboard,
            alsoCopyToClipboard: true,
            initialPasteboardChangeCount: missingTargetCount,
            isTrusted: { true },
            isSecureInputEnabled: { false }
        )
        #expect(missingTargetResult == .copiedToClipboard(.noTargetApplication))
        #expect(pasteboard.string(forType: .string) == "sem alvo")
    }

    @Test func dictateSwitchingIntoFocusedInAppEditorInsertsLocallyWithoutExternalPaste() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        final class FocusState: @unchecked Sendable {
            var isRascFrontmost = false
            var canInsertInRasc = false
            var insertedInRasc: String?
            var externalCalls = 0
        }
        let state = FocusState()

        let capture = VoiceCapture(
            preferences: fixture.defaults,
            supported: true,
            input: .init(
                authorization: { .authorized },
                requestAccess: { true },
                start: { id, route in await fixture.input.start(id, audible: true, route: route) },
                stop: { id in await fixture.input.stop(id) }
            ),
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return "Notas internas"
                },
                release: {}
            ),
            accessibilityTrusted: { true },
            pasteboard: pasteboard,
            deliverExternalText: { _, _, _, _, _ in
                state.externalCalls += 1
                return .inserted
            },
            insertInCurrentApp: { text, _, _ in
                guard state.canInsertInRasc else { return false }
                state.insertedInRasc = text
                return true
            },
            isCurrentAppFrontmost: { state.isRascFrontmost }
        )
        capture.setEnabled(true)
        capture.connect(repository: fixture.repository)

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening && capture.activeIntent == .dictate }
        state.isRascFrontmost = true
        state.canInsertInRasc = true
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(state.insertedInRasc == "Notas internas")
        #expect(state.externalCalls == 0)
        #expect(pasteboard.string(forType: .string) == "Notas internas")
    }

    @Test func atomicPasteEligibilityCoversZenGeckoOverlaysWebAppsAndHelperSubprocesses() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("RascBundleCheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let zenBundle = tempRoot.appendingPathComponent("Zen.app", isDirectory: true)
        let zenBinary = zenBundle.appendingPathComponent("Contents/MacOS/XUL")
        try FileManager.default.createDirectory(at: zenBinary.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: zenBinary.path, contents: Data())
        let zenHelper = zenBundle.appendingPathComponent("Contents/MacOS/plugin-container.app", isDirectory: true)

        #expect(VoiceTextInsertion.prefersAtomicPasteOnly(bundleIdentifier: "app.zen-browser.zen", bundleURL: zenBundle))
        #expect(VoiceTextInsertion.prefersAtomicPasteOnly(bundleIdentifier: "com.apple.Spotlight", bundleURL: nil))
        #expect(VoiceTextInsertion.prefersAtomicPasteOnly(bundleIdentifier: "com.apple.apps.launcher", bundleURL: nil))
        #expect(VoiceTextInsertion.prefersAtomicPasteOnly(bundleIdentifier: "com.google.Chrome.app.whatsapp", bundleURL: nil))
        #expect(VoiceTextInsertion.prefersAtomicPasteOnly(bundleIdentifier: "com.apple.Safari.WebApp.1234", bundleURL: nil))
        #expect(!VoiceTextInsertion.prefersAtomicPasteOnly(bundleIdentifier: "com.apple.finder", bundleURL: nil))

        #expect(VoiceTextInsertion.isHelperSubprocess(candidateURL: zenHelper, parentURL: zenBundle))
        #expect(!VoiceTextInsertion.isHelperSubprocess(
            candidateURL: URL(fileURLWithPath: "/System/Applications/Apps.app"),
            parentURL: zenBundle
        ))
        #expect(!VoiceTextInsertion.isPasteEligibleTarget(element: nil, app: NSRunningApplication.current))
    }

    @Test func smartLeadingSpaceCoversWordBoundariesPunctuationAndInAppEditor() {
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("hello", precedingCharacter: "a") == " hello")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("hello", precedingCharacter: ".") == " hello")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("hello", precedingCharacter: "(") == "hello")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("hello", precedingCharacter: " ") == "hello")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace(", world", precedingCharacter: "o") == ", world")

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        textView.isEditable = true
        textView.string = "Hello"
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        window.contentView = textView
        window.makeFirstResponder(textView)

        let inserted = VoiceTextInsertion.insertIntoWindowEditor("world", window: window)
        #expect(inserted)
        #expect(textView.string == "Hello world")
    }

    @Test func dictationFindsTheFieldEditorOfAnNSTextFieldFirstResponder() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        field.isEditable = true
        field.stringValue = "Hello"
        window.contentView = field
        window.makeFirstResponder(field)

        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.string = "Hello"
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        let inserted = VoiceTextInsertion.insertIntoWindowEditor(
            " world",
            window: window,
            responder: field
        )
        #expect(inserted)
        #expect(editor.string == "Hello world")
    }

    @Test func inAppInsertionRejectsAChangedFirstResponder() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let container = NSView(frame: window.contentRect(forFrameRect: window.frame))
        let original = NSTextView(frame: NSRect(x: 0, y: 0, width: 150, height: 100))
        let other = NSTextView(frame: NSRect(x: 160, y: 0, width: 150, height: 100))
        container.addSubview(original)
        container.addSubview(other)
        window.contentView = container
        window.makeFirstResponder(other)
        #expect(!VoiceTextInsertion.insertIntoWindowEditor("test", window: window, responder: original))
        #expect(original.string.isEmpty)
        #expect(other.string.isEmpty)
    }

    @Test func capturedInAppEditorRejectsChangedTextOrSelection() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = editor
        window.makeFirstResponder(editor)
        editor.string = "alpha beta"
        editor.setSelectedRange(NSRange(location: 6, length: 4))
        let captured = try #require(VoiceTextInsertion.captureInAppEditor(window: window, responder: editor))
        #expect(VoiceTextInsertion.inAppEditorUnchanged(captured, window: window))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(!VoiceTextInsertion.inAppEditorUnchanged(captured, window: window))
        editor.setSelectedRange(NSRange(location: 6, length: 4))
        #expect(!VoiceTextInsertion.inAppEditorUnchanged(captured, window: window))
        editor.string = "alpha zeta"
        #expect(!VoiceTextInsertion.inAppEditorUnchanged(captured, window: window))
    }

    // MARK: push-to-talk

    @Test func shortcutHoldDistinguishesTapsFromHolds() {
        let owner = UUID()
        let start = ContinuousClock.now
        var hold = VoiceShortcutHold()

        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: owner, state: .recording, at: start.advanced(by: .milliseconds(120))) == .none)
        #expect(!hold.isPressed)

        // A slow tap (350 ms) is still a tap.
        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: owner, state: .recording, at: start.advanced(by: .milliseconds(350))) == .none)

        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: owner, state: .recording, at: start.advanced(by: .milliseconds(400))) == .finish)

        // Released before the microphone opened: a tap, never a cancel.
        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: owner, state: .preparing, at: start.advanced(by: .milliseconds(320))) == .none)
        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: owner, state: .preparing, at: start.advanced(by: .seconds(2))) == .none)

        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: owner, state: .other, at: start.advanced(by: .seconds(3))) == .none)

        // A release for a capture that is no longer current does nothing.
        hold.pressed(owner: owner, at: start)
        #expect(hold.released(owner: UUID(), state: .recording, at: start.advanced(by: .seconds(1))) == .none)
        #expect(hold.released(owner: owner, state: .recording, at: start.advanced(by: .seconds(1))) == .none)
    }

    @Test func interruptedShortcutHoldDiscardsOnlyAccidentalCaptures() {
        let owner = UUID()
        let start = ContinuousClock.now
        var hold = VoiceShortcutHold()

        hold.pressed(owner: owner, at: start)
        #expect(hold.interrupted(owner: owner, state: .preparing, at: start.advanced(by: .milliseconds(350))) == .discard)

        hold.pressed(owner: owner, at: start)
        #expect(hold.interrupted(owner: owner, state: .recording, at: start.advanced(by: .milliseconds(900))) == .discard)

        // Past the accidental window the recording finishes; it never turns
        // into an open-ended toggle recording.
        hold.pressed(owner: owner, at: start)
        #expect(hold.interrupted(owner: owner, state: .recording, at: start.advanced(by: .seconds(4))) == .finish)
        #expect(!hold.isPressed)
    }

    @Test func tappedShortcutKeepsRecordingUntilNextPress() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        try await wait { capture.phase == .listening }
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(120)))
        try await Task.sleep(for: .milliseconds(250))
        #expect(capture.phase == .listening)

        capture.shortcutPressed(intent: .dictate)
        capture.shortcutReleased()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
    }

    /// A headset can fall silent for a moment before macOS says that it changed.
    @Test func aMicrophoneThatPausesForAMomentDoesNotEndTheRecording() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let microphone = SpeakingMicrophone([(-20, 500), (-20, nil)], gapAfterFirst: .milliseconds(2_500), saysItChanged: false)
        let capture = fixture.capture(presentWindows: false, input: microphone.input(named: "Headset"))
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { capture.microphoneNotice == .noSound(microphone: "Headset") }
        try await wait { capture.microphoneNotice == nil }
        #expect(capture.phase == .listening)
        #expect(microphone.fedMilliseconds >= 500)
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func aSlowTapThatBeganAsAHoldKeepsRecording() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(presentWindows: false)
        // The hold began at 250 ms and Option came up before the 400 ms tap limit.
        capture.handleModifierHold(
            .began(pressedAt: .now.advanced(by: .zero - ModifierTapRecognizer.quietHoldThreshold)),
            intent: .dictate
        )
        capture.handleModifierHold(.ended, intent: .dictate)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(100))
        #expect(capture.phase == .listening)
        capture.cancel()
    }

    @Test func heldShortcutFinishesOnRelease() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        try await wait { capture.phase == .listening }
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(800)))
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(await fixture.input.active == nil)
    }

    @Test func slowKeypressBeforeMicrophoneOpensKeepsRecordingAsToggle() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        // A cold start: the key comes up after the threshold but while the
        // capture is still preparing. It must not cancel.
        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        #expect(capture.phase == .checking)
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(450)))
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(250))
        #expect(capture.phase == .listening)

        try await Task.sleep(for: .milliseconds(200)) // shortcut debounce
        capture.shortcutPressed(intent: .dictate)
        capture.shortcutReleased()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
    }

    @Test func slowTapWhileListeningKeepsRecording() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(presentWindows: false)
        capture.setOutput(.clipboard)

        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        try await wait { capture.phase == .listening }
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(350)))
        try await Task.sleep(for: .milliseconds(250))
        #expect(capture.phase == .listening)
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    @Test func modifierHoldInterruptedLateFinishesInsteadOfToggling() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        // Held for longer than the accidental window, then e.g. a Command-click.
        capture.handleModifierHold(.began(pressedAt: .now.advanced(by: .seconds(-2))), intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.handleModifierHold(.interrupted, intent: .dictate)
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(await fixture.input.active == nil)
    }

    @Test func silentHoldDismissesWithoutNoSpeechIssue() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(audible: false, presentWindows: false)
        capture.setOutput(.clipboard)

        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        try await wait { capture.phase == .listening }
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(600)))
        try await wait { capture.phase == .idle }
        #expect(await fixture.input.active == nil)
    }

    @Test func modifierHoldInterruptedEarlyIsDiscardedAndEscapeCancels() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(presentWindows: false)
        capture.setOutput(.clipboard)

        capture.handleModifierHold(.began(pressedAt: .now), intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.handleModifierHold(.interrupted, intent: .dictate)
        try await wait { capture.phase == .idle }
        // The release that follows an interruption is ignored.
        capture.handleModifierHold(.ended, intent: .dictate)
        #expect(capture.phase == .idle)

        try await Task.sleep(for: .milliseconds(200)) // shortcut debounce
        capture.handleModifierHold(.began(pressedAt: .now), intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.handleModifierHold(.cancelled, intent: .dictate)
        try await wait { capture.phase == .idle }
        #expect(await fixture.input.active == nil)
    }

    @Test func modifierHoldDuringRecordingFinishesLikeATap() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(presentWindows: false, pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        capture.activate(intent: .dictate, fromShortcut: true)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(200)) // shortcut debounce
        capture.handleModifierHold(.began(pressedAt: .now), intent: .dictate)
        try await wait { capture.phase == .copied }
        capture.handleModifierHold(.ended, intent: .dictate)
        #expect(capture.phase == .copied)
    }

    @Test func inputDeviceChoicePersistsByUID() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(enabled: false)
        #expect(capture.inputDeviceUID == nil)

        capture.setInputDevice(VoiceInputDevice(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone", deviceID: 42))
        #expect(fixture.defaults.string(forKey: VoiceInputDevices.uidPreferenceKey) == "BuiltInMicrophoneDevice")
        let reloaded = fixture.capture(enabled: false)
        #expect(reloaded.inputDeviceUID == "BuiltInMicrophoneDevice")
        #expect(reloaded.inputDeviceName == "MacBook Pro Microphone")

        capture.setInputDevice(nil)
        #expect(capture.inputDeviceUID == nil)
        #expect(fixture.defaults.string(forKey: VoiceInputDevices.uidPreferenceKey) == nil)
        #expect(fixture.defaults.string(forKey: VoiceInputDevices.namePreferenceKey) == nil)
    }

    @Test func missingInputDeviceResolvesToSystemDefault() {
        #expect(VoiceInputDevices.deviceID(forUID: nil) == nil)
        #expect(VoiceInputDevices.deviceID(forUID: "") == nil)
        #expect(VoiceInputDevices.deviceID(forUID: "rasc-test-missing-\(UUID().uuidString)") == nil)
        // Every listed device can record and has a stable UID.
        for device in VoiceInputDevices.available() {
            #expect(!device.uid.isEmpty)
            #expect(VoiceInputDevices.deviceID(forUID: device.uid) == device.deviceID)
        }
    }

    @Test func livePartialIsDisplayOnlyAndStopCommitsTheBatchText() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let probe = LivePreviewProbe()
        let capture = fixture.capture(
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true }, prepare: {},
                transcribe: { _, ready in await ready(); return "The committed batch text." },
                release: {},
                startLive: { probe.start($0) },
                previewLive: { _, _ in probe.preview() },
                endLive: { probe.end($0) }
            ),
            pasteboard: pasteboard
        )
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { capture.livePartial == "A partial guess" }
        #expect(capture.livePartialAccessibilityValue == "A partial guess")
        capture.finish()
        #expect(capture.livePartial.isEmpty)
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "The committed batch text.")
        // Stop keeps the session for the commit; only cancel or reset ends it.
        #expect(probe.ended.isEmpty)

        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { !capture.livePartial.isEmpty }
        let second = try #require(probe.started.last)
        capture.cancel()
        try await wait { capture.phase == .idle }
        #expect(capture.livePartial.isEmpty)
        try await wait { probe.ended.contains(second) }
    }

    @Test func silentFinishAndFinishingCancelEndLiveSession() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let probe = LivePreviewProbe()
        let capture = fixture.capture(
            audible: false,
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true }, prepare: {},
                transcribe: { _, ready in await ready(); return "unexpected" },
                release: {},
                startLive: { probe.start($0) },
                previewLive: { _, _ in probe.preview() },
                endLive: { probe.end($0) }
            )
        )

        // Silent tap finish transitions to .issue(.noSpeech) and ends the live session.
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { !probe.started.isEmpty }
        let first = try #require(probe.started.last)
        capture.finish()
        try await wait { capture.phase == .issue(.noSpeech) }
        try await wait { probe.ended.contains(first) }
        capture.cancel()
        try await wait { capture.phase == .idle }

        // Silent push-to-talk release dismisses quietly and still ends the live session.
        let start = ContinuousClock.now
        capture.shortcutPressed(intent: .scratchpad, at: start)
        try await wait { capture.phase == .listening }
        try await wait { probe.started.count == 2 }
        let second = try #require(probe.started.last)
        capture.shortcutReleased(at: start.advanced(by: .milliseconds(500)))
        try await wait { capture.phase == .idle }
        try await wait { probe.ended.contains(second) }

        // Cancelling during the 120 ms finishing end-buffer ends the live session.
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { probe.started.count == 3 }
        let third = try #require(probe.started.last)
        capture.finish()
        #expect(capture.phase == .finishing)
        capture.cancel()
        try await wait { capture.phase == .idle }
        try await wait { probe.ended.contains(third) }
    }

    /// Cancelled while it waits its turn, a reading never takes the live session over: that session has to
    /// end anyway, or it keeps the speech model loaded.
    @Test func cancellingBeforeTheReadingStartsEndsTheLiveSession() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let probe = LivePreviewProbe()
        let capture = fixture.capture(
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true }, prepare: {},
                transcribe: { _, _ in
                    try await Task.sleep(for: .seconds(60))
                    return "Never."
                },
                release: {},
                startLive: { probe.start($0) },
                endLive: { probe.end($0) }
            )
        )
        capture.activate()
        try await wait { capture.phase == .listening && !probe.started.isEmpty }
        let session = try #require(probe.started.last)
        capture.finish()
        try await wait { capture.phase == .waitingForModel }
        #expect(!probe.ended.contains(session))
        capture.cancel()
        try await wait { probe.ended.contains(session) }
    }

    /// Whether the words come from the pause or from the whole recording.
    @Test(arguments: [true, false]) func anAddedLanguageIsWhatDictateDelivers(fromThePause: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-70, 300), (-20, 600), (-70, nil)])
        let probe = PauseReuseProbe(acceptsCommit: fromThePause)
        var speech = probe.speech()
        speech.inAddedLanguage = { heard, _ in VoiceReading("नमस्ते, " + heard.text) }
        let capture = fixture.capture(presentWindows: false, speech: speech, input: microphone.input(), pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { !probe.decodes.isEmpty }
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == (fromThePause ? "नमस्ते, The kept pause decode." : "नमस्ते, The batch text."))
        #expect(probe.transcribes == (fromThePause ? 0 : 1))
    }

    @Test func stopCommitsThePauseDecodeWhenNothingWasSaidAfterIt() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-70, 300), (-20, 600), (-70, nil)])
        let probe = PauseReuseProbe()
        let capture = fixture.capture(presentWindows: false, speech: probe.speech(), input: microphone.input(), pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { !probe.decodes.isEmpty }
        // While the pause lasts, the kept decode is the preview and no further preview runs.
        try await wait { capture.livePartial == "The kept pause decode." }
        let previews = probe.previews
        try await Task.sleep(for: .milliseconds(700))
        #expect(probe.previews == previews)
        #expect(probe.decodes.count == 1)
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "The kept pause decode.")
        #expect(probe.transcribes == 0)
        // Committed only with 410 ms of silence after the last speech, at 0.9 s.
        let required = try #require(probe.commits.first)
        #expect(abs(required - (14_400 + 6_560)) <= 160)
        #expect(try #require(probe.decodes.first) >= required)
    }

    /// Sound reaches Rasc a block at a time and late, more so from a headset or on a busy Mac. Stop must
    /// keep what was said before it, and let a word still being said finish.
    @Test(arguments: [
        // Stop right as the last word ends, and in the middle of it.
        ([(-70, 300), (-20, 900), (-70, nil)], 1_200, 900),
        ([(-70, 300), (-20, 900), (-70, nil)], 950, 900),
        // A last word said after a long pause, not yet received at Stop: the pause decode lacks it.
        ([(-70, 300), (-20, 600), (-70, 900), (-20, 300), (-70, nil)], 1_950, 900),
    ] as [([(Double, Int?)], Int, Int)])
    func stopKeepsTheLastWordOfAMicrophoneThatIsLate(script: [(Double, Int?)], stopAt: Int, speech: Int) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone(script.map { (dB: $0.0, ms: $0.1) }, block: 100, late: .milliseconds(250))
        let probe = PauseReuseProbe()
        nonisolated(unsafe) var heard: VoiceAudio?
        var model = probe.speech()
        model.transcribe = { audio, ready in
            await ready()
            heard = audio
            return "The batch text."
        }
        let capture = fixture.capture(
            presentWindows: false, speech: model, input: microphone.input(),
            stopTail: VoiceStopTail(limit: .seconds(30)), pasteboard: pasteboard
        )
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { microphone.spokenMilliseconds >= stopAt }
        capture.finish()
        try await wait { capture.phase == .copied }
        let samples = try #require(heard).mono16k()
        let loud = stride(from: 0, to: samples.count - 160, by: 160).count { start in
            samples[start..<(start + 160)].contains { abs($0) > 0.05 }
        }
        #expect(loud * 10 >= speech - 20, "\(loud * 10) of \(speech) ms of speech")
    }

    @Test func speechAfterThePauseDecodeIsDecodedAsUsual() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-70, 300), (-20, 600), (-70, 800), (-20, nil)])
        let probe = PauseReuseProbe()
        let capture = fixture.capture(presentWindows: false, speech: probe.speech(), input: microphone.input(), pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { !probe.decodes.isEmpty }
        try await wait { microphone.fedMilliseconds >= 2_000 }
        // Previews resume with the speech.
        let previews = probe.previews
        try await wait { probe.previews > previews }
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "The batch text.")
        #expect(probe.transcribes == 1)
        #expect(probe.commits.isEmpty)
    }

    @Test func aDeclinedOrInterruptedPauseDecodeFallsBackToTheBatchText() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-70, 300), (-20, 600), (-70, nil)])
        let probe = PauseReuseProbe(acceptsCommit: false)
        let capture = fixture.capture(presentWindows: false, speech: probe.speech(), input: microphone.input(), pasteboard: pasteboard)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)

        // The model no longer holds the decode (released, or the audio differs): decode as usual.
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { !probe.decodes.isEmpty }
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "The batch text.")
        #expect(probe.commits.count == 1)
        #expect(probe.transcribes == 1)
        capture.cancel()
        try await wait { capture.phase == .idle }

        // An interrupted recording never commits the pause decode.
        probe.acceptsCommit = true
        capture.activate()
        try await wait { capture.phase == .listening }
        try await wait { probe.decodes.count >= 2 }
        microphone.interrupt()
        try await wait { probe.transcribes == 2 }
        #expect(probe.commits.count == 1)
    }

    @Test func livePartialTailKeepsTheNewestWordsCleaned() {
        #expect(VoiceCapture.partialTail("uh, hello there") == "hello there")
        let long = (1...40).map { "word\($0)" }.joined(separator: " ")
        let tail = VoiceCapture.partialTail(long)
        #expect(tail.hasPrefix("…word"))
        #expect(tail.hasSuffix("word40"))
        #expect(tail.count <= 91)
    }

    // MARK: Capsules that leave, and text that does not

    @Test func errorWithNothingToRecoverLeavesByItself() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(audible: false, issueDismissDelay: .milliseconds(30))
        capture.activate()
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .idle }
    }

    @Test func errorHoldingTheRecordingStaysAndOnlyReleasesEscape() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            issueDismissDelay: .milliseconds(20), escapeReleaseDelay: .milliseconds(20),
            decode: { _ in throw VoiceModel.PreparationError.unavailable }
        )
        capture.activate()
        try await wait {
            if capture.phase == .listening { capture.finish() }
            return capture.phase == .issue(.modelUnavailable)
        }
        try await wait { !capture.isEscapeCancelArmed }
        #expect(capture.phase == .issue(.modelUnavailable))
        #expect(capture.canRetryAudio)
    }

    @Test func aFewSecondsThatCouldNotBeReadLeaveOnlyWhenDismissed() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            issueDismissDelay: .milliseconds(50),
            decode: { _ in throw VoiceModel.PreparationError.unavailable }
        )
        capture.activate()
        try await wait {
            if capture.phase == .listening { capture.finish() }
            return capture.phase == .issue(.modelUnavailable)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(capture.canRetryAudio)
        capture.requestCancel(fromEscape: true)
        #expect(capture.phase == .idle)
        #expect(!capture.canRetryAudio)
    }

    /// A microphone that already holds this much talk when the recording starts.
    private static func microphone(holding seconds: Int) -> VoiceCapture.Input {
        .init(
            authorization: { .authorized },
            requestAccess: { true },
            start: { _, _ in
                let buffer = MicBuffer(rate: 100)
                let samples = [Float](repeating: 0.05, count: seconds * 100)
                samples.withUnsafeBufferPointer { buffer.append($0) }
                return buffer
            },
            stop: { _ in }
        )
    }

    @Test(arguments: [40, 400])
    func aRecordingThatCouldNotBeReadIsNotDroppedByATimerOrEscape(seconds: Int) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            input: Self.microphone(holding: seconds),
            issueDismissDelay: .milliseconds(100),
            decode: { _ in throw VoiceModel.PreparationError.unavailable }
        )
        capture.activate()
        try await wait {
            if capture.phase == .listening { capture.finish() }
            return capture.phase == .issue(.modelUnavailable)
        }
        try await Task.sleep(for: .milliseconds(400))
        #expect(capture.canRetryAudio)
        #expect(capture.hasUnsavedAudio)
        #expect(!capture.isEscapeCancelArmed)
        capture.requestCancel(fromEscape: true)
        #expect(capture.phase == .issue(.modelUnavailable))
        // The dismiss button still ends it.
        capture.requestCancel()
        #expect(capture.phase == .idle)
        #expect(!capture.hasUnsavedAudio)
    }

    /// Escape is only ignored for the error: while the text is being read it still asks.
    @Test func escapeStillAsksWhileALongRecordingIsRead() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(
            input: Self.microphone(holding: 400),
            decode: { _ in try await Task.sleep(for: .seconds(60)); return "" }
        )
        capture.activate()
        try await wait {
            if capture.phase == .listening { capture.finish() }
            return capture.phase == .transcribing
        }
        // The fake microphone's talk did not take any clock time, so the confirmation goes by its audio.
        capture.requestCancel(fromEscape: true)
        #expect(capture.isConfirmingCancel)
        capture.confirmDiscard()
        try await wait { capture.phase == .idle }
    }

    @Test(arguments: [(60, true), (400, false)])
    func aLongRecordingKeepsWhatWasReadUnderMemoryPressure(seconds: Int, ends: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let probe = LivePreviewProbe()
        let capture = fixture.capture(
            speech: .init(
                assetsAvailable: { true }, prepare: {},
                transcribe: { _, ready in await ready(); return "Kept." }, release: {},
                startLive: { probe.start($0) },
                previewLive: { _, _ in probe.preview() },
                endLive: { probe.end($0) }
            ),
            input: Self.microphone(holding: seconds)
        )
        capture.activate()
        try await wait { capture.phase == .listening && !probe.started.isEmpty }
        capture.handleResourceConstraint()
        try await Task.sleep(for: .milliseconds(100))
        #expect(probe.ended.isEmpty != ends)
        capture.cancel()
        try await wait { capture.phase == .idle && !probe.ended.isEmpty }
    }

    @Test func aWindowOfFastSpeechFitsUnderTheTokenLimit() {
        // The library's 150 cut the end off 15 s of fast speech (170 to 196 tokens, read by `say`).
        #expect(VoiceRecordingTranscription.maximumTokensPerWindow >= 188 * 3)
    }

    @Test func heldTranscriptSurvivesTheNextShortcutAndEscape() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let name = pasteboard.name
        let capture = fixture.capture(pasteboard: pasteboard, decode: { _ in
            // Something else is copied while recording.
            await MainActor.run {
                let board = NSPasteboard(name: name)
                board.clearContents()
                board.setString("mine", forType: .string)
            }
            return "The only copy."
        })
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait {
            if capture.phase == .listening { capture.finish() }
            return capture.phase == .copiedFallback
        }
        #expect(capture.fallbackNeedsCopy)
        #expect(!capture.isEscapeCancelArmed)
        capture.activate(intent: .dictate)
        capture.activate(intent: .scratchpad)
        capture.requestCancel(fromEscape: true)
        #expect(capture.phase == .copiedFallback)
        capture.copyPendingClipboardTranscript()
        #expect(pasteboard.string(forType: .string) == "The only copy.")
    }

    @Test func missingModelStaysInTheCapsule() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture(speech: .init(
            assetsAvailable: { false }, prepare: {}, transcribe: { _, _ in "" }, release: {}
        ))
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .issue(.speechModelNeeded) }

        func title(_ percent: Int?) -> String {
            VoiceHUDPresentation.title(
                phase: capture.phase, intent: .dictate, showsConfirmation: false, confirmCancelDurationSeconds: 0,
                interruptionReason: .none, lastFallbackReason: nil, hasAccessibilityAccess: true,
                fallbackNeedsCopy: false, accessibilitySetupGuidance: false, awaitingMicrophonePermission: false,
                modelDownloadPercent: percent
            )
        }
        func action(downloading: Bool) -> VoiceHUDPresentation.PrimaryAction? {
            VoiceHUDPresentation.primaryAction(
                phase: capture.phase, showsConfirmation: false, lastFallbackReason: nil, hasAccessibilityAccess: true,
                fallbackNeedsCopy: false, accessibilitySetupGuidance: false, canRetryAudio: false,
                isDownloadingModel: downloading
            )
        }
        #expect(title(nil) == "Speech model needed")
        #expect(action(downloading: false)?.kind == .setUpSpeech)
        #expect(title(42) == "Downloading speech model, 42%")
        #expect(action(downloading: true) == nil)
    }

    @Test func settingsPutsAMissingModelFirst() {
        #expect(VoiceCaptureSettings.needsModel(.missing))
        #expect(VoiceCaptureSettings.needsModel(.downloading(downloaded: 1, total: 2)))
        #expect(VoiceCaptureSettings.needsModel(.downloadFailed))
        #expect(!VoiceCaptureSettings.needsModel(.installed))
        #expect(!VoiceCaptureSettings.needsModel(.preparing))
        #expect(!VoiceCaptureSettings.needsModel(.unchecked))
    }

    @Test func menuOffersAccessibilityOnlyForADeadSingleKeyShortcut() {
        func title(enabled: Bool = true, trusted: Bool = false, dictate: ModifierShortcut? = .option) -> String? {
            VoiceCapture.accessibilityMenuTitle(enabled: enabled, trusted: trusted, dictate: dictate, scratchpad: nil)
        }
        #expect(title() == "Allow Accessibility to use ⌥…")
        #expect(title(trusted: true) == nil)
        #expect(title(enabled: false) == nil)
        #expect(title(dictate: nil) == nil)
    }

    @Test func copyLastDictationTakesTheNewestSavedOne() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        _ = try await fixture.repository.createScratch(content: "older dictation", origin: .dictation)
        try await Task.sleep(for: .milliseconds(5))
        _ = try await fixture.repository.createScratch(content: "newest dictation", origin: .dictation)
        _ = try await fixture.repository.createScratch(content: "a typed thought")
        let capture = fixture.capture(pasteboard: pasteboard)
        await capture.copyLastDictation()
        #expect(pasteboard.string(forType: .string) == "newest dictation")
        #expect(capture.phase == .copied)
    }

    // MARK: Custom Words

    @Test func pastedListAddsEveryEntryAndSaysWhatItSkipped() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        try await wait { capture.customWords.isEmpty }
        #expect(await capture.addCustomWord(term: "Kubeflow", alias: "") == nil)
        #expect(await capture.addCustomWord(term: "Zelle", alias: "") == nil)

        let long = String(repeating: "x", count: VoiceCustomWord.maximumLength + 1)
        let result = await capture.addCustomWords("Okafor, kubeflow\nTailwind\r\n,zelle\n\(long)", alias: "")
        #expect(result.added == 2)
        #expect(result.message == [
            String(localized: "Added \(2)."),
            String(localized: "\(2) were already there."),
            String(localized: "\(1) were over \("60") characters.")
        ].joined(separator: " "))
        #expect(VoiceCustomWordsSection.listed(capture.customWords, matching: "").map(\.term)
                == ["Tailwind", "Okafor", "Zelle", "Kubeflow"])
        #expect(VoiceCustomWordsSection.listed(capture.customWords, matching: "kube").map(\.term) == ["Kubeflow"])
    }

    @Test func aPastedExportNeverSavesTheMisspelling() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        let result = await capture.addCustomWords("Whisper Flow,Wispr Flow\nO'Caffer,Okafor", alias: "")
        #expect(result.added == 2)
        #expect(result.message == "Added 2. The first column is how they sound.")
        let stored = try await fixture.repository.voiceCustomWords()
        #expect(stored.map(\.term) == ["Wispr Flow", "Okafor"])
        #expect(stored.map(\.alias) == ["Whisper Flow", "O'Caffer"])
    }

    @Test func aPastedExportSaysWhichWordsWillAlwaysChange() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        let result = await capture.addCustomWords("wrong,right\njewel,Joule\nO'Caffer,Okafor", alias: "")
        #expect(result.message == "Added 2. The first column is how they sound. “jewel” is an everyday word. Every use of it will change.")
        let unclear = await capture.addCustomWords("Whisper Flow, Wispr Flow", alias: "")
        #expect(unclear.added == 1)
        #expect(unclear.message == [
            String(localized: "Added \(1)."),
            String(localized: "\(1) looked like a misspelling of the word beside them and were left out.")
        ].joined(separator: " "))
    }

    @Test func symbolsKeepEntriesApart() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        let result = await capture.addCustomWords("C, C++, C#, c ++", alias: "")
        #expect(result.added == 3)
        #expect(result.message == [
            String(localized: "Added \(3)."),
            String(localized: "\(1) were already there.")
        ].joined(separator: " "))
    }

    @Test func editingInPlaceAndUndoingARemoveKeepTheEntry() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        _ = await capture.addCustomWords("Github, Zelle", alias: "")
        let first = try #require(capture.customWords.first)

        #expect(await capture.updateCustomWord(id: first.id, term: "GitHub", alias: "get hub") == nil)
        #expect(await capture.updateCustomWord(id: first.id, term: "zelle", alias: "") == "“Zelle” is already in your list.")
        var stored = try await fixture.repository.voiceCustomWords()
        #expect(stored.map(\.term) == ["GitHub", "Zelle"])
        #expect(stored.first?.alias == "get hub")

        let removed = try #require(capture.customWords.first)
        #expect(await capture.removeCustomWord(id: removed.id) == nil)
        #expect(await capture.restoreCustomWord(removed) == nil)
        stored = try await fixture.repository.voiceCustomWords()
        #expect(stored.map(\.term) == ["GitHub", "Zelle"])
        #expect(capture.customWords.map(\.term) == ["GitHub", "Zelle"])
        // Undo after the same word was added again leaves one entry.
        #expect(await capture.restoreCustomWord(removed) != nil)
        #expect(capture.customWords.map(\.term) == ["GitHub", "Zelle"])
    }

    @Test func teachingFromANoteSavesTheSoundAndRewritesTheSelectionUndoably() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let capture = fixture.capture()
        let editor = ListTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { window.close() }
        editor.voiceCapture = { capture }
        editor.allowsUndo = true
        editor.string = "ask cloud to review the github pr"

        editor.setSelectedRange((editor.string as NSString).range(of: "cloud "))
        let heard = try #require(editor.customWordSelection)
        #expect(heard.text == "cloud")
        #expect(await editor.teach(heard, spelling: "Claude") == nil)
        #expect(editor.string == "ask Claude to review the github pr")
        #expect(capture.customWords.map(\.term) == ["Claude"])
        #expect(capture.customWords.first?.alias == "cloud")
        editor.undoManager?.undo()
        #expect(editor.string == "ask cloud to review the github pr")

        // Only case differs: no "sounds like" is stored.
        editor.setSelectedRange((editor.string as NSString).range(of: "github"))
        #expect(await editor.teach(try #require(editor.customWordSelection), spelling: "GitHub") == nil)
        #expect(capture.customWords.last?.alias == nil)

        // A spelling already listed learns the new sound instead of being refused.
        #expect(await capture.teachCustomWord(heard: "clod", spelling: "claude") == nil)
        #expect(capture.customWords.map(\.term) == ["claude", "GitHub"])
        #expect(capture.customWords.first?.alias == "clod")
    }

    @Test(arguments: ["", "   ", "two\nlines", "...", String(repeating: "a", count: 61), "\u{FFFC}"])
    func selectionsCustomWordsCannotLearn(_ text: String) {
        #expect(CustomWordSelection(in: text, range: NSRange(location: 0, length: (text as NSString).length)) == nil)
    }

    // MARK: No spoken word is lost

    @Test func quietSpeechReachesTheModel() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-60, nil)])
        let capture = fixture.capture(input: microphone.input(), pasteboard: pasteboard, decode: { _ in "Said under my breath." })
        capture.setOutput(.clipboard)
        capture.activate()
        try await wait { capture.phase == .listening && microphone.fedMilliseconds >= 300 }
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(pasteboard.string(forType: .string) == "Said under my breath.")
    }

    /// A quiet room is not digital silence: the model hears it and finds no words.
    @Test func quietHoldWithoutWordsStillClosesByItself() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let microphone = SpeakingMicrophone([(-66, nil)])
        let capture = fixture.capture(input: microphone.input(), decode: { _ in "" })
        let pressed = ContinuousClock.now
        capture.shortcutPressed(intent: .dictate, at: pressed)
        try await wait { capture.phase == .listening }
        capture.shortcutReleased(at: pressed.advanced(by: .milliseconds(600)))
        try await wait { capture.phase == .idle || capture.phase == .issue(.noSpeech) }
        #expect(capture.phase == .idle)

        // Tapped, the same recording says that nothing was heard.
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .issue(.noSpeech) }
    }

    @Test func digitalSilenceIsNeverDecoded() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        nonisolated(unsafe) var decodes = 0
        let capture = fixture.capture(audible: false, decode: { _ in decodes += 1; return "Invented." })
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .issue(.noSpeech) }
        #expect(decodes == 0)
    }

    @Test func escapeReturnsToTheOtherAppAsSoonAsTheTextIsIn() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(pasteboard: pasteboard, insertResult: .insertedAndCopied)
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        #expect(capture.isEscapeCancelArmed)
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(!capture.isEscapeCancelArmed)
    }

    @Test func aHungAppIsAskedOnlyOnce() {
        var patience = VoiceTextInsertion.AccessibilityPatience()
        // No Accessibility support fails at once, and says nothing about the next question.
        #expect(patience.call { .cannotComplete } == .cannotComplete)
        #expect(patience.call { .success } == .success)
        #expect(!patience.isExhausted)
        #expect(patience.call { usleep(500_000); return .cannotComplete } == .cannotComplete)
        #expect(patience.isExhausted)
        var asked = false
        #expect(patience.call { asked = true; return .success } == .cannotComplete)
        #expect(!asked)
    }

    @Test func aRecordingCutShortByTheMicrophoneSaysSo() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = fixture.capture(pasteboard: pasteboard, insertResult: .inserted)
        capture.setDictationAlsoCopiesToClipboard(false)
        func title() -> String {
            VoiceHUDPresentation.title(
                phase: capture.phase, intent: .dictate, showsConfirmation: false, confirmCancelDurationSeconds: 0,
                interruptionReason: capture.interruptionReason, lastFallbackReason: nil, hasAccessibilityAccess: true,
                fallbackNeedsCopy: false, accessibilitySetupGuidance: false, awaitingMicrophonePermission: false
            )
        }
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        await fixture.input.interrupt()
        try await wait { capture.phase == .inserted }
        #expect(title() == "Inserted — microphone changed")
        capture.cancel()

        // The fake microphone sends one block and then nothing.
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .inserted }
        #expect(title() == "Inserted — microphone stopped")
        capture.cancel()

        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .inserted }
        #expect(title() == "Inserted")
    }

    @Test func aHungMicrophoneStillDeliversWhatWasSaidAndRecordsAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let factory = FakeDevices(hang: [.stop, .stop, nil])
        defer { factory.devices.forEach { $0.letGo() } }
        let host = VoiceMicrophoneHost(startLimit: .seconds(30), stopLimit: .milliseconds(100)) { factory.make() }
        let microphone = VoiceCapture.Input.device(host)
        let capture = fixture.capture(
            input: .init(authorization: { .authorized }, requestAccess: { true }, start: microphone.start, stop: microphone.stop),
            pasteboard: pasteboard, insertResult: .inserted
        )
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")

        // Cancelling on a second hung one gets back to idle too.
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.requestCancel(fromEscape: true)
        try await wait { capture.phase == .idle }
        #expect(factory.devices.count == 3)
    }

    @Test func aDeadMicrophoneIsNamedUntilItsFirstRealSample() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let microphone = SpeakingMicrophone([(-.infinity, 3_000), (-60, 300), (-.infinity, nil)])
        let capture = fixture.capture(input: microphone.input(named: "Studio Mic"))
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        #expect(capture.microphoneNotice == nil)
        try await wait { capture.microphoneNotice != nil }
        #expect(capture.microphoneNotice?.title == "No sound from Studio Mic")
        #expect(microphone.fedMilliseconds >= 2_000)
        #expect(capture.phase == .listening)
        try await wait { capture.microphoneNotice == nil }
        #expect(microphone.fedMilliseconds >= 3_000)
        // It worked once, so silence from it is a pause.
        try await wait { microphone.fedMilliseconds >= 5_800 }
        #expect(capture.microphoneNotice == nil)
        capture.cancel()
    }

    @Test func aQuietRoomIsNotADeadMicrophone() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let microphone = SpeakingMicrophone([(-90, nil)])
        let capture = fixture.capture(input: microphone.input())
        capture.activate(intent: .dictate)
        try await wait { microphone.fedMilliseconds >= 2_600 }
        #expect(capture.phase == .listening)
        #expect(capture.microphoneNotice == nil)
        capture.cancel()
    }

    @Test func aChangedMicrophoneIsShownAndGivenTimeToOpen() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-20, 400), (-20, nil)], gapAfterFirst: .milliseconds(1_600))
        let capture = fixture.capture(input: microphone.input(), pasteboard: pasteboard, insertResult: .inserted)
        capture.activate(intent: .dictate)
        try await wait { capture.microphoneNotice == .switching }
        #expect(capture.phase == .listening)
        try await wait { capture.microphoneNotice == nil && capture.phase == .listening }
        #expect(microphone.fedMilliseconds > 400)
        capture.finish()
        try await wait { capture.phase == .insertedAndCopied }
        #expect(capture.interruptionReason == .none)
    }

    @Test func aMicrophoneThatNeverComesBackEndsTheRecordingHonestly() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let microphone = SpeakingMicrophone([(-20, 400), (-20, nil)], gapAfterFirst: .seconds(600))
        let capture = fixture.capture(input: microphone.input(), pasteboard: pasteboard, insertResult: .inserted)
        capture.activate(intent: .dictate)
        try await wait { capture.microphoneNotice == .switching }
        try await wait { capture.phase == .insertedAndCopied }
        #expect(capture.interruptionReason == .hardwareInterrupted)
    }

    /// Pastes into a target that reads the clipboard `delay` after ⌘V, or never when nil.
    private func paste(
        _ text: String, on pasteboard: NSPasteboard, readAfter delay: Duration?, alsoCopy: Bool = false,
        initialChangeCount: Int? = nil, settle: Duration = .milliseconds(300), readLimit: Duration = .seconds(30)
    ) async -> (result: VoiceTextInsertion.Result?, read: () -> String?) {
        nonisolated(unsafe) var read: String?
        let name = pasteboard.name
        let result = await VoiceTextInsertion.atomicPaste(
            cleanText: text, preparedText: text, app: .current, pasteboard: pasteboard, alsoCopyToClipboard: alsoCopy,
            initialChangeCount: initialChangeCount ?? pasteboard.changeCount, isSecureInputEnabled: { false },
            frontmostApplication: { .current }, modifierFlagsProvider: { [] },
            postCommandV: { _ in
                guard let delay else { return true }
                Task { @MainActor in
                    try? await Task.sleep(for: delay)
                    read = NSPasteboard(name: name).string(forType: .string)
                }
                return true
            },
            pasteSettleDelay: settle,
            pasteReadLimit: readLimit
        )
        return (result, { read })
    }

    @Test(arguments: [0, 250, 350, 600, 2_000], [false, true])
    func aSlowAppAlwaysPastesTheDictationNotTheOldClipboard(milliseconds: Int, alsoCopy: Bool) async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        VoiceTextInsertion.copy("Old clipboard", to: pasteboard)
        let (result, read) = await paste("Dictated.", on: pasteboard, readAfter: .milliseconds(milliseconds), alsoCopy: alsoCopy)
        #expect(result == (alsoCopy ? .insertedAndCopied : .inserted))
        #expect(read() == "Dictated.")
        await VoiceTextInsertion.clipboardRestored()
        #expect(pasteboard.string(forType: .string) == (alsoCopy ? "Dictated." : "Old clipboard"))
    }

    /// The result does not wait for the clipboard to be put back.
    @Test func insertedIsKnownAsSoonAsTheAppReadsTheText() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        VoiceTextInsertion.copy("Old clipboard", to: pasteboard)
        let start = ContinuousClock.now
        let (result, _) = await paste("Dictated.", on: pasteboard, readAfter: .zero, settle: .seconds(3))
        #expect(result == .inserted)
        #expect(start.duration(to: .now) < .seconds(3))
        // Still the dictation: the app may read it again.
        #expect(pasteboard.string(forType: .string) == "Dictated.")
        await VoiceTextInsertion.clipboardRestored()
        #expect(pasteboard.string(forType: .string) == "Old clipboard")
    }

    @Test func aPasteNobodyReadIsNotCalledInserted() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        VoiceTextInsertion.copy("Old clipboard", to: pasteboard)
        let unread = await paste("Dictated.", on: pasteboard, readAfter: nil, readLimit: .milliseconds(60))
        #expect(unread.result == .copiedToClipboard(.deliveryUnconfirmed))
        // Kept, and as ordinary text: a paste that comes later still finds it.
        #expect(pasteboard.string(forType: .string) == "Dictated.")
        #expect(pasteboard.pasteboardItems?.first?.types.contains(.init("org.nspasteboard.TransientType")) == false)

        // Something copied during the recording comes back instead; the capture holds the text.
        let began = pasteboard.changeCount
        VoiceTextInsertion.copy("Mine", to: pasteboard)
        let changed = await paste("Dictated.", on: pasteboard, readAfter: nil, initialChangeCount: began, readLimit: .milliseconds(60))
        #expect(changed.result == .copiedToClipboard(.deliveryUnconfirmed))
        #expect(pasteboard.string(forType: .string) == "Mine")
    }

    @Test func somethingCopiedWhileAPasteIsPendingIsNeverReplaced() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let name = pasteboard.name
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        // The whole path: the capture must hold its text, since the clipboard now belongs to the person.
        let capture = fixture.capture(pasteboard: pasteboard, deliverExternalText: { text, _, pasteboard, alsoCopy, count in
            await VoiceTextInsertion.atomicPaste(
                cleanText: text, preparedText: text, app: .current, pasteboard: pasteboard, alsoCopyToClipboard: alsoCopy,
                initialChangeCount: count, isSecureInputEnabled: { false }, frontmostApplication: { .current },
                modifierFlagsProvider: { [] },
                postCommandV: { _ in VoiceTextInsertion.copy("Mine", to: NSPasteboard(name: name)) }
            )
        })
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.finish()
        try await wait { capture.phase == .copiedFallback }
        #expect(capture.fallbackNeedsCopy)
        #expect(pasteboard.string(forType: .string) == "Mine")
        capture.copyPendingClipboardTranscript()
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
    }

    @Test func dictationsCloseTogetherBothPasteAndTheClipboardComesBack() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        VoiceTextInsertion.copy("Old clipboard", to: pasteboard)
        let first = await paste("One.", on: pasteboard, readAfter: .zero)
        // The next recording begins before the clipboard is back, and must not read that as a copy.
        let began = pasteboard.changeCount
        let second = await paste("Two.", on: pasteboard, readAfter: .milliseconds(100), initialChangeCount: began)
        #expect(first.read() == "One.")
        #expect(second.read() == "Two.")
        await VoiceTextInsertion.clipboardRestored()
        #expect(pasteboard.string(forType: .string) == "Old clipboard")

        _ = await paste("Three.", on: pasteboard, readAfter: .zero)
        let duringThree = pasteboard.changeCount
        await VoiceTextInsertion.clipboardRestored()
        #expect(VoiceTextInsertion.isUntouched(pasteboard, since: duringThree))
        VoiceTextInsertion.copy("Mine", to: pasteboard)
        #expect(!VoiceTextInsertion.isUntouched(pasteboard, since: duringThree))
    }

    /// A dictation held because something else was copied meanwhile, with history off.
    private func heldDictation(_ fixture: Fixture, on pasteboard: NSPasteboard) async throws -> VoiceCapture {
        let capture = fixture.capture(pasteboard: pasteboard, insertResult: .copiedToClipboard(.insertionFailed))
        capture.setStandaloneKeepsHistory(false)
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        VoiceTextInsertion.copy("Mine", to: pasteboard)
        capture.finish()
        try await wait { capture.phase == .copiedFallback }
        return capture
    }

    @Test func quittingAsksAboutHeldText() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let discarded = try await heldDictation(fixture, on: pasteboard)
        var asked: [Bool] = []
        let discardedQuit = await discarded.flushForTermination(askAboutHeldText: { asked.append($0); return .discard })
        #expect(discardedQuit)
        #expect(asked == [false])
        #expect(pasteboard.string(forType: .string) == "Mine")

        let kept = try await heldDictation(fixture, on: pasteboard)
        #expect(await kept.flushForTermination(askAboutHeldText: { _ in .keep }))
        #expect(pasteboard.string(forType: .string) == "Talvez não fazer o deploy ainda.")
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)
    }

    @Test func aRestartSavesHeldTextOnlyWhenAskedTo() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let discarded = try await heldDictation(fixture, on: pasteboard)
        #expect(await discarded.flushForTermination(isSystemQuit: true, askAboutHeldText: { _ in .discard }))
        #expect(try await fixture.repository.fetchAllNonDeleted().isEmpty)

        let kept = try await heldDictation(fixture, on: pasteboard)
        #expect(await kept.flushForTermination(isSystemQuit: true, askAboutHeldText: { _ in .keep }))
        #expect(try await fixture.repository.fetchAllNonDeleted().map(\.content) == ["Talvez não fazer o deploy ainda."])
    }

    /// The quit may still be refused by something else, and the next dictation must work.
    @Test func heldTextSavedForARestartLeavesTheRecorderFree() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = try await heldDictation(fixture, on: pasteboard)
        #expect(await capture.flushForTermination(isSystemQuit: true, askAboutHeldText: { _ in .keep }))
        #expect(capture.phase == .idle)
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        capture.cancel()
        try await wait { capture.phase == .idle }
    }

    /// Kept at the question about a long recording, the text is still on its way when Rasc quits.
    @Test func quittingWaitsForTextKeptAtTheQuestion() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let probe = SpeechGate()
        let delivery = DecodeGate()
        nonisolated(unsafe) var delivered = false
        let capture = fixture.capture(
            presentWindows: false,
            speech: .init(
                assetsAvailable: { true },
                prepare: {},
                transcribe: { _, ready in
                    await ready()
                    return VoiceReading(try await probe.waitResult("Confirmado."))
                },
                release: {}
            ),
            cancelConfirmationThreshold: .milliseconds(25),
            cancelConfirmationTimeout: .seconds(60),
            pasteboard: pasteboard,
            deliverExternalText: { _, _, _, _, _ in
                _ = await delivery.wait()
                delivered = true
                return .inserted
            }
        )
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        try await Task.sleep(for: .milliseconds(40))
        capture.finish()
        try await wait { capture.phase == .transcribing }
        capture.requestCancel()
        #expect(capture.isConfirmingCancel)
        await probe.finish(with: "Confirmado.")
        try await Task.sleep(for: .milliseconds(100))
        capture.keepRecording()
        let quit = Task { await capture.flushForTermination() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!delivered)
        await delivery.release()
        #expect(await quit.value)
        #expect(delivered)
    }

    /// A restart during a dictation finishes it without inserting anywhere; history, when on, keeps it.
    @Test func aRestartFinishesTheRecordingInsteadOfBeingRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        nonisolated(unsafe) var deliveries = 0
        var questions = 0
        let capture = fixture.capture(pasteboard: pasteboard, deliverExternalText: { _, _, _, _, _ in
            deliveries += 1
            return .inserted
        })
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        let quit = await capture.flushForTermination(
            isSystemQuit: true, finishLimit: .seconds(60), askAboutHeldText: { _ in questions += 1; return .discard }
        )
        #expect(quit)
        #expect(await fixture.input.active == nil)
        #expect(deliveries == 0)
        #expect(questions == 0)
        let notes = try await fixture.repository.fetchAllNonDeleted()
        #expect(notes.map(\.content) == ["Talvez não fazer o deploy ainda."])
        #expect(notes.first?.origin == .dictation)
    }

    @Test func aRestartNeverWaitsForeverForTheModel() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let gate = DecodeGate()
        let capture = fixture.capture(decode: { _ in await gate.wait() })
        capture.activate(intent: .dictate)
        try await wait { capture.phase == .listening }
        #expect(await capture.flushForTermination(
            isSystemQuit: true, finishLimit: .milliseconds(300), askAboutHeldText: { _ in .discard }
        ))
        await gate.release()
    }

    /// Hidden words cost no live reads, while the pause decode that makes Stop quick still runs.
    @Test(arguments: [VoiceRecorderStyle.full, .minimal])
    func hiddenWordsAreNotReadButPausesStillAre(style: VoiceRecorderStyle) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let probe = PauseReuseProbe()
        let microphone = SpeakingMicrophone([(-70, 300), (-20, 1_500), (-70, nil)])
        let capture = fixture.capture(presentWindows: false, speech: probe.speech(), input: microphone.input(), pasteboard: pasteboard)
        capture.setRecorderPosition(.bottom)
        capture.setRecorderStyle(style)
        capture.setRecorderShowsWords(style == .minimal)
        capture.setOutput(.clipboard)
        capture.setStandaloneKeepsHistory(false)
        capture.activate()
        try await wait { probe.decodes.count == 1 }
        #expect(probe.previews == 0)
        capture.finish()
        try await wait { capture.phase == .copied }
        #expect(probe.transcribes == 0)
        #expect(pasteboard.string(forType: .string) == "The kept pause decode.")
    }

    @Test func liveReadsAreRarerInLowPowerModeAndWhenHidden() {
        #expect(VoiceCapture.liveReadInterval(showsWords: true, isLowPower: false) == .milliseconds(500))
        #expect(VoiceCapture.liveReadInterval(showsWords: true, isLowPower: true) == .milliseconds(1_500))
        #expect(VoiceCapture.liveReadInterval(showsWords: false, isLowPower: false) == .seconds(10))
    }

    /// Runs one recording of `script` and returns the live reads made once `milliseconds` were heard.
    private func liveReads(
        _ script: [(dB: Double, ms: Int?)], after milliseconds: Int
    ) async throws -> (reads: Int, heard: Int) {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let probe = PauseReuseProbe()
        let microphone = SpeakingMicrophone(script)
        let capture = fixture.capture(presentWindows: false, speech: probe.speech(), input: microphone.input())
        capture.activate()
        try await wait { microphone.fedMilliseconds >= milliseconds }
        let result = (probe.previews, probe.previewedTo.last ?? 0)
        capture.cancel()
        try await wait { capture.phase == .idle }
        return result
    }

    /// At one read per 500 ms, 4 s used to give about eight.
    @Test func aSilentRoomIsReadRarely() async throws {
        #expect((1...3).contains(try await liveReads([(-60, nil)], after: 4_000).reads))
    }

    /// Speech the pause decode does not trust (no reliable level): the live words are its only
    /// reads, and they reach past the last word and the pause after it.
    @Test func quietSpeechIsReadToItsEnd() async throws {
        let read = try await liveReads([(-78, 300), (-64, 1_200), (-78, nil)], after: 3_500)
        #expect(read.reads >= 4)
        #expect(read.heard >= (1_500 + 440) * 16)
    }

    /// Polls until `predicate` holds. It returns as soon as it does, so the long ceiling only
    /// matters on a slow CI runner; on failure the caller's line is reported.
    private func wait(
        until predicate: () -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(8))
        }
        try #require(predicate(), "Timed out waiting for the state", sourceLocation: sourceLocation)
    }

    private struct Fixture {
        let directory: URL
        let database: URL
        let repository: NoteRepository
        let input = FakeMicrophone()
        let suite = "VoiceCaptureTests.\(UUID())"
        var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

        init() throws {
            // Delivery asks the application for its key window.
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            database = directory.appending(path: "rasc.sqlite")
            repository = try NoteRepository(databaseURL: database)
        }

        func cleanUp() {
            try? repository.closeForTesting()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        @MainActor
        func capture(
            enabled: Bool = true,
            authorization: AVAuthorizationStatus = .authorized,
            audible: Bool = true,
            presentWindows: Bool = false,
            speech: VoiceCapture.Speech? = nil,
            input custom: VoiceCapture.Input? = nil,
            modelTimeout: Duration = .seconds(35),
            stopTail: VoiceStopTail = VoiceStopTail(limit: .milliseconds(120)),
            cancelConfirmationThreshold: Duration = .seconds(30),
            escapeConfirmGuard: Duration = .milliseconds(400),
            cancelConfirmationTimeout: Duration = .seconds(6),
            issueDismissDelay: Duration = .seconds(60),
            readingTimeout: Duration = .seconds(30),
            escapeReleaseDelay: Duration = .seconds(60),
            accessibilityTrusted: Bool = false,
            pasteboard: NSPasteboard = .general,
            insertResult: VoiceTextInsertion.Result? = nil,
            deliverExternalText: (@MainActor @Sendable (String, NSRunningApplication?, NSPasteboard, Bool, Int) async -> VoiceTextInsertion.Result?)? = nil,
            insertInCurrentApp: Bool = false,
            isCurrentAppFrontmost: Bool = false,
            frontmostApplicationProvider: @escaping @MainActor @Sendable () -> NSRunningApplication? = {
                NSWorkspace.shared.frontmostApplication
            },
            decode: @escaping @Sendable (VoiceAudio) async throws -> String = { _ in "Talvez não fazer o deploy ainda." }
        ) -> VoiceCapture {
            defaults.set(enabled, forKey: VoiceCapture.preferenceKey)
            let resolvedAccessibilityTrusted: @Sendable () -> Bool = { accessibilityTrusted }
            let resolvedInsertText: (@MainActor @Sendable (String, NSRunningApplication?, NSPasteboard) -> VoiceTextInsertion.Result)? =
                insertResult.map { result in
                    { @MainActor _, _, _ in result }
                }
            let capture = VoiceCapture(
                preferences: defaults, supported: true,
                input: custom ?? .init(
                    authorization: { authorization },
                    requestAccess: { await input.request() },
                    start: { id, route in await input.start(id, audible: audible, route: route) },
                    stop: { id in await input.stop(id) }
                ),
                presentWindows: presentWindows,
                speech: speech ?? .init(assetsAvailable: { true }, prepare: {}, transcribe: { audio, ready in
                    await ready()
                    return VoiceReading(try await decode(audio))
                }, release: {}),
                modelTimeout: modelTimeout,
                stopTail: stopTail,
                cancelConfirmationThreshold: cancelConfirmationThreshold,
                escapeConfirmGuard: escapeConfirmGuard,
                cancelConfirmationTimeout: cancelConfirmationTimeout,
                accessibilityTrusted: resolvedAccessibilityTrusted,
                issueDismissDelay: issueDismissDelay,
                readingTimeout: readingTimeout,
                escapeReleaseDelay: escapeReleaseDelay,
                pasteboard: pasteboard,
                insertText: resolvedInsertText,
                deliverExternalText: deliverExternalText,
                insertInCurrentApp: { _, _, _ in insertInCurrentApp },
                isCurrentAppFrontmost: { isCurrentAppFrontmost },
                frontmostApplicationProvider: frontmostApplicationProvider,
                systemFocusedApplicationProvider: { $0 }
            )
            capture.connect(repository: repository)
            return capture
        }
    }
}

private final class AccessibilityFlowBox: @unchecked Sendable {
    nonisolated(unsafe) var prompts = 0
    nonisolated(unsafe) var settingsOpens = 0
    nonisolated(unsafe) var trusted = false
}

private actor FakeMicrophone {
    var active: UUID?
    var starts = 0
    var stops = 0
    var requests = 0
    private var route: (@Sendable () -> Void)?

    func request() -> Bool {
        requests += 1
        return true
    }

    func start(_ id: UUID, audible: Bool, route: @escaping @Sendable () -> Void) -> MicBuffer {
        self.route = route
        active = id
        starts += 1
        let buffer = MicBuffer(rate: 16_000)
        let samples = Array(repeating: audible ? Float(0.05) : 0, count: 1600)
        samples.withUnsafeBufferPointer { buffer.append($0) }
        return buffer
    }

    func stop(_ id: UUID) {
        if active == id {
            active = nil
            route = nil
            stops += 1
        }
    }

    func interrupt() { route?() }
}

private actor DecodeGate {
    private var pending: CheckedContinuation<String, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    func wait() async -> String {
        await withCheckedContinuation {
            pending = $0
            entered?.resume()
            entered = nil
        }
    }

    func waitUntilEntered() async {
        if pending == nil { await withCheckedContinuation { entered = $0 } }
    }

    func release() {
        pending?.resume(returning: "Stale text.")
        pending = nil
    }
}

private actor ModelReadinessProbe {
    private(set) var preparations = 0
    private(set) var releases = 0
    private var attempts = 0
    private var ready = false
    private var prepared: CheckedContinuation<Void, Never>?

    func nextAttempt() -> Int {
        attempts += 1
        return attempts
    }

    func prepare() async throws {
        preparations += 1
        prepared?.resume()
        prepared = nil
        try await waitUntilReady()
    }

    func waitUntilPrepared() async {
        if preparations == 0 {
            await withCheckedContinuation { prepared = $0 }
        }
    }

    func waitUntilReady() async throws {
        while !ready { try await Task.sleep(for: .milliseconds(8)) }
    }

    func makeReady() { ready = true }

    func release() { releases += 1 }
}

private final class DownloadStateProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _available = false
    private var _installed = false
    private var _prepares = 0
    private var _releases = 0
    private var _removals = 0
    private var _allowDownloadCompletion = true

    var available: Bool { lock.withLock { _available } }
    var installed: Bool { lock.withLock { _installed } }
    var prepares: Int { lock.withLock { _prepares } }
    var releases: Int { lock.withLock { _releases } }
    var removals: Int { lock.withLock { _removals } }
    var allowDownloadCompletion: Bool {
        get { lock.withLock { _allowDownloadCompletion } }
        set { lock.withLock { _allowDownloadCompletion = newValue } }
    }

    func markInstalled() {
        lock.withLock {
            _available = true
            _installed = true
        }
    }

    func markRemoved() {
        lock.withLock {
            _available = false
            _installed = false
            _removals += 1
        }
    }

    func recordPrepare() { lock.withLock { _prepares += 1 } }
    func recordRelease() { lock.withLock { _releases += 1 } }
}

private actor SpeechGate {
    private var continuation: CheckedContinuation<String, Error>?
    private var finishedValue: String?

    func waitResult(_ fallback: String) async throws -> String {
        if let finishedValue { return finishedValue }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func finish(with value: String) {
        finishedValue = value
        continuation?.resume(returning: value)
        continuation = nil
    }
}

private actor VoiceHandoffRefinementProvider: RefinementProvider {
    static let suggestion = "Talvez seja melhor não fazer o deploy hoje."
    nonisolated let metadata = RefinementMetadata(provider: "fake", modelIdentifier: "fake", promptVersion: "test")
    private(set) var requests: [RefinementRequest] = []

    func availability(for _: RefinementRequest) async -> RefinementAvailability { .available }

    func refine(_ request: RefinementRequest) async throws -> RefinementResult {
        requests.append(request)
        return .init(decision: .changed, kind: .messyText, text: Self.suggestion)
    }
}

@Suite(.serialized)
struct VoiceAudioPipelineTests {
    @Test(arguments: [240_001, 255_999, 480_000, 4_800_000])
    func longDecodeWindowsCoverEverySampleInOrder(frameCount: Int) {
        let windows = VoiceRecordingTranscription.windows(in: [Float](repeating: 0.04, count: frameCount))
        #expect(windows.first?.lowerBound == 0)
        #expect(windows.last?.upperBound == frameCount)
        // A word alone in a short last window is misheard: it keeps 3 s of company.
        #expect(windows.allSatisfy { (48_000...240_000).contains($0.count) })
        for (left, right) in zip(windows, windows.dropFirst()) {
            #expect(left.upperBound == right.lowerBound)
        }
    }

    @Test
    func longDecodePrefersPauseNearBoundary() {
        var samples = [Float](repeating: 0.04, count: 480_000)
        let pause = 220_160..<225_280
        samples.replaceSubrange(pause, with: repeatElement(0, count: pause.count))
        let windows = VoiceRecordingTranscription.windows(in: samples)
        #expect(windows.first.map { pause.contains($0.upperBound) } == true)
    }

    @Test
    func coverageRetryUsesUnaccountedAudioAndIgnoresSilence() {
        var samples = [Float](repeating: 0, count: 96_000)
        samples.replaceSubrange(16_000..<76_000, with: repeatElement(0.004, count: 60_000))
        #expect(VoiceRecordingTranscription.uncoveredFrames(in: samples[...], tokenStarts: []) >= 10)
        #expect(VoiceRecordingTranscription.uncoveredFrames(in: samples[...], tokenStarts: [1.1, 2.0, 3.0, 4.3]) == 0)
        #expect(VoiceRecordingTranscription.uncoveredFrames(in: samples[..<16_000], tokenStarts: []) == 0)
    }

    @Test
    func quietCutPicksQuietestBoundaryInRangeAndKeepsLatestOnTies() {
        let frame = 1_280
        var samples = [Float](repeating: 0.04, count: 100 * frame)
        #expect(VoiceRecordingTranscription.quietCut(in: samples, from: 20 * frame, through: 60 * frame) == 60 * frame)

        // A pause outside the search range is ignored.
        samples.replaceSubrange((9 * frame)..<(11 * frame), with: repeatElement(0, count: 2 * frame))
        #expect(VoiceRecordingTranscription.quietCut(in: samples, from: 20 * frame, through: 60 * frame) == 60 * frame)

        // The boundary centred on a pause inside the range wins.
        samples.replaceSubrange((29 * frame)..<(31 * frame), with: repeatElement(0, count: 2 * frame))
        #expect(VoiceRecordingTranscription.quietCut(in: samples, from: 20 * frame, through: 60 * frame) == 30 * frame)
    }

    @Test
    func retryAdoptionNeedsCoverageGainAndKeepsExistingTokens() {
        let current = [1, 2, 3, 4]
        func adopts(_ candidate: [Int], uncovered: Int) -> Bool {
            VoiceRecordingTranscription.retryIsBetter(
                candidateTokenIDs: candidate, candidateUncovered: uncovered,
                currentTokenIDs: current, currentUncovered: 20
            )
        }
        #expect(adopts([1, 2, 3, 4, 5, 6], uncovered: 0))
        #expect(adopts([1, 2, 3, 4, 5], uncovered: 10))
        // Accounting for fewer than 10 more frames is not enough.
        #expect(!adopts([1, 2, 3, 4, 5], uncovered: 11))
        // A retry may not drop tokens.
        #expect(!adopts([1, 2, 3], uncovered: 0))
        // At least 75% of the current token IDs must survive.
        #expect(adopts([1, 2, 3, 9], uncovered: 0))
        #expect(!adopts([1, 2, 7, 8, 9], uncovered: 0))
    }

    @Test
    func quietClauseAtWindowStartTriggersLeveledRetry() {
        // Round 5 lost a low-gain clause at the start of a window next to louder
        // speech; the decoder emitted tokens only for the loud part. That gap must
        // trigger a retry, and leveling must lift the quiet clause.
        let rate = 16_000
        let quietSamples = 3 * rate
        let samples: [Float] = (0..<(14 * rate)).map { index in
            let amplitude: Float = index < quietSamples ? 0.0028 : 0.1
            return amplitude * Float(sin(2 * Double.pi * 220 * Double(index) / Double(rate)))
        }
        let loudTokenStarts = stride(from: 3.2, through: 13.5, by: 0.5).map { $0 }
        #expect(VoiceRecordingTranscription.uncoveredFrames(in: samples[...], tokenStarts: loudTokenStarts) >= 10)
        let allTokenStarts = stride(from: 0.2, through: 13.5, by: 0.5).map { $0 }
        #expect(VoiceRecordingTranscription.uncoveredFrames(in: samples[...], tokenStarts: allTokenStarts) == 0)

        let (leveled, didLevel) = VoiceRecordingTranscription.levelQuietBlocks(samples[...])
        #expect(didLevel)
        let quietPeak = samples[..<quietSamples].map(abs).max() ?? 0
        let leveledPeak = leveled[..<(2 * rate)].map(abs).max() ?? 0
        #expect(leveledPeak > quietPeak * 10)
        #expect(Array(leveled[(4 * rate)...]) == Array(samples[(4 * rate)...]))
    }

    @Test
    func blankRetryGateCountsOnlyFramesWithSignal() {
        #expect(VoiceRecordingTranscription.signalFrames(in: [Float](repeating: 0, count: 16_000)) == 0)
        // -70 dBFS hiss stays below the floor; quiet speech level (-46 dBFS) counts.
        #expect(VoiceRecordingTranscription.signalFrames(in: [Float](repeating: 0.0003, count: 16_000)) == 0)
        var samples = [Float](repeating: 0, count: 16_000)
        samples.replaceSubrange(2_560..<6_400, with: repeatElement(0.005, count: 3_840))
        #expect(VoiceRecordingTranscription.signalFrames(in: samples) == 3)
    }

    @Test func mono16kFastPathSanitizesNonFiniteAndPreservesLength() throws {
        var samples: [Float] = [0.25, .nan, -0.25, .infinity, 0.5]
        samples.append(contentsOf: repeatElement(Float(0.1), count: 15_995))
        let audio = VoiceAudio(samples: samples, rate: 16_000, peak: 0.5, activitySeconds: 1.0)
        let out = try audio.mono16k()
        #expect(out.count == 16_000)
        #expect(out[1] == 0)
        #expect(out[3] == 0)
        #expect(out[0] == 0.25)
        let outFinite = out.allSatisfy(\.isFinite)
        #expect(outFinite)
    }

    @Test func mono16kStreams48kMultiChunkWithoutTruncationOrChunkBoundaryDrop() throws {
        // 35 seconds at 48 kHz spans 3 streaming 15 s blocks cleanly.
        let rate = 48_000.0
        let durationSeconds = 35
        let count = Int(rate) * durationSeconds
        let samples = (0..<count).map { index in
            Float(0.25 * sin(2.0 * .pi * 440.0 * Double(index) / rate))
        }
        let audio = VoiceAudio(samples: samples, rate: rate, peak: 0.25, activitySeconds: Double(durationSeconds))
        let out = try audio.mono16k()

        let expectedCount = 16_000 * durationSeconds
        #expect(abs(out.count - expectedCount) <= 64)
        let outFinite = out.allSatisfy(\.isFinite)
        #expect(outFinite)

        // Check signal energy across start, 15s chunk boundary, 30s chunk boundary, and tail.
        for second in [1, 14, 15, 29, 30, 34] {
            let start = second * 16_000
            let end = min(out.count, start + 8_000)
            let slice = Array(out[start..<end])
            let rms = sqrt(slice.reduce(Float(0)) { $0 + $1 * $1 } / Float(slice.count))
            #expect(rms > 0.14 && rms < 0.22)
        }
    }

    @Test func mono16kHandles44100HzAndMicBufferSelectsStrongerStereoChannel() throws {
        let rate44 = 44_100.0
        let count44 = Int(rate44 * 6.0)
        let samples44 = (0..<count44).map { i in Float(0.2 * sin(2.0 * .pi * 300.0 * Double(i) / rate44)) }
        let out44 = try VoiceAudio(samples: samples44, rate: rate44, peak: 0.2, activitySeconds: 6.0).mono16k()
        #expect(abs(out44.count - 96_000) <= 64)
        let out44Finite = out44.allSatisfy(\.isFinite)
        #expect(out44Finite)

        let rate = 48_000.0
        let micBuffer = MicBuffer(rate: rate, maxDurationSeconds: 10)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let frameCount = 4800
        for _ in 0..<10 {
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)))
            buf.frameLength = AVAudioFrameCount(frameCount)
            if let chData = buf.floatChannelData {
                for i in 0..<frameCount {
                    chData[0][i] = 0.0005 // quiet ambient hum on channel 0
                    chData[1][i] = 0.25   // strong speech signal on channel 1
                }
            }
            micBuffer.append(buf)
        }
        let captured = micBuffer.audio()
        #expect(captured.samples.count == 48_000)
        #expect(captured.peak > 0.2)
        let selectedStrongChannel = captured.samples.allSatisfy { $0 > 0.2 }
        #expect(selectedStrongChannel)
    }

    @Test func micBufferResetRateIfEmptyAdaptsBeforeFirstFrameAndLocksAfterward() throws {
        let buffer = MicBuffer(rate: 48_000, maxDurationSeconds: 10)
        #expect(!buffer.hasReceivedFrames)
        #expect(buffer.resetRateIfEmpty(16_000))
        #expect(buffer.rate == 16_000)

        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160))
        pcm.frameLength = 160
        if let ch = pcm.floatChannelData {
            for i in 0..<160 { ch[0][i] = 0.05 }
        }
        buffer.append(pcm)
        #expect(buffer.hasReceivedFrames)
        #expect(!buffer.resetRateIfEmpty(24_000))
        #expect(buffer.rate == 16_000)
    }

    @Test func micBufferStreamsLive48kHzCaptureTo16kHzMatchingOneShotResample() throws {
        let rate48 = 48_000.0
        let totalFrames = Int(rate48 * 16.2)
        let phaseStep = 2.0 * Double.pi * 280.0 / rate48
        var input = [Float]()
        input.reserveCapacity(totalFrames)
        for i in 0..<totalFrames {
            input.append(Float(0.25 * sin(phaseStep * Double(i))))
        }

        let liveBuffer = MicBuffer(
            rate: rate48,
            maxDurationSeconds: 20,
            compactTo16kDuringCapture: true
        )
        // Feed 1024-frame blocks across multiple 5 s chunks and past the 15 s
        // small-step -> maxOutputFrames transition to verify pool reuse & parity.
        var offset = 0
        while offset < input.count {
            let len = min(1024, input.count - offset)
            input.withUnsafeBufferPointer { base in
                liveBuffer.append(UnsafeBufferPointer(start: base.baseAddress! + offset, count: len))
            }
            offset += len
        }

        let streamedAudio = liveBuffer.audio()
        #expect(streamedAudio.rate == 16_000)
        #expect(abs(streamedAudio.activitySeconds - 16.2) < 0.05)

        let oneShot = try VoiceAudio(
            samples: input,
            rate: rate48,
            peak: 0.25,
            activitySeconds: 16.2
        ).mono16k()
        #expect(streamedAudio.samples.count == oneShot.count)
        let zeroCopy = try streamedAudio.mono16k()
        #expect(zeroCopy.count == oneShot.count)

        var maxDiff: Float = 0
        for (a, b) in zip(zeroCopy, oneShot) {
            maxDiff = max(maxDiff, abs(a - b))
        }
        #expect(maxDiff < 1e-5)
    }

    @Test func smartLeadingSpaceHandlesCurrencyAndEditorialPunctuation() {
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("100", precedingCharacter: "$") == "100")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("100", precedingCharacter: "€") == "100")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("100", precedingCharacter: "£") == "100")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("100", precedingCharacter: "¥") == "100")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("note", precedingCharacter: "—") == "note")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("hola", precedingCharacter: "¡") == "hola")
        #expect(VoiceTextInsertion.textWithSmartLeadingSpace("cómo", precedingCharacter: "¿") == "cómo")
    }

    @Test func matchesExpectedValueSupportsDOMNormalizationsAndRejectsPartialWrites() {
        // Exact match.
        #expect(VoiceTextInsertion.matchesExpectedValue("hello world", expected: "hello world"))
        // Non-breaking space normalization in browser/Electron contenteditables.
        #expect(VoiceTextInsertion.matchesExpectedValue(
            "hello\u{00a0}world",
            expected: "hello world",
            allowsDOMNormalization: true
        ))
        // CRLF normalization.
        #expect(VoiceTextInsertion.matchesExpectedValue(
            "hello\r\nworld",
            expected: "hello\nworld",
            allowsDOMNormalization: true
        ))
        // Empty or lone-newline DOM composer adding trailing newline block break.
        #expect(VoiceTextInsertion.matchesExpectedValue(
            "hello\n",
            expected: "hello",
            beforeValue: "",
            selectionLocation: 0,
            selectionLength: 0,
            allowsDOMNormalization: true,
            allowsTrailingNewlinePlaceholder: true
        ))
        #expect(VoiceTextInsertion.matchesExpectedValue(
            "hello\n",
            expected: "hello",
            beforeValue: "\n",
            selectionLocation: 0,
            selectionLength: 0,
            allowsDOMNormalization: true,
            allowsTrailingNewlinePlaceholder: true
        ))
        // Must still reject partial/truncated writes or trailing newline when field was non-empty.
        #expect(!VoiceTextInsertion.matchesExpectedValue(
            "hel",
            expected: "hello",
            allowsDOMNormalization: true,
            allowsTrailingNewlinePlaceholder: true
        ))
        #expect(!VoiceTextInsertion.matchesExpectedValue(
            "existing hello\n",
            expected: "existing hello",
            beforeValue: "existing",
            selectionLocation: 8,
            selectionLength: 0,
            allowsDOMNormalization: true,
            allowsTrailingNewlinePlaceholder: true
        ))
    }

    @MainActor
    @Test func inAppInsertionAndSnapshotRejectNSSecureTextField() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let secureField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        window.contentView = secureField
        window.makeFirstResponder(secureField)

        #expect(VoiceTextInsertion.captureInAppEditor(window: window, responder: secureField) == nil)
        #expect(!VoiceTextInsertion.insertIntoWindowEditor("secret", window: window, responder: secureField))
        #expect(secureField.stringValue.isEmpty)
    }
}

struct VoiceTranscriptHesitationTests {
    @Test(arguments: [
        // English, with the recognizer's pause commas and sentence case.
        ("Um, so we ship.", "So we ship."),
        ("Uh, we ship.", "We ship."),
        ("I think uh we should ship.", "I think we should ship."),
        ("I think, uh, we should ship.", "I think, we should ship."),
        ("apples, uh, oranges", "apples, oranges"),
        ("We ship, uh.", "We ship."),
        ("We ship uh.", "We ship."),
        ("We ship. Uh. Then we test.", "We ship. Then we test."),
        ("We ship. Um, then we test.", "We ship. Then we test."),
        ("So, um... we ship.", "So, we ship."),
        ("So, umm… we ship.", "So, we ship."),
        ("Uhm, hmm, okay.", "Okay."),
        ("Uh, um, so.", "So."),
        ("Erm, the v2.1 release", "The v2.1 release"),
        ("Ehh, not sure", "Not sure"),
        ("UH, THE PLAN", "THE PLAN"),
        ("Um, iPhone sales are up.", "iPhone sales are up."),
        ("- Um, buy milk", "- Buy milk"),
        // Portuguese.
        ("Éé, então a gente vai.", "Então a gente vai."),
        ("Eu acho que, um, a gente pode.", "Eu acho que, a gente pode."),
        ("Hã, não sei.", "Não sei."),
        ("Ahn, talvez amanhã.", "Talvez amanhã."),
        ("Hum, talvez.", "Talvez."),
        // Spanish, German, French, Italian.
        ("Eh, quizás mañana.", "Quizás mañana."),
        ("Ähm, wir treffen uns.", "Wir treffen uns."),
        ("Euh, je pense que oui.", "Je pense que oui."),
        ("Ehm, non lo so.", "Non lo so."),
        // Each line keeps its own sentence start.
        ("Uh, first line\nUm, second line", "First line\nSecond line"),
    ])
    func removesStandaloneHesitations(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        // Real words that sound or look like fillers.
        "Eu tenho um carro.",
        "Um carro passou.",
        "Um.",
        "Um, dois, três, testando.",
        "Tem um, tipo, problema.",
        "É isso, é verdade.",
        "Ele é bom.",
        "Wir treffen uns um 5 Uhr, um zu reden.",
        "Er ist da.",
        "I hum along.",
        "The umbrella and the hummus.",
        "Humberto e Umberto chegaram.",
        // Questions and answers that carry meaning.
        "Hã? O quê?",
        "Está bien, ¿eh?",
        "Uh-huh, that works.",
        "Uh-oh.",
        "Mm-hmm.",
        // Discourse words and uncertainty are kept.
        "Bueno, este, pues, tipo, like, so.",
        "Maybe, talvez, quizás, peut-être.",
        "Well, I guess, you know, probably.",
        // Quoted mentions and identifiers.
        "He said \"um\" a lot.",
        "Set UH_RETRY to 3.",
        "Open uh.json and hmm/notes.md.",
        "Mail uh@example.com now.",
    ])
    func keepsRealWordsAndMeaning(input: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == input)
    }

    @Test func hesitationOnlyTranscriptBecomesEmpty() {
        #expect(VoiceTranscriptSanitizer.clean("Uh.").isEmpty)
        #expect(VoiceTranscriptSanitizer.clean("Hmm, uhm...").isEmpty)
        #expect(VoiceTranscriptSanitizer.clean(" <unk> Uh. ").isEmpty)
    }
}

private final class LivePreviewProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var startedIDs: [UUID] = []
    private var endedIDs: [UUID] = []
    var started: [UUID] { lock.withLock { startedIDs } }
    var ended: [UUID] { lock.withLock { endedIDs } }
    func start(_ id: UUID) -> Bool { lock.withLock { startedIDs.append(id) }; return true }
    func preview() -> String? { "Uh, a partial guess" }
    func end(_ id: UUID) { lock.withLock { endedIDs.append(id) } }
}

/// A microphone that speaks a script of (dBFS, ms) parts in real time, as 20 ms blocks of a tone or
/// low noise, the last part until stopped.
private final class SpeakingMicrophone: @unchecked Sendable {
    private let lock = NSLock()
    private let script: [(dB: Double, ms: Int?)]
    private let gap: Duration?
    private var fed = 0
    private var running = false
    private var route: (@Sendable () -> Void)?
    var fedMilliseconds: Int { lock.withLock { fed / 16 } }

    /// With `gapAfterFirst` the microphone changes after the first part and needs that long to send the next.
    /// Sound is sent `block` at a time, `late` after it was heard, as a real microphone does.
    init(
        _ script: [(dB: Double, ms: Int?)], gapAfterFirst: Duration? = nil, saysItChanged: Bool = true,
        block: Int = 20, late: Duration = .zero
    ) {
        self.script = script
        self.saysItChanged = saysItChanged
        gap = gapAfterFirst
        blockFrames = block * 16
        self.late = late
    }

    private let blockFrames: Int
    private let saysItChanged: Bool
    private let late: Duration
    private var begun: ContinuousClock.Instant?
    /// How far into the script the speaker is; what has been sent is behind this.
    var spokenMilliseconds: Int { lock.withLock { begun }.map { Int($0.duration(to: .now) / .milliseconds(1)) } ?? 0 }

    func interrupt() { lock.withLock { route }?() }

    func input(named name: String? = nil) -> VoiceCapture.Input {
        .init(
            authorization: { .authorized },
            requestAccess: { true },
            start: { [self] _, route in
                let buffer = start(route)
                buffer.microphoneName = name
                return buffer
            },
            stop: { [self] _ in lock.withLock { running = false; self.route = nil } }
        )
    }

    private func start(_ route: @escaping @Sendable () -> Void) -> MicBuffer {
        let buffer = MicBuffer(rate: 16_000)
        lock.withLock { fed = 0; running = true; self.route = route }
        let script = self.script
        Task.detached { [self] in
            var start = ContinuousClock.now
            lock.withLock { begun = start }
            var frame = 0
            var pending: [Float] = []
            for (part, (dB, ms)) in script.enumerated() {
                if part == 1, let gap {
                    if saysItChanged { buffer.beginSwitch() }
                    try? await Task.sleep(for: gap)
                    start = start.advanced(by: gap)
                }
                let amplitude = Float(pow(10, dB / 20) * 2.squareRoot())
                let end = ms.map { frame + $0 * 16 } ?? .max
                while frame < end {
                    guard lock.withLock({ running }) else { return }
                    pending += (frame..<(frame + 320)).map { amplitude * Float(sin(Double($0) * 2 * .pi * 220 / 16_000)) }
                    frame += 320
                    let heard = start.advanced(by: .milliseconds(frame / 16))
                    if late > .zero { try? await Task.sleep(until: heard.advanced(by: late)) }
                    if pending.count >= blockFrames {
                        guard lock.withLock({ running }) else { return }
                        pending.withUnsafeBufferPointer { buffer.append($0, age: max(.zero, heard.duration(to: .now))) }
                        pending = []
                        lock.withLock { fed = frame }
                    }
                    try? await Task.sleep(until: heard)
                }
            }
        }
        return buffer
    }
}

/// Speech for the pause-reuse tests: the pause decode covers what the buffer holds when it runs.
private final class PauseReuseProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var decoded: [Int] = []
    private var committed: [Int] = []
    private var transcribed = 0
    private var previewed: [Int] = []
    private var accepts: Bool
    var decodes: [Int] { lock.withLock { decoded } }
    var commits: [Int] { lock.withLock { committed } }
    var transcribes: Int { lock.withLock { transcribed } }
    var previews: Int { previewedTo.count }
    /// 16 kHz samples recorded at each live read.
    var previewedTo: [Int] { lock.withLock { previewed } }
    var acceptsCommit: Bool {
        get { lock.withLock { accepts } }
        set { lock.withLock { accepts = newValue } }
    }

    init(acceptsCommit: Bool = true) { accepts = acceptsCommit }

    func speech() -> VoiceCapture.Speech {
        .init(
            assetsAvailable: { true }, prepare: {},
            transcribe: { [self] _, ready in
                await ready()
                lock.withLock { transcribed += 1 }
                return "The batch text."
            },
            release: {},
            startLive: { _ in true },
            previewLive: { [self] _, buffer in
                let count = buffer.pauseState().analyzed
                lock.withLock { previewed.append(count) }
                return "A partial guess"
            },
            endLive: { _ in },
            decodeLive: { [self] _, buffer in
                let count = buffer.pauseState().analyzed
                lock.withLock { decoded.append(count) }
                return ("The kept pause decode.", count)
            },
            commitLive: { [self] _, _, minimum in
                lock.withLock {
                    committed.append(minimum)
                    guard accepts, let last = decoded.last, last >= minimum else { return nil }
                    return "The kept pause decode."
                }
            }
        )
    }
}

/// Records every model call so the live and batch paths can be compared call by call.
private actor DecodeLog {
    var calls: [String] = []
    func add(_ call: String) { calls.append(call) }
}

/// Live partials must commit exactly the batch text. A deterministic fake model makes
/// that checkable without the speech model: text and token timings depend only on the
/// exact samples it receives, and quiet-but-energetic stretches get no tokens, so the
/// gap-recovery retries run; short clips that start with signal decode blank, so the
/// short-clip retry runs.
@Suite
struct VoiceIncrementalTranscriptionTests {
    private static func fakeModel(_ log: DecodeLog?) -> VoiceRecordingTranscription.Decode {
        { samples in
            // Raw bits and an index: iterating millions of samples one by one takes minutes in a debug build.
            let checksum = samples.withUnsafeBytes { raw in
                let bits = raw.bindMemory(to: UInt32.self)
                var checksum: UInt64 = 1469598103934665603
                var index = 0
                while index < bits.count {
                    checksum = (checksum ^ UInt64(bits[index])) &* 1099511628211
                    index += 1
                }
                return checksum
            }
            await log?.add("\(samples.count):\(checksum)")
            if samples.count < 5 * 16_000, samples.prefix(3_200).contains(where: { $0 != 0 }) {
                return ASRResult(text: "", confidence: 1, duration: 0, processingTime: 0, tokenTimings: [])
            }
            var words: [String] = []
            var tokens: [TokenTiming] = []
            for block in stride(from: 0, to: samples.count, by: 16_000) {
                let end = min(block + 16_000, samples.count)
                let power = samples[block..<end].withUnsafeBufferPointer { vDSP.meanSquare($0) }
                guard power > 0.0001 else { continue }
                let hash = samples.withUnsafeBytes { raw in
                    let bits = raw.bindMemory(to: UInt32.self)
                    var hash: UInt32 = 2166136261
                    var index = block
                    while index < end {
                        hash = (hash ^ bits[index]) &* 16777619
                        index += 1
                    }
                    return hash
                }
                let id = Int(hash % 500)
                words.append("w\(id)")
                let time = Double(block) / 16_000
                tokens.append(TokenTiming(token: "w\(id)", tokenId: id, startTime: time, endTime: time + 0.5, confidence: 1))
            }
            return ASRResult(
                text: words.joined(separator: " "), confidence: 1, duration: 0, processingTime: 0, tokenTimings: tokens
            )
        }
    }

    /// Speech-like bursts, short pauses and long quiet-speech stretches, seeded.
    private static func recording(seconds: Double, seed: UInt64) -> [Float] {
        var state = seed
        func random() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        let count = Int(seconds * 16_000)
        var samples: [Float] = []
        samples.reserveCapacity(count)
        while samples.count < count {
            let kind = random()
            let length = Int((0.2 + random() * (kind < 0.15 ? 4 : 1.8)) * 16_000)
            let amplitude: Float = kind < 0.15 ? 0.005 : kind < 0.45 ? 0.0005 : 0.1
            let pitch = 0.02 + random() * 0.05
            for i in 0..<min(length, count - samples.count) {
                samples.append(amplitude * (sin(Float(i) * pitch) + random() - 0.5))
            }
        }
        return samples
    }

    @Test(arguments: [0.4, 8, 15.08, 16.3, 31, 75, 181])
    func liveEngineCommitsExactlyTheBatchText(seconds: Double) async throws {
        var recording = Self.recording(seconds: seconds, seed: UInt64(seconds * 1000))
        // VoiceModel pads short recordings to 1 s before either path.
        if recording.count < 16_000 { recording += [Float](repeating: 0, count: 16_000 - recording.count) }
        let batchLog = DecodeLog()
        let batch = try await VoiceRecordingTranscription.transcribe(recording, decode: Self.fakeModel(batchLog))

        // Recording: irregular chunks with a preview after each; Stop arrives before
        // the last 0.3 s were seen live.
        let liveLog = DecodeLog()
        let windows = Self.fakeModel(liveLog)
        let previews = Self.fakeModel(nil)
        var engine = VoiceIncrementalTranscription()
        var fed = 0
        var chunk = 3_000
        while fed < recording.count - 4_800 {
            let next = min(recording.count - 4_800, fed + chunk)
            try await engine.append(Array(recording[fed..<next]), decode: windows)
            _ = try await engine.preview(decode: previews)
            fed = next
            chunk = chunk % 13_000 + 2_700
        }
        if seconds > 30 { #expect(engine.frozen.count >= Int(seconds / 15) - 1) }
        let live = try await engine.finish(recording, decode: windows)
        #expect(live == batch)
        let liveCalls = await liveLog.calls
        let batchCalls = await batchLog.calls
        #expect(liveCalls == batchCalls)
        if seconds > 30 { #expect(batchCalls.count > Int(seconds / 15)) }
    }

    /// A sentence said more softly than the one before it gets no tokens the first time.
    @Test func aSoftSentenceInAShortRecordingIsReadAgain() async throws {
        func talk(_ level: Float, _ seconds: Int) -> [Float] {
            let step: Double = 2 * .pi * 220 / 16_000
            return (0..<(seconds * 16_000)).map { index -> Float in level * Float(sin(step * Double(index))) }
        }
        var recording: [Float] = talk(0.1, 5)
        recording += [Float](repeating: 0, count: 8_000)
        recording += talk(0.006, 4)
        let log = DecodeLog()
        let read = try await VoiceRecordingTranscription.transcribe(recording, decode: Self.fakeModel(log))
        let once = try await Self.fakeModel(nil)(recording)
        #expect(await log.calls.count > 1)
        #expect(read.text.split(separator: " ").count > once.text.split(separator: " ").count)
        var engine = VoiceIncrementalTranscription()
        try await engine.append(recording, decode: Self.fakeModel(nil))
        #expect(try await engine.finish(recording, decode: Self.fakeModel(nil)) == read)
        // Nothing said, nothing read again.
        let quiet = DecodeLog()
        _ = try await VoiceRecordingTranscription.transcribe(talk(0.1, 9), decode: Self.fakeModel(quiet))
        #expect(await quiet.calls.count == 1)
    }

    /// Past 5 minutes the engine lets read audio go. The calls to the model, and so the text, stay those of
    /// the batch path, and a decode made at a pause holds the same words.
    /// One at a time: side by side they would hold every thread of a small machine.
    @Test(.serialized, arguments: [299.0, 372, 960])
    func liveEngineReadsALongRecordingLikeTheBatchPath(seconds: Double) async throws {
        let recording = Self.recording(seconds: seconds, seed: UInt64(seconds))
        let batchLog = DecodeLog()
        let batch = try await VoiceRecordingTranscription.transcribe(recording, decode: Self.fakeModel(batchLog))
        let liveLog = DecodeLog()
        var engine = VoiceIncrementalTranscription()
        var fed = 0
        while fed < recording.count - 4_800 {
            let next = min(recording.count - 4_800, fed + 39_000)
            try await engine.append(Array(recording[fed..<next]), decode: Self.fakeModel(liveLog))
            fed = next
        }
        #expect(engine.count == fed)
        #expect(engine.dropped % ASRConstants.samplesPerEncoderFrame == 0)
        if seconds <= MicBuffer.shortRecordingSeconds {
            #expect(engine.dropped == 0)
        } else {
            #expect(engine.samples.count < 30 * 16_000)
        }
        var atPause = engine
        let heard = try await atPause.finishHeard(decode: Self.fakeModel(nil))
        #expect(heard == (try await VoiceRecordingTranscription.transcribe(Array(recording[..<fed]), decode: Self.fakeModel(nil))))
        #expect(engine.isPrefix(of: recording))
        #expect(try await engine.finish(recording, decode: Self.fakeModel(liveLog)) == batch)
        #expect(await liveLog.calls == batchLog.calls)
    }

    @Test func liveEngineStillRefusesChangedOrShorterAudioPastFiveMinutes() async throws {
        let recording = Self.recording(seconds: 330, seed: 11)
        var engine = VoiceIncrementalTranscription()
        try await engine.append(recording, decode: Self.fakeModel(nil))
        #expect(engine.dropped > 0)
        var changed = recording
        changed[engine.dropped + 100] += 0.001
        #expect(!engine.isPrefix(of: changed))
        #expect(!engine.isPrefix(of: Array(recording.dropLast())))
    }

    @Test func liveEngineRefusesAudioThatIsNotTheRecordingPrefix() async throws {
        let recording = Self.recording(seconds: 40, seed: 7)
        var engine = VoiceIncrementalTranscription()
        try await engine.append(Array(recording[..<(35 * 16_000)]), decode: Self.fakeModel(nil))
        #expect(!engine.frozen.isEmpty)
        var changed = recording
        changed[1_000] += 0.001
        var first = engine
        #expect(try await first.finish(changed, decode: Self.fakeModel(nil)) == nil)
        #expect(try await engine.finish(Array(recording[..<(20 * 16_000)]), decode: Self.fakeModel(nil)) == nil)
    }

    @Test(arguments: [48_000.0, 44_100.0, 16_000.0])
    func micBufferLiveSamplesArePrefixesOfTheFinalRecording(rate: Double) throws {
        let input = Self.recording(seconds: 12.3 * rate / 16_000, seed: 3)
        let plain = MicBuffer(rate: rate, maxDurationSeconds: 20, compactTo16kDuringCapture: true)
        let live = MicBuffer(rate: rate, maxDurationSeconds: 20, compactTo16kDuringCapture: true)
        var seen: [Float] = []
        var offset = 0
        var block = 512
        var reads = 0
        while offset < input.count {
            let length = min(block, input.count - offset)
            input.withUnsafeBufferPointer { base in
                let slice = UnsafeBufferPointer(rebasing: base[offset..<(offset + length)])
                plain.append(slice)
                live.append(slice)
            }
            offset += length
            block = block % 4_000 + 480
            if offset / Int(rate / 2) > reads {
                reads += 1
                seen += try #require(live.liveSamples(from: seen.count))
            }
        }
        #expect(reads > 20)
        #expect(seen.count > 10 * 16_000)
        let expected = try plain.audio().mono16k()
        let final = try live.audio().mono16k()
        #expect(final.count == expected.count)
        #expect(VoiceIncrementalTranscription.isPrefix(expected, of: final))
        #expect(VoiceIncrementalTranscription.isPrefix(seen, of: final))
        #expect(live.liveSamples(from: 0) == nil)
    }
}
