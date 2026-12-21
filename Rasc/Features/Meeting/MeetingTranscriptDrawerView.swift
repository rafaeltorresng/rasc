import AppKit
import SwiftUI

/// Pure helper deciding whether the live Transcript drawer should keep auto-scrolling to the bottom.
struct MeetingTranscriptScrollTracker: Equatable, Sendable {
    var isFollowingBottom = true
    var bottomThreshold: CGFloat = 24

    mutating func didScroll(distanceFromBottom: CGFloat) {
        isFollowingBottom = distanceFromBottom <= bottomThreshold
    }

    mutating func jumpToLatest() {
        isFollowingBottom = true
    }

    func shouldAutoScrollOnNewLine() -> Bool {
        isFollowingBottom
    }
}

/// Editorial live Transcript drawer toggled from the Meeting header (`⌘T`).
/// Closed by default so typing notes remains primary.
/// Uses clean typographic speaker rows (NO chat bubbles, NO copper); clicking any line
/// inserts a timestamped blockquote (`> Others 12:04 — …`) into the user's notes.
struct MeetingTranscriptDrawerView: View {
    enum LayoutStyle: Equatable, Sendable {
        case side
        case stacked
    }

    let lines: [MeetingUITranscriptLine]
    var layoutStyle: LayoutStyle = .side
    var onInsertQuote: ((MeetingUITranscriptLine) -> Void)? = nil

    @State private var scrollTracker = MeetingTranscriptScrollTracker()
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(MeetingCopy.transcriptTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                Spacer(minLength: 4)
                if !lines.isEmpty, onInsertQuote != nil {
                    Text(MeetingCopy.transcriptInsertQuoteHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.tertiaryText(for: colorScheme))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 6)

            if lines.isEmpty {
                VStack(spacing: 10) {
                    if layoutStyle == .side {
                        RascDrawnVignette(kind: .unfinishedThought)
                    }
                    Text(MeetingCopy.transcriptEmptyState)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(MeetingTranscriptTurn.rows(for: lines)) { row in
                                    let line = row.line
                                    MeetingEditorialTranscriptRow(
                                        line: line,
                                        startsTurn: row.startsTurn,
                                        onInsertQuote: onInsertQuote
                                    )
                                    .id(line.id)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.bottom, 14)
                        }
                        .defaultScrollAnchor(.bottom, for: .initialOffset)
                        .onScrollGeometryChange(for: CGFloat.self) { geometry in
                            let contentBottom = geometry.contentSize.height + geometry.contentInsets.bottom
                            let visibleBottom = geometry.contentOffset.y + geometry.containerSize.height
                            return max(0, contentBottom - visibleBottom)
                        } action: { _, distanceFromBottom in
                            scrollTracker.didScroll(distanceFromBottom: distanceFromBottom)
                        }
                        .onChange(of: lines.last?.id) { _, lastID in
                            guard scrollTracker.shouldAutoScrollOnNewLine(), let lastID else { return }
                            if reduceMotion {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            } else {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    proxy.scrollTo(lastID, anchor: .bottom)
                                }
                            }
                        }

                        if !scrollTracker.isFollowingBottom, let lastID = lines.last?.id {
                            Button {
                                scrollTracker.jumpToLatest()
                                if reduceMotion {
                                    proxy.scrollTo(lastID, anchor: .bottom)
                                } else {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        proxy.scrollTo(lastID, anchor: .bottom)
                                    }
                                }
                            } label: {
                                Text(MeetingCopy.transcriptJumpToLatest)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.noteText(for: colorScheme))
                                    .padding(.horizontal, 10)
                                    .frame(height: 24)
                                    .background {
                                        Capsule(style: .continuous)
                                            .fill(palette.raisedFill(for: colorScheme))
                                    }
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(palette.border(for: colorScheme), lineWidth: 1)
                                    }
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 10)
                            .padding(.bottom, 8)
                            .accessibilityLabel(MeetingCopy.transcriptJumpToLatest)
                            .accessibilityHint("Scrolls to the newest transcript line")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(
            maxHeight: layoutStyle == .side ? .infinity : (lines.isEmpty ? 76 : 176),
            alignment: .topLeading
        )
        .background(palette.subtleFill(for: colorScheme))
        .overlay(alignment: layoutStyle == .side ? .leading : .bottom) {
            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.65))
                .frame(
                    width: layoutStyle == .side ? 1 : nil,
                    height: layoutStyle == .side ? nil : 1
                )
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingCopy.transcriptTitle)
    }
}

