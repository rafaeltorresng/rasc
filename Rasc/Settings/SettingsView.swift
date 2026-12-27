import RascCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RefineStatusDescription: Equatable, Sendable {
    let headline: String
    let detail: String

    static func make(from availability: RefinementAvailability) -> Self {
        switch availability {
        case .available:
            RefineStatusDescription(
                headline: String(localized: "On-device"),
                detail: String(localized: "Refine runs on-device with Apple Intelligence when you invoke it.")
            )
        case .unavailable(.appleIntelligenceNotEnabled):
            RefineStatusDescription(
                headline: String(localized: "Unavailable"),
                detail: String(localized: "Turn on Apple Intelligence in System Settings to use Refine.")
            )
        case .unavailable(.deviceNotEligible):
            RefineStatusDescription(
                headline: String(localized: "Unavailable"),
                detail: String(localized: "Refine requires a Mac that supports Apple Intelligence.")
            )
        case .unavailable(.modelNotReady):
            RefineStatusDescription(
                headline: String(localized: "Preparing"),
                detail: String(localized: "Apple Intelligence is still getting ready. Try again in a few minutes.")
            )
        case .unavailable(.unsupportedEnvironment):
            RefineStatusDescription(
                headline: String(localized: "macOS 26 required"),
                detail: String(localized: "Refine needs macOS 26 or later. Capture and Keep work without it.")
            )
        case .unavailable(.unknown):
            RefineStatusDescription(
                headline: String(localized: "Unavailable"),
                detail: String(localized: "Refine is currently unavailable on this Mac.")
            )
        }
    }
}

private enum RefineLanguagePickerValue: Hashable {
    case matchNote
    case fixedLocale(String)
}

enum SettingsTab: String, CaseIterable, Hashable {
    case general
    case shortcuts
    case voice
    case refine

    var title: String {
        switch self {
        case .general: String(localized: "General", comment: "Settings tab")
        case .shortcuts: String(localized: "Shortcuts", comment: "Settings tab: keyboard shortcuts")
        case .voice: String(localized: "Voice", comment: "Settings tab and command: speech features")
        case .refine: String(localized: "Refine", comment: "Refine is a product name; do not translate")
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "command"
        case .voice: "waveform"
        case .refine: "pencil.line"
        }
    }
}

struct SettingsView: View {
    private let refinementProvider: any RefinementProvider
    private let loginItemController: LoginItemController
    private let languageSettings: RefineLanguageSettingsStore
    private let themeSettings: AppThemeSettingsStore
    private let supportedLocales: any RefineSupportedLocaleDiscovering
    private let backupDatabase: (@MainActor (URL) async throws -> Void)?

    @ObservedObject private var themeStore: ThemeStore
    @ObservedObject private var voiceCapture: VoiceCapture
    @ObservedObject private var globalShortcuts = GlobalShortcutStore.shared
    @ObservedObject private var internalShortcuts = InternalShortcutStore.shared
    private let updaterState = AppUpdaterState.shared
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(NoteTextSize.preferenceKey) private var noteTextSize: NoteTextSize = .standard

    @State private var selectedTab: SettingsTab
    @State private var scrollTarget: String?
    @Namespace private var tabBarNamespace
    @State private var customDraft: CustomTheme
    @State private var customEditingScheme: ColorScheme?
    @State private var selectedTheme: AppTheme
    @State private var launchAtLogin = false
    @State private var loginItemState = LoginItemState.disabled
    @State private var launchAtLoginError: String?
    @State private var databaseBackupFeedback: String?
    @State private var databaseBackupFailed = false
    @State private var refineStatus = RefineStatusDescription(
        headline: String(localized: "Checking…"),
        detail: String(localized: "Checking Refine availability.")
    )
    @State private var refineAvailability: RefinementAvailability?
    @State private var selectedLanguage: RefineLanguagePickerValue = .matchNote
    @State private var supportedFixedLocales: [RefineFixedLocaleOption] = []
    @State private var languageResolution = RefineLanguagePreferenceResolution(
        stored: .matchNote,
        effectivePolicy: .matchNote,
        isUsingFallback: false,
        unsupportedSavedLocaleIdentifier: nil
    )
    @State private var showStandardShortcuts = false
    @State private var showThirdPartyNotices = false

