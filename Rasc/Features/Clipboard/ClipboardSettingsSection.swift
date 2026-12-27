import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsSection: View {
    @ObservedObject var history: ClipboardHistory = .shared

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var isConfirmingOff = false
    @State private var isConfirmingClear = false

    var body: some View {
        SettingsSectionCard(
            title: String(localized: "Clipboard History"),
            footer: String(localized: "Rasc saves what you copy on this Mac so you can find it again. Nothing is sent anywhere. It is not encrypted. Items marked private by password managers are skipped, but some secrets may still be saved.")
        ) {
            SettingsRow(title: String(localized: "Clipboard History")) {
                Toggle("Clipboard History", isOn: Binding(
                    get: { history.isEnabled },
                    set: { on in
                        if !on, history.hasSavedFile {
                            isConfirmingOff = true
                        } else {
                            Task { await history.setEnabled(on) }
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            .confirmationDialog("Also delete the saved clipboard history?", isPresented: $isConfirmingOff) {
                Button("Delete", role: .destructive) {
                    Task { await history.setEnabled(false, deletingSaved: true) }
                }
                Button(String(localized: "clipboard.keepFile", defaultValue: "Keep", comment: "Verb: keep the saved clipboard history file instead of deleting it. Not the Keep feature")) {
                    Task { await history.setEnabled(false) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("If you keep it, it is there when you turn Clipboard History on again.")
            }

            if history.isEnabled {
                if history.isPaused {
                    SettingsRowDivider()
                    SettingsRow(title: String(localized: "Clipboard History is paused. Rasc is not allowed to read the clipboard.")) {
                        Button("Open System Settings") { ClipboardHistory.openPrivacySettings() }
                            .buttonStyle(SettingsPillButtonStyle())
                    }
                }
                if history.isDamaged {
                    SettingsRowDivider()
                    SettingsRow(title: String(localized: "The clipboard history file is damaged. Your thoughts are not affected.")) {
                        EmptyView()
                    }
                }
                SettingsRowDivider()
                UnifiedShortcutRow(action: .clipboardHistory, showsRestoreDefault: false)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                SettingsRowDivider()
                SettingsRow(title: String(localized: "Keep for", comment: "How long clipboard items are saved, followed by a number of days. Not the Keep feature"), subtitle: String(localized: "Pinned items stay.")) {
                    Picker(String(localized: "Keep for", comment: "How long clipboard items are saved, followed by a number of days. Not the Keep feature"), selection: Binding(
                        get: { history.days },
                        set: { days in Task { await history.setDays(days) } }
                    )) {
                        ForEach(ClipboardHistory.dayChoices, id: \.self) { days in
                            Text(String(localized: "\(days) days")).tag(days)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRowDivider()
                ignoredApps
            }
            if let failure = history.failureMessage {
                SettingsRowDivider()
                SettingsRow(title: failure) { EmptyView() }
            }
            if history.canClear {
                SettingsRowDivider()
                SettingsRow(title: String(localized: "Saved Items")) {
                    Button("Clear…") { isConfirmingClear = true }
                        .buttonStyle(SettingsPillButtonStyle(tone: .destructive))
                        .accessibilityLabel("Clear clipboard history")
                }
                .confirmationDialog(
                    "Clear clipboard history? This cannot be undone. Pinned items are removed too.",
                    isPresented: $isConfirmingClear
                ) {
                    Button("Clear", role: .destructive) { Task { await history.clear() } }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
        .onAppear { if history.isEnabled { history.refreshAccess() } }
    }

    @ViewBuilder
    private var ignoredApps: some View {
        SettingsRow(
            title: String(localized: "Ignored Apps"),
            subtitle: String(localized: "Nothing copied while one of these is in front is saved. Password managers are always ignored.")
        ) {
            Button("Add App…") { addApps() }
                .buttonStyle(SettingsPillButtonStyle())
        }
        ForEach(history.ignoredApps, id: \.self) { bundleID in
            HStack {
                Text(verbatim: name(of: bundleID))
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                Spacer()
                Button("Remove") {
                    history.setIgnoredApps(history.ignoredApps.filter { $0 != bundleID })
                }
                .buttonStyle(SettingsHeaderButtonStyle())
                .accessibilityLabel(String(localized: "Stop ignoring \(name(of: bundleID))"))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    private func name(of bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Ignore")
        guard panel.runModal() == .OK else { return }
        let added = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        history.setIgnoredApps(history.ignoredApps + added.filter { !history.ignoredApps.contains($0) })
    }
}