/// Marks where the speaker changes, so one person's consecutive lines read as one paragraph.
struct MeetingTranscriptTurn: Identifiable, Equatable {
    let line: MeetingUITranscriptLine
    let startsTurn: Bool
    var id: UUID { line.id }

    static func rows(for lines: [MeetingUITranscriptLine]) -> [Self] {
        lines.indices.map { index in
            Self(line: lines[index], startsTurn: index == 0 || lines[index - 1].speaker != lines[index].speaker)
        }
    }
}

/// Editorial row: the speaker is named once per turn, the time stays in the margin of the name.
/// Zero chat bubbles, zero copper. Clicking inserts a quote into notes when `onInsertQuote` is provided.
private struct MeetingEditorialTranscriptRow: View {
    let line: MeetingUITranscriptLine
    let startsTurn: Bool
    let onInsertQuote: ((MeetingUITranscriptLine) -> Void)?

    @State private var isHovered = false
    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            if startsTurn {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(line.speaker.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))
                    Text(MeetingHeaderFormatting.transcriptTimestamp(milliseconds: line.startMilliseconds))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                }
            }
            Text(line.text)
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(palette.noteText(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background {
            if isHovered, onInsertQuote != nil {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette.border(for: colorScheme).opacity(0.55))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .padding(.top, startsTurn ? 9 : 0)

        if let onInsertQuote {
            Button {
                onInsertQuote(line)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel(MeetingHeaderFormatting.transcriptRow(line))
            .accessibilityHint("Inserts a timestamped quote into your notes")
        } else {
            content
                .textSelection(.enabled)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(MeetingHeaderFormatting.transcriptRow(line))
        }
    }
}

/// Collapsed post-call **Transcript** section for displaying saved meeting lines inside a Thought.
/// Format: `You 12:04 — …`, `Others 12:05 — …`, with a monochrome Copy button and optional quote-on-click.
struct MeetingTranscriptSectionView: View {
    let lines: [MeetingUITranscriptLine]
    @State var isExpanded = false
    @State private var didCopy = false
    var onCopy: ((String) -> Void)? = nil
    var onInsertQuote: ((MeetingUITranscriptLine) -> Void)? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 10)
                            .accessibilityHidden(true)

                        Text(MeetingCopy.transcriptTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.noteText(for: colorScheme))

                        Text(MeetingCopy.transcriptLineCount(lines.count))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadataText(for: colorScheme))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "\(MeetingCopy.transcriptTitle), \(MeetingCopy.transcriptLineCount(lines.count)), \(isExpanded ? "expanded" : "collapsed")"
                )

                Spacer(minLength: 8)

                if !lines.isEmpty {
                    Button(didCopy ? MeetingCopy.transcriptCopied : MeetingCopy.transcriptCopy, action: copyTranscript)
                        .buttonStyle(MeetingBarButtonStyle(isOn: true))
                        .accessibilityLabel("Copy transcript")
                }
            }

            if isExpanded {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(MeetingTranscriptTurn.rows(for: lines)) { row in
                            MeetingEditorialTranscriptRow(
                                line: row.line,
                                startsTurn: row.startsTurn,
                                onInsertQuote: onInsertQuote
                            )
                        }
                    }
                }
                .frame(maxHeight: 220)
                .padding(.horizontal, -6)
            }
        }
        .padding(.horizontal, RascSurfaceLayout.horizontalInset)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.65))
                .frame(height: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    private func copyTranscript() {
        let formatted = MeetingHeaderFormatting.plainTranscript(lines: lines)
        if let onCopy {
            onCopy(formatted)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(formatted, forType: .string)
        }
        didCopy = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}