    init(
        refinementProvider: any RefinementProvider = FoundationModelsRefinementProvider(),
        loginItemController: LoginItemController = LoginItemController(),
        languageSettings: RefineLanguageSettingsStore = RefineLanguageSettingsStore(),
        themeSettings: AppThemeSettingsStore = AppThemeSettingsStore(),
        themeStore: ThemeStore = .shared,
        voiceCapture: VoiceCapture = .shared,
        supportedLocales: any RefineSupportedLocaleDiscovering = RefineSupportedLocales(),
        initialTab: SettingsTab = .general,
        backupDatabase: (@MainActor (URL) async throws -> Void)? = nil
    ) {
        self.refinementProvider = refinementProvider
        self.loginItemController = loginItemController
        self.languageSettings = languageSettings
        self.themeSettings = themeSettings
        _selectedTheme = State(initialValue: themeSettings.load())
        self.themeStore = themeStore
        self.voiceCapture = voiceCapture
        _customDraft = State(initialValue: themeStore.custom)
        self.supportedLocales = supportedLocales
        self.backupDatabase = backupDatabase
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            settingsTabBar
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 12)

            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.45))
                .frame(height: 1)

            Group {
                switch selectedTab {
                case .general:
                    generalTab
                case .shortcuts:
                    shortcutsTab
                case .voice:
                    voiceTab
                case .refine:
                    refineTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(
            minWidth: 500,
            idealWidth: 550,
            maxWidth: 620,
            minHeight: SettingsWindowPresentation.fittedMinimumHeight(
                visibleHeight: NSScreen.main?.visibleFrame.height ?? 680
            )
        )
        .rascWindowSurface()
        .registersSettingsOpenAction()
        .onAppear {
            handlePendingNavigation()
            refreshLaunchAtLoginState()
            refreshLanguageSettings()
            Task { await refreshRefineStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsNavigation.revealNotification)) { _ in
            handlePendingNavigation()
        }
        .task {
            refreshLaunchAtLoginState()
            refreshLanguageSettings()
            await refreshRefineStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            selectMode(themeSettings.load())
            refreshLaunchAtLoginState()
            refreshLanguageSettings()
            voiceCapture.refreshAccessibilityStatus()
            Task { await refreshRefineStatus() }
        }
    }

    private var settingsTabBar: some View {
        HStack(spacing: 3) {
            ForEach(SettingsTab.allCases, id: \.self) { tab in
                let isSelected = (selectedTab == tab)
                SettingsTabButton(
                    tab: tab,
                    isSelected: isSelected,
                    namespace: tabBarNamespace,
                    action: {
                        withAnimation(RascMotion.selection(reduceMotion: reduceMotion)) {
                            selectedTab = tab
                        }
                    }
                )
            }
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.subtleFill(for: colorScheme))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.border(for: colorScheme).opacity(0.45), lineWidth: 1)
                }
        }
    }

    private func settingsPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let page = content()
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    page
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Sections load with the tab, so one exists a turn after the reveal.
            .task(id: scrollTarget) {
                guard let target = scrollTarget else { return }
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                proxy.scrollTo(target, anchor: .top)
                scrollTarget = nil
            }
        }
    }

    // MARK: - General

    private var generalTab: some View {
        settingsPage {
            SettingsSectionCard(
                title: String(localized: "Appearance"),
                footer: themeStore.preset.caption
            ) {
                if themeStore.isCustomized || selectedTheme != .system {
                    Button("Restore Default Theme") {
                        themeStore.reset()
                        customDraft = themeStore.custom
                        selectMode(.system)
                    }
                    .buttonStyle(SettingsHeaderButtonStyle())
                    .help("Restore System appearance and Graphite Paper")
                }
            } content: {
                SettingsRow(
                    title: String(localized: "Mode"),
                    subtitle: String(localized: "Match macOS or lock Light or Dark.")
                ) {
                    RascSegmentedControl(
                        options: AppTheme.allCases,
                        selection: Binding(
                            get: { selectedTheme },
                            set: { selectMode($0) }
                        ),
                        accessibilityLabel: String(localized: "Mode"),
                        title: \.displayName
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: String(localized: "Note Text Size"),
                    subtitle: String(localized: "Applied across Scratchpad, Home, and Quick Search.")
                ) {
                    RascSegmentedControl(
                        options: NoteTextSize.allCases,
                        selection: $noteTextSize,
                        accessibilityLabel: String(localized: "Note Text Size"),
                        title: \.title
                    )
                }

                SettingsRowDivider()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Theme Style")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.noteText(for: colorScheme))

                    HStack(spacing: 10) {
                        ForEach(ThemePreset.allCases) { preset in
                            ThemePresetSwatch(
                                preset: preset,
                                preview: ThemeCatalog.resolve(
                                    preset: preset,
                                    scheme: colorScheme,
                                    custom: themeStore.custom
                                ),
                                isSelected: themeStore.preset == preset
                            ) {
                                themeStore.selectPreset(preset)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Theme Style")

                    if themeStore.preset == .custom {
                        customThemeEditor
                            .padding(12)
                            .background(
                                palette.canvas(for: colorScheme).opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(palette.border(for: colorScheme).opacity(0.45), lineWidth: 1)
                            }
                            .padding(.top, 2)
                    } else {
                        themePreviewCard(
                            for: ThemeCatalog.resolve(
                                preset: themeStore.preset,
                                scheme: colorScheme,
                                custom: themeStore.custom
                            )
                        )
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .id(SettingsNavigation.appearanceID)

            SettingsSectionCard(title: String(localized: "Startup")) {
                SettingsRow(
                    title: String(localized: "Launch at Login"),
                    subtitle: String(localized: "Keep Rasc ready in the background when you sign in.")
                ) {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { updateLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                if loginItemState == .requiresApproval {
                    SettingsRowDivider()
                    HStack(spacing: 12) {
                        Text("Launch at Login needs approval in System Settings.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.secondaryText(for: colorScheme))
                        Spacer(minLength: 8)
                        Button("Open Login Items Settings") {
                            loginItemController.openSystemSettings()
                        }
                        .buttonStyle(SettingsPillButtonStyle())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                if let launchAtLoginError {
                    SettingsRowDivider()
                    Text(launchAtLoginError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.destructiveText(for: colorScheme))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
            .id(SettingsNavigation.startupID)
            .onChange(of: launchAtLoginError) { _, message in
                if let message { RascAccessibility.announce(message) }
            }

            SettingsSectionCard(title: String(localized: "Local Storage")) {
                SettingsRow(
                    title: String(localized: "Database Backup"),
                    subtitle: String(localized: "Save a copy of all your thoughts wherever you choose.")
                ) {
                    Button("Back Up Database…") {
                        backUpDatabase()
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                }

                if let databaseBackupFeedback {
                    SettingsRowDivider()
                    HStack(spacing: 7) {
                        Image(systemName: databaseBackupFailed ? "exclamationmark.triangle" : "checkmark.circle")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(
                                databaseBackupFailed
                                    ? palette.destructiveText(for: colorScheme)
                                    : palette.secondaryText(for: colorScheme)
                            )
                        Text(databaseBackupFeedback)
                            .font(.system(size: 11.5))
                            .foregroundStyle(
                                databaseBackupFailed
                                    ? palette.destructiveText(for: colorScheme)
                                    : palette.secondaryText(for: colorScheme)
                            )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .id(SettingsNavigation.storageID)
            .onChange(of: databaseBackupFeedback) { _, message in
                if let message { RascAccessibility.announce(message) }
            }

            ClipboardSettingsSection()
                .id(SettingsNavigation.clipboardID)

            SettingsSectionCard(title: String(localized: "About & Privacy")) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .frame(width: 22)

                    Text("Your thoughts live on this Mac. Capture works instantly, with or without Refine.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                SettingsRowDivider()

                SettingsRow(
                    title: String(localized: "Updates"),
                    subtitle: appVersionSummary
                ) {
                    HStack(spacing: 8) {
                        if let update = updaterState.availableUpdate {
                            SettingsStatusBadge(
                                text: String(localized: "v\(update.displayVersion) available"),
                                tone: .neutral
                            )
                            Button("Update…") {
                                updaterState.checkForUpdates()
                            }
                            .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                        } else {
                            Button("Check for Updates…") {
                                updaterState.checkForUpdates()
                            }
                            .buttonStyle(SettingsPillButtonStyle())
                        }
                    }
                }

                if updaterState.isConfigured {
                    SettingsRowDivider()

                    SettingsRow(
                        title: String(localized: "Check for updates automatically"),
                        subtitle: String(localized: "Download update info silently in the background.")
                    ) {
                        Toggle(
                            "Check for updates automatically",
                            isOn: Binding(
                                get: { updaterState.automaticallyChecksForUpdates },
                                set: { updaterState.setAutomaticallyChecksForUpdates($0) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityHint("Automatically check for app updates in the background.")
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    title: String(localized: "Welcome Guide"),
                    subtitle: String(localized: "Replay the interactive setup and capture walkthrough.")
                ) {
                    Button("Welcome Guide…") {
                        NotificationCenter.default.post(name: OnboardingCoordinator.replayNotification, object: nil)
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                }

                SettingsRowDivider()

                SettingsRow(
                    title: String(localized: "Source Code"),
                    subtitle: String(localized: "Inspect the open-source Rasc repository.")
                ) {
                    Link(destination: URL(string: "https://github.com/rafaeltorresng/rasc")!) {
                        HStack(spacing: 4) {
                            Text("Source on GitHub")
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 10, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                }

                SettingsRowDivider()

                SettingsRow(
                    title: String(localized: "Licenses & Notices"),
                    subtitle: String(localized: "Apache License 2.0 and third-party attributions.")
                ) {
                    Button("View Notices…") {
                        showThirdPartyNotices = true
                    }
                    .buttonStyle(SettingsPillButtonStyle())
                }
            }
        }
        .sheet(isPresented: $showThirdPartyNotices) {
            ThirdPartyNoticesSheet()
        }
    }

    private var appVersionSummary: String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.2.2"
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
        return build.isEmpty ? String(localized: "Version \(short)") : String(localized: "Version \(short) (\(build))")
    }

    // MARK: - Shortcuts

    private var shortcutsTab: some View {
        settingsPage {
            SettingsSectionCard(
                title: String(localized: "Global"),
                footer: String(localized: "Works anywhere on your Mac. Click a field and press a key shortcut or tap a single modifier key (⌥, ⌃, ⇧, or ⌘).")
            ) {
                EmptyView()
            } content: {
                UnifiedShortcutRow(action: .toggleScratchpad)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8.5)

                SettingsRowDivider()

                UnifiedShortcutRow(action: .toggleHome)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8.5)

                if VoiceCapture.isSupported {
                    SettingsRowDivider()

                    UnifiedShortcutRow(action: .voiceScratchpad, showsRestoreDefault: false)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)

                    SettingsRowDivider()

                    UnifiedShortcutRow(action: .voiceDictate, showsRestoreDefault: false)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)

                    if !voiceCapture.enabled &&
                        (globalShortcuts.trigger(for: .voiceScratchpad) != nil ||
                         globalShortcuts.trigger(for: .voiceDictate) != nil) {
                        SettingsRowDivider()
                        HStack(spacing: 10) {
                            Text("Voice shortcuts stay inactive while Voice is turned off.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.secondaryText(for: colorScheme))
                            Spacer(minLength: 8)
                            Button("Open Voice Tab") {
                                selectedTab = .voice
                            }
                            .buttonStyle(SettingsPillButtonStyle())
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }

                if anyGlobalShortcutUsesModifier && !voiceCapture.hasAccessibilityAccess {
                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Accessibility access required for single-modifier triggers outside Rasc.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.secondaryText(for: colorScheme))
                        HStack(spacing: 8) {
                            Button("Allow Rasc…") {
                                voiceCapture.requestAccessibilityForInsertion()
                            }
                            .buttonStyle(SettingsPillButtonStyle(tone: .prominent))

                            Button("Open System Settings…") {
                                voiceCapture.openAccessibilitySettings()
                            }
                            .buttonStyle(SettingsPillButtonStyle())
                        }
                        if voiceCapture.accessibilitySetupGuidance {
                            Text(voiceCapture.accessibilitySetupInstructions)
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.secondaryText(for: colorScheme))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("Accessibility setup: \(voiceCapture.accessibilitySetupInstructions)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .onAppear { voiceCapture.beginAccessibilityTrustWatch() }
                    .onDisappear { voiceCapture.stopAccessibilityTrustWatch() }
                    .onChange(of: voiceCapture.accessibilitySetupGuidance) { _, shown in
                        if shown {
                            RascAccessibility.announce(voiceCapture.accessibilitySetupInstructions)
                        }
                    }
                }
            }
            .id(SettingsNavigation.keyboardShortcutsID)

            SettingsSectionCard(
                title: String(localized: "Inside Rasc"),
                footer: String(localized: "Esc, ⌘W, ⌘,, ⌘Q, ⌘H, ⌘M, and editing shortcuts are reserved by macOS.")
            ) {
                Button("Restore Defaults") {
                    InternalShortcutStore.shared.restoreDefaults()
                }
                .buttonStyle(SettingsHeaderButtonStyle())
                .disabled(!hasCustomizedInternalShortcuts)
                .opacity(hasCustomizedInternalShortcuts ? 1 : 0.48)
                .accessibilityLabel("Restore inside shortcuts")
            } content: {
                ForEach(Array(InternalCommand.allCases.enumerated()), id: \.element.id) { index, command in
                    InternalShortcutEditor(command: command)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7.5)

                    if index < InternalCommand.allCases.count - 1 {
                        SettingsRowDivider()
                    }
                }

                SettingsRowDivider()

                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(RascMotion.micro(reduceMotion: reduceMotion)) {
                            showStandardShortcuts.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.metadataText(for: colorScheme))
                                .rotationEffect(.degrees(showStandardShortcuts ? 90 : 0))
                                .frame(width: 12)

                            Text("System & Navigation Shortcuts")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.noteText(for: colorScheme))

                            Spacer(minLength: 8)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("System & Navigation Shortcuts")
                    .accessibilityValue(showStandardShortcuts ? "Expanded" : "Collapsed")

                    if showStandardShortcuts {
                        ForEach(RascShortcutCatalog.insideRasc.filter { entry in
                            !["new-scratch", "refine", "keep", "search-thoughts", "command-palette"].contains(entry.id)
                        }) { entry in
                            SettingsRowDivider()
                            insideRascShortcutRow(entry)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                    }
                }
            }
        }
    }

    private var hasCustomizedInternalShortcuts: Bool {
        InternalCommand.allCases.contains { internalShortcuts.shortcut(for: $0) != $0.defaultShortcut }
    }

    private var anyGlobalShortcutUsesModifier: Bool {
        GlobalShortcutAction.allCases.contains { action in
            globalShortcuts.trigger(for: action)?.needsAccessibilityPermission == true
        }
    }

    // MARK: - Voice

    private var voiceTab: some View {
        settingsPage {
            VoiceCaptureSettings(capture: voiceCapture)
        }
        .id(SettingsNavigation.voiceCaptureID)
    }

    // MARK: - Refine

    private var refineTab: some View {
        settingsPage {
            SettingsSectionCard(title: String(localized: "Apple Intelligence")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("On-Device Status")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.noteText(for: colorScheme))
                            Text(refineStatus.detail)
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.secondaryText(for: colorScheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 12)

                        SettingsStatusBadge(
                            text: refineStatus.headline,
                            tone: refineStatusTone
                        )
                    }

                    if case .unavailable(.appleIntelligenceNotEnabled) = refineAvailability {
                        Button("Open System Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Siri") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(SettingsPillButtonStyle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .accessibilityElement(children: .contain)
            }

            SettingsSectionCard(
                title: String(localized: "Output Language"),
                footer: languageHelpText
            ) {
                EmptyView()
            } content: {
                SettingsRow(
                    title: String(localized: "Language"),
                    subtitle: String(localized: "Choose whether Refine matches each note or translates into one language.")
                ) {
                    Picker("Language", selection: $selectedLanguage) {
                        Text("Match note language").tag(RefineLanguagePickerValue.matchNote)
                        ForEach(supportedFixedLocales) { option in
                            Text(option.displayName).tag(RefineLanguagePickerValue.fixedLocale(option.localeIdentifier))
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 260, alignment: .trailing)
                    .onChange(of: selectedLanguage) { _, value in
                        persistLanguageSelection(value)
                    }
                }

                if languageResolution.isUsingFallback,
                   let unsupported = languageResolution.unsupportedSavedLocaleIdentifier {
                    SettingsRowDivider()
                    Text("Saved language \(unsupported) is unavailable on this Mac. Refine is using Match note language until you choose another option.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private var refineStatusTone: SettingsStatusBadge.Tone {
        switch refineAvailability {
        case .available:
            .positive
        case .none, .unavailable:
            .neutral
        }
    }

    // MARK: - Helpers

    private func handlePendingNavigation() {
        guard let target = SettingsNavigation.consumeRevealRequest() else { return }
        switch target {
        case SettingsNavigation.keyboardShortcutsID:
            selectedTab = .shortcuts
        case SettingsNavigation.voiceCaptureID:
            selectedTab = .voice
        case SettingsNavigation.customWordsID:
            selectedTab = .voice
            scrollTarget = target
        case SettingsNavigation.appearanceID, SettingsNavigation.startupID, SettingsNavigation.storageID,
             SettingsNavigation.clipboardID:
            selectedTab = .general
            scrollTarget = target
        default:
            break
        }
    }

    private func selectMode(_ theme: AppTheme) {
        guard theme != selectedTheme else { return }
        selectedTheme = theme
        customEditingScheme = nil
        themeSettings.save(theme)
        AppThemeApplicator.apply(theme)
    }

    private var customThemeEditor: some View {
        let scheme = customEditingScheme ?? colorScheme
        let otherScheme: ColorScheme = scheme == .dark ? .light : .dark
        let preview = customDraft[scheme].palette(for: scheme)
        let issue = customDraft[scheme].issue(for: scheme) ?? customDraft[otherScheme].issue(for: otherScheme)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                RascSegmentedControl(
                    options: [ColorScheme.light, ColorScheme.dark],
                    selection: Binding(
                        get: { customEditingScheme ?? colorScheme },
                        set: { customEditingScheme = $0 }
                    ),
                    accessibilityLabel: String(localized: "Custom Palette Appearance"),
                    title: { $0 == .dark ? String(localized: "Dark", comment: "Appearance") : String(localized: "Light", comment: "Appearance") }
                )

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    Image(systemName: issue == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                    Text(issue ?? String(localized: "Contrast checked"))
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(issue == nil
                    ? palette.metadataText(for: colorScheme)
                    : palette.destructiveText(for: colorScheme))
                .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 16) {
                RascSwatchPicker(
                    title: String(localized: "Background"),
                    swatches: CustomThemeSwatch.backgroundSwatches(for: scheme),
                    selection: themeColorBinding(for: scheme, \.background),
                    customHelp: String(localized: "Choose any custom background color"),
                    customLabel: String(localized: "Custom background color")
                )

                RascSwatchPicker(
                    title: String(localized: "Note Text"),
                    swatches: CustomThemeSwatch.noteTextSwatches(for: scheme),
                    selection: themeColorBinding(for: scheme, \.noteText),
                    customHelp: String(localized: "Choose any custom note text color"),
                    customLabel: String(localized: "Custom note text color")
                )
            }
            .id(scheme)
            .onChange(of: scheme) {
                if NSColorPanel.sharedColorPanelExists {
                    NSColorPanel.shared.close()
                }
            }

            themePreviewCard(for: preview)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Reset Palette") {
                    customDraft = .standard
                    themeStore.applyCustomPalette(customDraft)
                }
                .buttonStyle(SettingsPillButtonStyle())
                .disabled(customDraft == .standard && themeStore.custom == .standard)
                .help("Restore both the Light and Dark palettes")

                Button("Apply") {
                    themeStore.applyCustomPalette(customDraft)
                }
                .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                .disabled(issue != nil || customDraft == themeStore.custom)
                .accessibilityLabel("Apply Custom Palette")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func themePreviewCard(for preview: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("An unfinished thought")
                .font(.system(size: noteTextSize.points(RascSurfaceMetrics.noteFontSize), weight: .medium))
            Text("A little room to think.")
                .font(.system(size: noteTextSize.points(12.5)))
                .opacity(0.82)
        }
        .foregroundStyle(preview.noteText.map { Color(nsColor: $0) } ?? .primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .background(Color(nsColor: preview.canvas), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color(nsColor: preview.border), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Palette preview")
        .accessibilityValue("An unfinished thought. A little room to think.")
    }

    private func themeColorBinding(for scheme: ColorScheme, _ role: WritableKeyPath<CustomThemeColors, ThemeColor>) -> Binding<ThemeColor> {
        Binding(
            get: { customDraft[scheme][keyPath: role] },
            set: { customDraft[scheme][keyPath: role] = $0 }
        )
    }

    private func insideRascShortcutRow(_ entry: RascShortcutEntry) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(entry.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                if let detail = entry.detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            Text(entry.shortcut)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.secondaryText(for: colorScheme))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.subtleFill(for: colorScheme))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(palette.border(for: colorScheme).opacity(0.45), lineWidth: 1)
                        }
                }
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(entry.title), \(entry.shortcut)"))
        .accessibilityHint(entry.detail.map { String(localized: "\($0). Not customizable.") } ?? String(localized: "Not customizable."))
    }

    private var languageHelpText: String {
        switch selectedLanguage {
        case .matchNote:
            String(localized: "Match note language keeps each note in its original language.")
        case .fixedLocale:
            String(localized: "Refine outputs in the selected language. Protected identifiers, URLs, and technical literals stay unchanged.")
        }
    }

    private func updateLaunchAtLogin(_ isEnabled: Bool) {
        do {
            try loginItemController.setEnabled(isEnabled)
            launchAtLoginError = nil
            refreshLaunchAtLoginState()
        } catch {
            refreshLaunchAtLoginState()
            launchAtLoginError = isEnabled
                ? String(localized: "Couldn't enable Launch at Login. Check System Settings and try again.")
                : String(localized: "Couldn't disable Launch at Login. Try again in System Settings.")
        }
    }

    private static let backupFilenameDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private func backUpDatabase() {
        let panel = NSSavePanel()
        panel.title = String(localized: "Back Up Rasc Notes")
        panel.prompt = String(localized: "Save Backup")
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "sqlite") ?? .data]
        panel.nameFieldStringValue = "Rasc-Backup-\(Self.backupFilenameDateFormatter.string(from: Date())).sqlite"

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            guard let performBackup = backupDatabase ?? DatabaseBackupBridge.shared.backupHandler else {
                databaseBackupFailed = true
                databaseBackupFeedback = String(localized: "Local storage is unavailable.")
                return
            }
            Task { @MainActor in
                do {
                    try await performBackup(url)
                    databaseBackupFailed = false
                    databaseBackupFeedback = String(localized: "Backup saved to \(url.lastPathComponent).")
                } catch {
                    databaseBackupFailed = true
                    databaseBackupFeedback = String(localized: "Couldn't create backup. Your existing notes were not changed.")
                }
            }
        }

        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            panel.begin(completionHandler: handler)
        }
    }

    private func refreshLaunchAtLoginState() {
        loginItemState = loginItemController.state()
        launchAtLogin = loginItemState.isEnabled
    }

    private func refreshLanguageSettings() {
        supportedFixedLocales = supportedLocales.supportedFixedLocaleOptions()
        languageResolution = languageSettings.resolveEffectivePreference()
        selectedLanguage = languageResolution.isUsingFallback
            ? .matchNote
            : pickerValue(for: languageResolution.stored)
    }

    private func persistLanguageSelection(_ value: RefineLanguagePickerValue) {
        switch value {
        case .matchNote:
            languageSettings.save(.matchNote)
        case let .fixedLocale(identifier):
            languageSettings.save(.fixedLocale(identifier: identifier))
        }
        languageResolution = languageSettings.resolveEffectivePreference()
    }

    private func pickerValue(for stored: RefineLanguageSettingsStore.StoredPreference) -> RefineLanguagePickerValue {
        switch stored {
        case .matchNote:
            .matchNote
        case let .fixedLocale(identifier):
            .fixedLocale(identifier)
        }
    }

    private func refreshRefineStatus() async {
        let availability = await refinementProvider.availability(
            for: RefinementRequest(
                snapshot: NoteSnapshot(
                    noteID: UUID(),
                    revision: 0,
                    text: "status check"
                )
            )
        )
        refineAvailability = availability
        refineStatus = RefineStatusDescription.make(from: availability)
    }
}

@MainActor
private final class InternalShortcutRecorderModel: ObservableObject {
    @Published private(set) var isRecording = false
    @Published var errorMessage: String?

    private static weak var activeRecorder: InternalShortcutRecorderModel?

    private let command: InternalCommand
    private let store: InternalShortcutStore
    private nonisolated(unsafe) var didBeginSuspension = false
    private nonisolated(unsafe) var monitor: Any?
    private nonisolated(unsafe) var resignObserver: (any NSObjectProtocol)?
    private weak var anchorView: NSView?

    init(command: InternalCommand, store: InternalShortcutStore = .shared) {
        self.command = command
        self.store = store
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if didBeginSuspension {
            Task { @MainActor in
                GlobalShortcutRecordingSuspension.end()
            }
        }
    }

    func attachAnchor(_ view: NSView) {
        anchorView = view
    }

    func toggle() {
        if isRecording {
            cancel()
        } else {
            begin()
        }
    }

    func begin() {
        if let active = Self.activeRecorder, active !== self {
            active.cancel()
        }
        endMonitor()
        Self.activeRecorder = self
        errorMessage = nil
        isRecording = true
        GlobalShortcutRecordingSuspension.begin()
        didBeginSuspension = true

        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            let consume = MainActor.assumeIsolated {
                self?.processEvent(event) ?? false
            }
            return consume ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancel()
            }
        }
    }

    func cancel() {
        endMonitor()
        isRecording = false
    }

    private func processEvent(_ event: NSEvent) -> Bool {
        guard isRecording else { return false }
        switch event.type {
        case .keyDown:
            if event.keyCode == 53,
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                errorMessage = nil
                cancel()
                return true
            }
            guard let shortcut = InternalShortcut(event: event) else {
                errorMessage = String(localized: "Use a key with ⌘, ⌥, or ⌃.")
                cancel()
                return true
            }
            errorMessage = store.assign(shortcut, to: command)
            cancel()
            return true
        case .leftMouseDown, .rightMouseDown:
            if let anchorView, event.window === anchorView.window {
                let point = anchorView.convert(event.locationInWindow, from: nil)
                if anchorView.bounds.contains(point) {
                    return false
                }
            }
            cancel()
            return false
        default:
            return false
        }
    }

    private func endMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        if Self.activeRecorder === self {
            Self.activeRecorder = nil
            didBeginSuspension = false
            GlobalShortcutRecordingSuspension.end()
        } else if didBeginSuspension {
            didBeginSuspension = false
            GlobalShortcutRecordingSuspension.end()
        }
    }
}

private struct InternalShortcutEditor: View {
    let command: InternalCommand

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var store = InternalShortcutStore.shared
    @StateObject private var model: InternalShortcutRecorderModel
    @State private var isHovered = false

    init(command: InternalCommand) {
        self.command = command
        _model = StateObject(wrappedValue: InternalShortcutRecorderModel(command: command))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                Text(command.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))

                Spacer(minLength: 12)

                Button {
                    model.toggle()
                } label: {
                    Text(model.isRecording ? String(localized: "Type shortcut…") : store.displayString(for: command))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .frame(minWidth: model.isRecording ? 116 : 84)
                        .background {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isHovered && !model.isRecording
                                    ? palette.selectionFill(for: colorScheme)
                                    : palette.subtleFill(for: colorScheme))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(
                                            model.isRecording
                                                ? palette.focus(for: colorScheme)
                                                : palette.border(for: colorScheme).opacity(colorScheme == .dark ? 0.9 : 0.7),
                                            lineWidth: model.isRecording ? 1.5 : 1
                                        )
                                }
                        }
                }
                .buttonStyle(.plain)
                .background(InternalRecorderAnchorView { view in
                    model.attachAnchor(view)
                })
                .onHover { isHovered = $0 }
                .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
                .accessibilityLabel("\(command.title) shortcut")
                .accessibilityValue(model.isRecording ? String(localized: "Recording", comment: "The field is listening for a shortcut") : store.displayString(for: command))
                .accessibilityHint(model.isRecording ? "Type the new shortcut, or Escape to cancel" : "Activate to record a new shortcut")
            }

            if let message = model.errorMessage {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.destructiveText(for: colorScheme))
            }
        }
        .onDisappear {
            model.cancel()
        }
    }
}

private struct InternalRecorderAnchorView: NSViewRepresentable {
    let onAttach: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            onAttach(view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        onAttach(nsView)
    }
}

/// Miniature swatch of the theme in the current native appearance.
private struct ThemePresetSwatch: View {
    let preset: ThemePreset
    let preview: ThemePalette
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var environmentScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(nsColor: preview.canvas))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color(nsColor: preview.border), lineWidth: 1)
                        }

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: preview.raisedFill))
                        .frame(width: 40, height: 26)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color(nsColor: preview.border).opacity(0.65), lineWidth: 0.75)
                        }
                        .overlay {
                            VStack(spacing: 3.5) {
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(Color(nsColor: preview.noteText ?? preview.secondaryText))
                                    .frame(width: 22, height: 2.5)
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(Color(nsColor: preview.metadataText))
                                    .frame(width: 15, height: 2.5)
                            }
                        }
                }
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                palette.actionPrimaryFill(for: environmentScheme).opacity(0.85),
                                lineWidth: contrast == .increased ? 2.5 : 2
                            )
                            .padding(-3)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                palette.border(for: environmentScheme),
                                lineWidth: 1
                            )
                            .padding(-2)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 48)

                Text(preset.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? palette.noteText(for: environmentScheme)
                            : palette.secondaryText(for: environmentScheme)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityLabel("\(preset.displayName) theme")
        .accessibilityHint(preset.caption)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .help(preset.caption)
    }
}

