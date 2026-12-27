import RascCore
import SwiftUI

struct CommandPaletteView: View {
    @Bindable var session: ScratchpadSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.noteTextSize) private var noteTextSize
    @State private var isFocused = false
    @State private var globalShortcutRevision = 0
    let onExecute: (PaletteCommand) -> Void

    var body: some View {
        let _ = globalShortcutRevision
        VStack(spacing: 0) {
            paletteHeader

            ScrollViewReader { proxy in
                ScrollView {
                    commandList
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onChange(of: session.selectedCommandIndex) { _, _ in
                    if let selected = session.selectedCommand() {
                        proxy.scrollTo(selected.id, anchor: .center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGlobalShortcutChange {
            globalShortcutRevision += 1
            session.refreshCommandsForShortcutChange()
        }
        .onExitCommand {
            _ = session.handleEscape()
        }
        .onKeyPress(.upArrow, phases: .down) { _ in
            guard !isFocused else { return .ignored }
            handlePaletteCommand(.moveUp)
            return .handled
        }
        .onKeyPress(.downArrow, phases: .down) { _ in
            guard !isFocused else { return .ignored }
            handlePaletteCommand(.moveDown)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { _ in
            guard !isFocused else { return .ignored }
            handlePaletteCommand(.execute)
            return .handled
        }
        .onChange(of: session.selectedCommandIndex) { _, _ in
            if let command = session.selectedCommand() {
                RascAccessibility.announce(title(for: command))
            }
        }
        .onChange(of: session.commandPaletteQuery) { _, _ in
            if session.paletteHasNoMatches {
                RascAccessibility.announce(String(localized: "No matching commands. \(session.selectedCommand().map(title) ?? "")"))
            } else if let command = session.selectedCommand() {
                RascAccessibility.announce(title(for: command))
            }
        }
        .onChange(of: session.destructiveConfirmationRequested) { _, requested in
            if requested {
                RascAccessibility.announce(String(localized: "Press Return again to discard this thought, or Escape to cancel"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command palette")
    }

    private var paletteHeader: some View {
        RascSurfaceInputHeader {
            RascTransientInputShell(isFocused: isFocused) {
                HStack(spacing: 8) {
                    Image(systemName: "command")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .accessibilityHidden(true)

                    RascTransientInputTextField(
                        text: $session.commandPaletteQuery,
                        isFocused: $isFocused,
                        focusRequest: session.commandPaletteKeyFocusRequest,
                        placeholder: String(localized: "Type a command…"),
                        accessibilityLabel: String(localized: "Commands"),
                        fontSize: noteTextSize.points(15),
                        onCommand: handlePaletteCommand
                    )
                    if !session.commandPaletteQuery.isEmpty {
                        RascClearInputButton(label: String(localized: "Clear commands")) {
                            session.commandPaletteQuery = ""
                            session.requestCommandPaletteKeyFocus()
                        }
                    }
                }
            }
        }
        .padding(.bottom, RascSurfaceLayout.transientHeaderBodyGap)
    }

    private var commandList: some View {
        VStack(spacing: RascSurfaceLayout.listRowSpacing) {
            ForEach(Array(session.filteredCommands.enumerated()), id: \.element.id) { index, command in
                Button {
                    session.selectCommand(at: index)
                    execute(command)
                } label: {
                    commandRow(command, isSelected: index == session.selectedCommandIndex)
                }
                .buttonStyle(.plain)
                .id(command.id)
                .accessibilityLabel(title(for: command))
                .accessibilityHint(
                    command == .discardNote && session.destructiveConfirmationRequested
                        ? String(localized: "Press Return again to discard this note")
                        : command.accessibilityHint
                )
                .accessibilityAddTraits(index == session.selectedCommandIndex ? .isSelected : [])
            }
        }
        .padding(.horizontal, RascSurfaceLayout.horizontalInset)
        .padding(.bottom, RascSurfaceMetrics.editorBottomPadding)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .animation(
            RascMotion.selection(reduceMotion: reduceMotion),
            value: session.selectedCommandIndex
        )
    }

    private var matchMark: Color {
        palette.searchMark(for: colorScheme, increasedContrast: colorSchemeContrast == .increased)
    }

    private func commandRow(_ command: PaletteCommand, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: command.systemImageName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(
                    command == .discardNote
                        ? palette.destructiveText(for: colorScheme)
                        : (isSelected ? palette.noteText(for: colorScheme) : palette.secondaryText(for: colorScheme))
                )
                .frame(width: 18)
                .accessibilityHidden(true)

            Text(RascSearchMatch.highlighted(title(for: command), query: session.paletteHasNoMatches ? "" : session.commandPaletteQuery, mark: matchMark, tokenStartOnly: false, underline: palette.preset == .custom))
                .lineLimit(1)
                .truncationMode(.tail)
                .font(.system(size: noteTextSize.points(RascSurfaceMetrics.searchTitleFontSize), weight: .medium))
                .foregroundStyle(
                    command == .discardNote
                        ? palette.destructiveText(for: colorScheme)
                        : palette.noteText(for: colorScheme)
                )
                .frame(maxWidth: .infinity, alignment: .leading)

            if command == .discardNote, session.destructiveConfirmationRequested {
                Text("↵ confirm · Esc cancel")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.destructiveText(for: colorScheme))
            } else {
                let shortcutLabel = command.displayedShortcutLabel()
                if command.isInSettings {
                    Text("Settings")
                        .font(.system(size: RascSurfaceMetrics.searchTimestampFontSize))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                } else if !shortcutLabel.isEmpty {
                    Text(shortcutLabel)
                        .font(.system(size: RascSurfaceMetrics.searchTimestampFontSize, design: .monospaced))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                }
            }
        }
        .rascTransientListRow(
            isSelected: isSelected,
            minHeight: RascSurfaceLayout.commandRowMinHeight
        )
    }

    private func title(for command: PaletteCommand) -> String {
        guard command == .refine, let instruction = session.paletteRefineInstruction else {
            return PaletteCommand.title(command, typed: session.commandPaletteQuery)
        }
        return PaletteCommand.refineTitle(for: instruction)
    }

    private func execute(_ command: PaletteCommand) {
        guard command == .refine || PaletteCommand.whenNothingMatches.contains(command) else {
            session.closeCommandPalette()
            onExecute(command)
            return
        }
        // These read the typed text from the palette query before it closes.
        onExecute(command)
        session.closeCommandPalette()
    }

    private func handlePaletteCommand(_ command: RascTransientFieldCommand) {
        switch command {
        case .moveUp:
            session.moveCommandSelection(by: -1)
        case .moveDown:
            session.moveCommandSelection(by: 1)
        case .execute:
            switch session.attemptSelectedCommandExecution() {
            case .allowed:
                if let commandToRun = session.selectedCommand() {
                    execute(commandToRun)
                }
            case .requiresConfirmation:
                // The Discard row shows a deliberate confirmation; the next Return executes.
                break
            }
        case .alternate:
            break
        case .close:
            session.closeCommandPalette()
        }
    }
}
