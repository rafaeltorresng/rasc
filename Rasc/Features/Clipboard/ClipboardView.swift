import AppKit
import ImageIO
import SwiftUI

struct ClipboardView: View {
    @ObservedObject var model: ClipboardPanelModel
    @ObservedObject var history: ClipboardHistory
    let perform: (ClipboardKey) -> Void

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteTextSize) private var noteTextSize
    @State private var isFocused = false

    static let listWidth: CGFloat = 320

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 10)
            if history.isDamaged {
                damaged
            } else {
                if history.isPaused { paused }
                if let failure = history.failureMessage, !model.entries.isEmpty {
                    quiet(failure).padding(.bottom, 10)
                }
                if model.entries.isEmpty {
                    quiet(history.failureMessage ?? (model.query.isEmpty ? String(localized: "Nothing copied yet.") : String(localized: "No matching items.")))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 0) {
                        list.frame(width: Self.listWidth)
                        Rectangle().fill(palette.border(for: colorScheme).opacity(0.45)).frame(width: 1)
                        preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas(for: colorScheme))
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clipboard History")
    }

    private var searchField: some View {
        RascTransientInputShell(isFocused: isFocused) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .accessibilityHidden(true)
                RascTransientInputTextField(
                    text: $model.query,
                    isFocused: $isFocused,
                    focusRequest: model.focusRequest,
                    placeholder: String(localized: "Search clipboard history…"),
                    accessibilityLabel: String(localized: "Search clipboard history"),
                    fontSize: noteTextSize.points(15),
                    // The panel reads every command key before the field does.
                    onCommand: { _ in }
                )
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: RascSurfaceLayout.listRowSpacing) {
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                        if index == 0, entry.isPinned {
                            header("Pinned")
                        } else if index > 0, !entry.isPinned, model.entries[index - 1].isPinned {
                            header("Recent")
                        }
                        row(entry, index: index)
                            .id(entry.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .onChange(of: model.selected?.id) { _, id in
                guard let id, let entry = model.selected else { return }
                proxy.scrollTo(id)
                RascAccessibility.announce(entry.title)
            }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(palette.metadataText(for: colorScheme))
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ entry: ClipboardEntry, index: Int) -> some View {
        let isSelected = index == model.selection
        return Button {
            // A second click pastes, as Return does.
            if isSelected {
                perform(.paste)
            } else {
                Task { await model.select(index) }
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol(entry.kind))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .frame(width: 18)
                Text(entry.title)
                    .font(.system(size: noteTextSize.points(13.5)))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .lineLimit(1)
                    .truncationMode(entry.kind == .file || entry.kind == .link ? .middle : .tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if index < 9 {
                    Text(verbatim: "⌘\(index + 1)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .accessibilityHidden(true)
                }
            }
            .rascTransientListRow(isSelected: isSelected, minHeight: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(entry))
        .accessibilityHint(isSelected ? Text("Press Return to paste") : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Copy") { act(.copy, on: index) }
        .accessibilityAction(named: entry.isPinned ? "Unpin" : "Pin") { act(.pin, on: index) }
        .accessibilityAction(named: "Delete") { act(.delete, on: index) }
        .contextMenu {
            Button("Paste") { act(.paste, on: index) }
            Button("Paste as Plain Text") { act(.pastePlain, on: index) }
            Button("Copy") { act(.copy, on: index) }
            Button(entry.isPinned ? "Unpin" : "Pin") { act(.pin, on: index) }
            if [.text, .link, .color].contains(entry.kind) {
                Button("Save as Thought") { act(.save, on: index) }
            }
            Divider()
            Button("Delete", role: .destructive) { act(.delete, on: index) }
        }
    }

    private func act(_ key: ClipboardKey, on index: Int) {
        Task {
            await model.select(index)
            perform(key)
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let entry = model.selected, let content = model.content {
                    previewBody(entry, content)
                        .id(model.contentID)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let entry = model.selected {
                HStack(spacing: 6) {
                    if let icon = appIcon(entry.appBundleID) {
                        Image(nsImage: icon).resizable().frame(width: 14, height: 14).accessibilityHidden(true)
                    }
                    Text(verbatim: [entry.appName, entry.copiedAt.formatted(date: .abbreviated, time: .shortened)]
                        .compactMap { $0 }.joined(separator: " · "))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(palette.metadataText(for: colorScheme))
                .accessibilityElement(children: .combine)
                .padding(.top, 10)
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func previewBody(_ entry: ClipboardEntry, _ content: ClipboardContent) -> some View {
        switch content.kind {
        case .text, .link:
            ScrollView {
                // Enough to recognise it; a huge copy would stall the list.
                Text(verbatim: String(content.text.prefix(10_000)))
                    .font(.system(size: noteTextSize.points(13.5)))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .color:
            VStack(alignment: .leading, spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color(content.text))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.border(for: colorScheme), lineWidth: 1)
                    }
                    .frame(height: 140)
                    .accessibilityHidden(true)
                Text(verbatim: content.text)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(palette.noteText(for: colorScheme))
            }
        case .image:
            ClipboardThumbnail(data: content.image)
                .accessibilityLabel(entry.title)
        case .file:
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(content.fileURLs.prefix(50), id: \.self) { url in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable()
                                .frame(width: 32, height: 32)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: url.lastPathComponent)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.noteText(for: colorScheme))
                                Text(verbatim: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.secondaryText(for: colorScheme))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var paused: some View {
        HStack(spacing: 10) {
            Text("Clipboard History is paused. Rasc is not allowed to read the clipboard.")
                .font(.system(size: 12))
                .foregroundStyle(palette.noteText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Open System Settings") { ClipboardHistory.openPrivacySettings() }
                .buttonStyle(SettingsPillButtonStyle())
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    private var damaged: some View {
        VStack(spacing: 12) {
            quiet(String(localized: "The clipboard history file is damaged. Your thoughts are not affected."))
            Button("Clear Clipboard History") {
                Task {
                    await history.clear()
                    await model.reload(selectingFirst: true)
                }
            }
            .buttonStyle(SettingsPillButtonStyle(tone: .destructive))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let message = model.message {
                Text(verbatim: message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.noteText(for: colorScheme))
            }
            Spacer(minLength: 0)
            // A message takes the hints' place: both do not fit. Nothing selected, nothing for these keys to act on.
            if model.message != nil {
                EmptyView()
            } else if let selected = model.selected, !history.isDamaged {
                RascKeyboardActionHint(shortcut: "↵", title: String(localized: "Paste"))
                RascKeyboardActionHint(shortcut: "⇧↵", title: String(localized: "Plain text"))
                RascKeyboardActionHint(shortcut: "⌘↵", title: String(localized: "Copy"))
                RascKeyboardActionHint(shortcut: "⌘.", title: selected.isPinned ? String(localized: "Unpin") : String(localized: "Pin"))
                if [.text, .link, .color].contains(selected.kind) {
                    RascKeyboardActionHint(shortcut: "⌘S", title: String(localized: "Save as Thought"))
                }
                RascKeyboardActionHint(shortcut: "⌃X", title: String(localized: "Delete"))
            } else {
                RascKeyboardActionHint(shortcut: "esc", title: String(localized: "Close"))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.border(for: colorScheme).opacity(0.45)).frame(height: 1)
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13))
            .foregroundStyle(palette.secondaryText(for: colorScheme))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
    }

    private func symbol(_ kind: ClipboardKind) -> String {
        switch kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .color: "paintpalette"
        case .file: "doc"
        case .image: "photo"
        }
    }

    private func accessibilityLabel(_ entry: ClipboardEntry) -> String {
        var parts = [entry.title]
        if entry.isPinned { parts.append(String(localized: "Pinned")) }
        if let app = entry.appName { parts.append(app) }
        parts.append(HomeNoteTimestampFormatter.format(entry.copiedAt, calendar: .current, now: .now))
        return parts.joined(separator: ", ")
    }

    private func appIcon(_ bundleID: String?) -> NSImage? {
        bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private func color(_ hex: String) -> Color {
        var value: UInt64 = 0
        let digits = hex.dropFirst()
        Scanner(string: String(digits)).scanHexInt64(&value)
        let rgba = digits.count == 8 ? value : value << 8 | 0xFF
        return Color(.sRGB, red: Double(rgba >> 24 & 0xFF) / 255, green: Double(rgba >> 16 & 0xFF) / 255,
                     blue: Double(rgba >> 8 & 0xFF) / 255, opacity: Double(rgba & 0xFF) / 255)
    }
}

/// A small copy of the image, decoded away from the main thread.
private struct ClipboardThumbnail: View {
    let data: Data?
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: CGFloat(image.width) / 2, maxHeight: CGFloat(image.height) / 2)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard let data else { return }
            image = await Task.detached { Self.thumbnail(data) }.value
        }
    }

    nonisolated static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 900,
        ] as CFDictionary)
    }
}