// MARK: - Shared Settings Components

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 11.5, weight: .medium))
                Text(tab.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(
                isSelected || isHovered
                    ? palette.noteText(for: colorScheme)
                    : palette.secondaryText(for: colorScheme)
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.homeCardFill(for: colorScheme))
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07),
                            radius: 2.5,
                            y: 1
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    palette.border(for: colorScheme).opacity(
                                        contrast == .increased ? 0.9 : (colorScheme == .dark ? 0.6 : 0.4)
                                    ),
                                    lineWidth: 1
                                )
                        }
                        .matchedGeometryEffect(id: "settingsTabPill", in: namespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.subtleFill(for: colorScheme))
                }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(palette.focus(for: colorScheme).opacity(0.85), lineWidth: 1.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct RascSegmentedControl<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let accessibilityLabel: String
    let title: (Option) -> String

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace
    @State private var hoveredOption: Option?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option
                let isHovered = hoveredOption == option
                Button {
                    withAnimation(RascMotion.selection(reduceMotion: reduceMotion)) {
                        selection = option
                    }
                } label: {
                    Text(title(option))
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(
                            isSelected || isHovered
                                ? palette.noteText(for: colorScheme)
                                : palette.secondaryText(for: colorScheme)
                        )
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.homeCardFill(for: colorScheme))
                                    .shadow(
                                        color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.06),
                                        radius: 2,
                                        y: 1
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                palette.border(for: colorScheme).opacity(
                                                    contrast == .increased ? 0.85 : (colorScheme == .dark ? 0.55 : 0.35)
                                                ),
                                                lineWidth: 1
                                            )
                                    }
                                    .matchedGeometryEffect(id: "segmentPill", in: pillNamespace)
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.subtleFill(for: colorScheme))
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredOption = hovering ? option : (hoveredOption == option ? nil : hoveredOption)
                }
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(2.5)
        .fixedSize(horizontal: true, vertical: false)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.subtleFill(for: colorScheme))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.border(for: colorScheme).opacity(0.45), lineWidth: 1)
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

