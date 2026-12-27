import RascCore
import AppKit
import Combine
import KeyboardShortcuts

@MainActor
protocol MenuBarControllerDelegate: AnyObject {
    func menuBarOpenHome()
    func menuBarExportThoughts()
    func menuBarOpenScratch()
    func menuBarNewScratch()
    func menuBarOpenSearch()
    func menuBarOpenSettings()
    func menuBarCheckForUpdates()
    func menuBarSendFeedback()
    func menuBarQuit()
    var menuBarNeedsStorageRecovery: Bool { get }
    func menuBarRetryStorageRecovery()
    var menuBarMeeting: MeetingMenuState { get }
    func menuBarMeeting(_ command: MeetingMenuState.Command)
    #if DEBUG
    func menuBarResetOnboarding()
    #endif
}

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private weak var delegate: MenuBarControllerDelegate?

    init(delegate: MenuBarControllerDelegate) {
        self.delegate = delegate
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureMenu()
    }

    private var voiceItems: [NSMenuItem] = []
    private var meetingStatusItem: NSMenuItem?
    private var meetingShowItem: NSMenuItem?
    private var meetingPauseItem: NSMenuItem?
    private var speechModelItem: NSMenuItem?
    private var speechModelUpdates: AnyCancellable?
    private var accessibilityItem: NSMenuItem?
    private var lastDictationItem: NSMenuItem?
    private var meetingItem: NSMenuItem?
    private var clipboardItem: NSMenuItem?
    private var noteRequiringItems: [NSMenuItem] = []
    private var storageRecoveryItem: NSMenuItem?
    private var checkForUpdatesItem: NSMenuItem?
    /// First in the menu while the icon carries the update dot, so the dot leads somewhere.
    private var availableUpdateItems: [NSMenuItem] = []
    private var baseIconImage: NSImage?

    private func configureMenu() {
        guard statusItem.button != nil else { return }

        if let image = NSImage(named: "MenuBarIcon") {
            image.isTemplate = true
            baseIconImage = image
        } else if let fallback = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil) {
            fallback.isTemplate = true
            baseIconImage = fallback
        }
        observeUpdaterBadge()

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        let updateItem = makeItem(title: "", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.image = Self.updateDot
        availableUpdateItems = [updateItem, .separator()]
        availableUpdateItems.forEach(menu.addItem)

        let recoveryItem = makeItem(
            title: String(localized: "Retry Opening Notes…"),
            action: #selector(retryStorageRecovery),
            keyEquivalent: ""
        )
        recoveryItem.isHidden = true
        storageRecoveryItem = recoveryItem
        menu.addItem(recoveryItem)

        let scratch = makeItem(
            title: String(localized: "Open Scratchpad", comment: "Menu command. Scratchpad is a product name"),
            action: #selector(openScratch),
            keyEquivalent: ""
        )
        scratch.setShortcut(for: .toggleScratchpad)
        noteRequiringItems.append(scratch)
        menu.addItem(scratch)
        let home = makeItem(
            title: String(localized: "Open Home", comment: "Menu command. Home is a product name"),
            action: #selector(openRasc),
            keyEquivalent: ""
        )
        home.setShortcut(for: .toggleHome)
        noteRequiringItems.append(home)
        menu.addItem(home)
        let newScratchItem = makeItem(
            title: String(localized: "New Scratch"),
            action: #selector(newScratch),
            keyEquivalent: "n",
            modifierMask: .command
        )
        noteRequiringItems.append(newScratchItem)
        menu.addItem(newScratchItem)
        let searchItem = makeItem(
            title: String(localized: "Search Thoughts"),
            action: #selector(openSearch),
            keyEquivalent: "p",
            modifierMask: .command
        )
        noteRequiringItems.append(searchItem)
        menu.addItem(searchItem)
        let clipboard = makeItem(title: String(localized: "Clipboard History"), action: #selector(openClipboardHistory), keyEquivalent: "")
        clipboard.setShortcut(for: .clipboardHistory)
        clipboard.isHidden = !ClipboardHistory.shared.isEnabled
        clipboardItem = clipboard
        menu.addItem(clipboard)
        if VoiceCapture.isSupported {
            let speechModel = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            speechModel.isEnabled = false
            speechModel.isHidden = true
            speechModelItem = speechModel
            menu.addItem(speechModel)
            let accessibility = makeItem(title: "", action: #selector(allowVoiceAccessibility), keyEquivalent: "")
            accessibility.isHidden = true
            accessibilityItem = accessibility
            menu.addItem(accessibility)
            voiceItems = [
                makeItem(title: String(localized: "Voice to Scratchpad…"), action: #selector(voiceToScratchpad), keyEquivalent: ""),
                makeItem(title: String(localized: "Dictate…"), action: #selector(voiceDictate), keyEquivalent: ""),
                makeItem(title: String(localized: "Cancel Recording"), action: #selector(cancelVoiceCapture), keyEquivalent: ""),
            ]
            voiceItems.forEach(menu.addItem)
            let lastDictation = makeItem(title: String(localized: "Copy Last Dictation"), action: #selector(copyLastDictation), keyEquivalent: "")
            lastDictation.isHidden = true
            lastDictationItem = lastDictation
            menu.addItem(lastDictation)
        }
        let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        meetingStatusItem = statusLine
        meetingShowItem = makeItem(
            title: MeetingCopy.showTranscriptCommand, action: #selector(showTranscript), keyEquivalent: ""
        )
        meetingPauseItem = makeItem(title: MeetingCopy.pauseCommand, action: #selector(pauseMeeting), keyEquivalent: "")
        meetingItem = makeItem(title: MeetingCopy.startCommand, action: #selector(toggleMeeting), keyEquivalent: "")
        [meetingStatusItem, meetingShowItem, meetingPauseItem, meetingItem].compactMap { $0 }.forEach(menu.addItem)
        refreshMeetingItems()
        menu.addItem(.separator())
        let exportItem = makeItem(
            title: String(localized: "Export Thoughts…"),
            action: #selector(exportThoughts),
            keyEquivalent: ""
        )
        noteRequiringItems.append(exportItem)
        menu.addItem(exportItem)
        menu.addItem(makeItem(
            title: String(localized: "Settings…"),
            action: #selector(openSettings),
            keyEquivalent: ",",
            modifierMask: .command
        ))
        let checkUpdatesItem = makeItem(
            title: String(localized: "Check for Updates…"),
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        )
        checkForUpdatesItem = checkUpdatesItem
        menu.addItem(checkUpdatesItem)
        menu.addItem(makeItem(
            title: String(localized: "Send Feedback…"),
            action: #selector(sendFeedback),
            keyEquivalent: ""
        ))
        menu.addItem(.separator())
        #if DEBUG
        menu.addItem(makeItem(
            title: String(localized: "Reset Onboarding"),
            action: #selector(resetOnboarding),
            keyEquivalent: ""
        ))
        menu.addItem(.separator())
        #endif
        menu.addItem(makeItem(
            title: String(localized: "Quit Rasc"),
            action: #selector(quit),
            keyEquivalent: "q",
            modifierMask: .command
        ))

        statusItem.menu = menu
        refreshUpdateItems()
        applyInternalShortcuts()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(internalShortcutsDidChange),
            name: InternalShortcutStore.didChange,
            object: nil
        )
    }

    @objc private func internalShortcutsDidChange() {
        applyInternalShortcuts()
    }

    private func applyInternalShortcuts() {
        guard let menu = statusItem.menu else { return }
        for item in menu.items {
            guard let command = InternalCommand.allCases.first(where: { $0.menuTitle == item.title }) else {
                continue
            }
            let shortcut = InternalShortcutStore.shared.shortcut(for: command)
            item.keyEquivalent = shortcut.key
            item.keyEquivalentModifierMask = shortcut.modifierMask
        }
    }

    private func makeItem(
        title: String,
        action: Selector,
        keyEquivalent: String,
        modifierMask: NSEvent.ModifierFlags = []
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.keyEquivalentModifierMask = modifierMask
        return item
    }

    private func observeUpdaterBadge() {
        withObservationTracking {
            _ = AppUpdaterState.shared.availableUpdate
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshStatusButtonAppearance()
                self?.refreshUpdateItems()
                self?.observeUpdaterBadge()
            }
        }
        refreshStatusButtonAppearance()
    }

    func refreshStatusButtonAppearance() {
        guard let button = statusItem.button, let baseImage = baseIconImage else { return }
        let needsRecovery = delegate?.menuBarNeedsStorageRecovery ?? false
        let hasUpdate = AppUpdaterState.shared.availableUpdate != nil

        if needsRecovery {
            let label = String(localized: "Rasc — Notes unavailable")
            button.setAccessibilityLabel(label)
            button.toolTip = label
        } else if let update = AppUpdaterState.shared.availableUpdate {
            let label = String(localized: "Rasc — Update to \(update.displayVersion) available")
            button.setAccessibilityLabel(label)
            button.toolTip = label
        } else {
            button.setAccessibilityLabel("Rasc")
            button.toolTip = nil
        }

        let meeting = delegate?.menuBarMeeting ?? .idle
        if meeting.isActive, !needsRecovery {
            let label = meeting.isPaused ? String(localized: "Rasc — Meeting paused") : String(localized: "Rasc — Transcribing a meeting")
            button.setAccessibilityLabel(label)
            button.toolTip = label
            button.image = Self.meetingIcon(baseImage, isPaused: meeting.isPaused)
            return
        }

        guard hasUpdate || needsRecovery else {
            button.image = baseImage
            return
        }

        let badgeColor: NSColor = needsRecovery ? .systemRed : Self.updateDotColor
        let size = baseImage.size
        let badged = NSImage(size: size, flipped: false) { rect in
            if let tinted = baseImage.copy() as? NSImage {
                tinted.isTemplate = false
                tinted.lockFocus()
                NSColor.labelColor.set()
                NSRect(origin: .zero, size: size).fill(using: .sourceIn)
                tinted.unlockFocus()
                tinted.draw(in: rect)
            } else {
                baseImage.draw(in: rect)
            }
            let dotSize: CGFloat = 5
            let dotRect = NSRect(x: size.width - dotSize, y: 0, width: dotSize, height: dotSize)
            badgeColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        badged.isTemplate = false
        button.image = badged
    }

    /// A dot while listening, two bars while paused, cut out of the icon's corner. Stays a template.
    static func meetingIcon(_ base: NSImage, isPaused: Bool) -> NSImage {
        let size = base.size
        let image = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            let mark = NSRect(x: size.width - 7, y: 0, width: 7, height: 7)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: mark.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            if isPaused {
                for x in [mark.minX + 1, mark.minX + 4.2] {
                    NSBezierPath(roundedRect: NSRect(x: x, y: 0.3, width: 2, height: 6.4), xRadius: 1, yRadius: 1).fill()
                }
            } else {
                NSBezierPath(ovalIn: mark).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func refreshMeetingItems() {
        let meeting = delegate?.menuBarMeeting ?? .idle
        let commands = meeting.commands
        meetingStatusItem?.title = meeting.title ?? ""
        meetingStatusItem?.isHidden = meeting.title == nil
        meetingShowItem?.isHidden = !commands.contains(.showTranscript)
        meetingPauseItem?.isHidden = !commands.contains(.pause) && !commands.contains(.resume)
        meetingPauseItem?.title = commands.contains(.resume) ? MeetingCopy.resumeCommand : MeetingCopy.pauseCommand
        meetingItem?.isHidden = !commands.contains(.start) && !commands.contains(.stop)
        meetingItem?.title = commands.contains(.stop) ? MeetingCopy.stopCommand : MeetingCopy.startCommand
        meetingItem?.isEnabled = commands.contains(.stop) || delegate?.menuBarNeedsStorageRecovery != true
    }

    private func refreshUpdateItems() {
        let update = AppUpdaterState.shared.availableUpdate
        if let update { availableUpdateItems.first?.title = String(localized: "Update Rasc to \(update.displayVersion)…") }
        availableUpdateItems.forEach { $0.isHidden = update == nil }
        checkForUpdatesItem?.isHidden = update != nil
    }

    private static let updateDotColor = NSColor.systemOrange

    /// The dot of the menu bar icon, repeated beside the item that clears it.
    private static let updateDot: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            updateDotColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 4.5, dy: 4.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }()

    var menu: NSMenu? { statusItem.menu }

    private func refreshSpeechModelItem() {
        let title = VoiceCapture.shared.modelMenuTitle
        speechModelItem?.title = title ?? ""
        speechModelItem?.isHidden = title == nil
    }

    func menuWillOpen(_ menu: NSMenu) {
        KeyboardShortcuts.disable(.toggleScratchpad, .toggleHome)
        GlobalModifierDispatcher.shared.isSuspended = true
        let needsRecovery = delegate?.menuBarNeedsStorageRecovery ?? false
        storageRecoveryItem?.isHidden = !needsRecovery
        noteRequiringItems.forEach { $0.isEnabled = !needsRecovery }
        clipboardItem?.isHidden = !ClipboardHistory.shared.isEnabled
        refreshMeetingItems()
        refreshStatusButtonAppearance()
        refreshUpdateItems()
        guard voiceItems.count == 3 else { return }
        refreshSpeechModelItem()
        speechModelUpdates = VoiceCapture.shared.$setup
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.refreshSpeechModelItem() }
        let capture = VoiceCapture.shared
        let phase = capture.phase
        capture.refreshAccessibilityStatus()
        let accessibilityTitle = VoiceCapture.accessibilityMenuTitle(
            enabled: capture.enabled,
            trusted: capture.hasAccessibilityAccess,
            dictate: GlobalShortcutStore.shared.trigger(for: .voiceDictate)?.asModifier,
            scratchpad: GlobalShortcutStore.shared.trigger(for: .voiceScratchpad)?.asModifier
        )
        accessibilityItem?.title = accessibilityTitle ?? ""
        accessibilityItem?.isHidden = accessibilityTitle == nil
        lastDictationItem?.isHidden = !capture.standaloneKeepsHistory
        lastDictationItem?.isEnabled = !needsRecovery

        let scratchItem = voiceItems[0]
        let dictateItem = voiceItems[1]
        let cancelItem = voiceItems[2]

        guard capture.enabled else {
            scratchItem.title = String(localized: "Set Up Voice…")
            scratchItem.isEnabled = true
            scratchItem.isHidden = false
            dictateItem.isHidden = true
            cancelItem.isHidden = true
            return
        }

        scratchItem.isHidden = false
        let isScratchIssue = {
            if case .issue = phase { return capture.activeIntent == .scratchpad }
            return false
        }()
        let isDictateIssue = {
            if case .issue = phase { return capture.activeIntent == .dictate }
            return false
        }()

        scratchItem.title = switch phase {
        case .listening where capture.activeIntent == .scratchpad:
            String(localized: "Finish Voice to Scratchpad")
        case .ready:
            String(localized: "Open Captured Thought")
        case .issue(.permission) where isScratchIssue && capture.needsMicrophoneAccess:
            String(localized: "Open Microphone Settings…")
        case .issue(.persistence) where isScratchIssue:
            String(localized: "Retry Save")
        case .issue where isScratchIssue && capture.canRetryAudio:
            String(localized: "Retry Transcription")
        case .issue where isScratchIssue:
            String(localized: "Try Voice to Scratchpad Again")
        default:
            String(localized: "Voice to Scratchpad", comment: "Voice to Scratchpad is a product name; do not translate")
        }
        scratchItem.isEnabled = switch phase {
        case .idle, .ready, .copied, .inserted, .insertedAndCopied, .copiedFallback, .issue:
            !needsRecovery
        case .listening:
            capture.activeIntent == .scratchpad
        default:
            false
        }

        dictateItem.isHidden = false
        dictateItem.title = switch phase {
        case .listening where capture.activeIntent == .dictate:
            String(localized: "Finish Dictation")
        case .issue(.permission) where isDictateIssue && capture.needsMicrophoneAccess:
            String(localized: "Open Microphone Settings…")
        case .issue where isDictateIssue && capture.canRetryAudio:
            String(localized: "Retry Transcription")
        case .issue where isDictateIssue:
            String(localized: "Try Dictate Again")
        default:
            String(localized: "Dictate", comment: "Dictate is a product name; do not translate")
        }
        dictateItem.isEnabled = switch phase {
        case .idle, .copied, .inserted, .insertedAndCopied, .copiedFallback, .issue:
            true
        case .listening:
            capture.activeIntent == .dictate
        default:
            false
        }

        if capture.isConfirmingCancel {
            cancelItem.title = String(localized: "Confirm Discard Recording")
        } else if capture.holdsUnsavedText {
            cancelItem.title = String(localized: "Discard Capture")
        } else if phase == .copiedFallback {
            cancelItem.title = String(localized: "Dismiss Status")
        } else if case .issue = phase {
            cancelItem.title = capture.canRetryAudio ? String(localized: "Discard Recording") : String(localized: "Dismiss Status")
        } else {
            cancelItem.title = String(localized: "Cancel Recording")
        }
        cancelItem.isHidden = switch phase {
        case .checking, .starting, .listening, .finishing, .transcribing, .waitingForModel, .copiedFallback, .issue:
            false
        default:
            true
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        speechModelUpdates = nil
        KeyboardShortcuts.enable(.toggleScratchpad, .toggleHome)
        GlobalModifierDispatcher.shared.isSuspended = false
    }

    @objc private func voiceToScratchpad() {
        VoiceCapture.shared.activate(intent: .scratchpad)
    }

    @objc private func voiceDictate() {
        VoiceCapture.shared.activate(intent: .dictate)
    }

    @objc private func allowVoiceAccessibility() {
        VoiceCapture.shared.requestAccessibilityForInsertion()
    }

    @objc private func copyLastDictation() {
        Task { await VoiceCapture.shared.copyLastDictation() }
    }

    @objc private func cancelVoiceCapture() {
        VoiceCapture.shared.requestCancel(fromEscape: false)
    }

    @objc private func openScratch() {
        delegate?.menuBarOpenScratch()
    }

    @objc private func openRasc() {
        delegate?.menuBarOpenHome()
    }

    @objc private func exportThoughts() {
        delegate?.menuBarExportThoughts()
    }

    @objc private func newScratch() {
        delegate?.menuBarNewScratch()
    }

    @objc private func openSearch() {
        delegate?.menuBarOpenSearch()
    }

    @objc private func openClipboardHistory() {
        ClipboardPanelController.shared.open()
    }

    @objc private func openSettings() {
        delegate?.menuBarOpenSettings()
    }

    @objc private func checkForUpdates() {
        delegate?.menuBarCheckForUpdates()
    }

    @objc private func sendFeedback() {
        delegate?.menuBarSendFeedback()
    }

    @objc private func quit() {
        delegate?.menuBarQuit()
    }

    @objc private func retryStorageRecovery() {
        delegate?.menuBarRetryStorageRecovery()
    }

    @objc private func showTranscript() {
        delegate?.menuBarMeeting(.showTranscript)
    }

    @objc private func pauseMeeting() {
        delegate?.menuBarMeeting(delegate?.menuBarMeeting.isPaused == true ? .resume : .pause)
    }

    @objc private func toggleMeeting() {
        delegate?.menuBarMeeting(delegate?.menuBarMeeting.isActive == true ? .stop : .start)
    }

    #if DEBUG
    @objc private func resetOnboarding() {
        delegate?.menuBarResetOnboarding()
    }
    #endif
}