struct SettingsSectionCard<HeaderAccessory: View, Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var headerAccessory: () -> HeaderAccessory
    @ViewBuilder var content: () -> Content

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.65)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                headerAccessory()
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(palette.raisedFill(for: colorScheme))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                palette.border(for: colorScheme).opacity(colorScheme == .dark ? 0.52 : 0.65),
                                lineWidth: 1
                            )
                    }
            }

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11.5))
                    .lineSpacing(1.5)
                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

extension SettingsSectionCard where HeaderAccessory == EmptyView {
    init(title: String, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(
            title: title,
            footer: footer,
            headerAccessory: { EmptyView() },
            content: content
        )
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var control: () -> Control

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct SettingsRowDivider: View {
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(palette.border(for: colorScheme).opacity(colorScheme == .dark ? 0.36 : 0.48))
            .frame(height: 1)
            .padding(.leading, 14)
    }
}

struct SettingsStatusBadge: View {
    enum Tone {
        case positive
        case neutral
    }

    let text: String
    var tone: Tone = .neutral

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            if tone == .positive {
                RascInkGlyph(kind: .check, ink: palette.noteText(for: colorScheme), size: 10)
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(palette.metadataText(for: colorScheme))
                    .frame(width: 5.5, height: 5.5)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.noteText(for: colorScheme))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(palette.subtleFill(for: colorScheme), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(palette.border(for: colorScheme).opacity(0.55), lineWidth: 1)
        }
    }
}

struct SettingsPillButtonStyle: ButtonStyle {
    enum Tone {
        case standard
        case prominent
        case destructive
    }

    var tone: Tone = .standard

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: tone == .prominent ? .semibold : .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(backgroundFill(isPressed: configuration.isPressed))
            }
            .overlay {
                if tone != .prominent || !isEnabled {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                }
            }
            .opacity(isEnabled || tone == .prominent ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }

    private var foregroundColor: Color {
        switch tone {
        case .prominent:
            isEnabled
                ? palette.actionPrimaryLabel(for: colorScheme)
                : palette.tertiaryText(for: colorScheme)
        case .destructive:
            palette.destructiveText(for: colorScheme)
        case .standard:
            palette.noteText(for: colorScheme)
        }
    }

    private func backgroundFill(isPressed: Bool) -> Color {
        switch tone {
        case .prominent:
            isEnabled
                ? palette.actionPrimaryFill(for: colorScheme).opacity(isPressed || isHovered ? 0.88 : 1.0)
                : palette.subtleFill(for: colorScheme)
        case .destructive:
            palette.destructiveText(for: colorScheme).opacity(isPressed || isHovered ? 0.14 : 0.08)
        case .standard:
            isPressed || isHovered
                ? palette.selectionFill(for: colorScheme)
                : palette.homeCardFill(for: colorScheme)
        }
    }

    private var borderColor: Color {
        switch tone {
        case .destructive:
            palette.destructiveText(for: colorScheme).opacity(0.25)
        case .prominent:
            palette.border(for: colorScheme).opacity(0.35)
        case .standard:
            palette.border(for: colorScheme).opacity(0.55)
        }
    }
}

struct SettingsHeaderButtonStyle: ButtonStyle {
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(
                isHovered || configuration.isPressed
                    ? palette.noteText(for: colorScheme)
                    : palette.secondaryText(for: colorScheme)
            )
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background {
                if isHovered || configuration.isPressed {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(palette.subtleFill(for: colorScheme))
                }
            }
            .animation(RascMotion.micro(reduceMotion: reduceMotion), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

enum RascLegalNotices {
    static func loadThirdPartyNotices(in bundle: Bundle = .main) -> String {
        if let url = bundle.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
           let contents = try? String(contentsOf: url, encoding: .utf8),
           !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return contents
        }
        return """
        Rasc is licensed under the Apache License, Version 2.0.
        Copyright 2026 Rafael Torres.

        The Rasc name and Twin Fish brand assets remain reserved under TRADEMARKS.md.
        Full third-party license notices are packaged in Rasc.app/Contents/Resources/ThirdPartyNotices.txt
        and available at https://github.com/rafaeltorresng/rasc.
        """
    }
}

private struct ThirdPartyNoticesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private let noticesText = RascLegalNotices.loadThirdPartyNotices()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Licenses & Third-Party Notices")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.noteText(for: colorScheme))
                    Text("Apache License 2.0 · Rasc name & Twin Fish mark reserved")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                }
                Spacer(minLength: 8)
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(SettingsPillButtonStyle(tone: .prominent))
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.45))
                .frame(height: 1)

            ScrollView {
                Text(noticesText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
        }
        .frame(width: 560, height: 420)
        .rascWindowSurface()
    }
}
