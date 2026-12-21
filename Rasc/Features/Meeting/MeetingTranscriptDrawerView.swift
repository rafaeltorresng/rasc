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

/// Live Transcript drawer toggled from the Meeting header (`⌘T`).
/// Always closed by default so typing notes remains primary.
/// Layout: **Others left / You right**, newest line at the bottom.
struct MeetingTranscriptDrawerView: View {
    let lines: [MeetingUITranscriptLine]
    @State private var scrollTracker = MeetingTranscriptScrollTracker()

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty {
                Text(MeetingCopy.transcriptEmptyState)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.metadataText(for: colorScheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RascSurfaceLayout.horizontalInset)
                    .padding(.vertical, 12)
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(lines) { line in
                                    drawerLineRow(line)
                                        .id(line.id)
                                }
                            }
                            .padding(.horizontal, RascSurfaceLayout.horizontalInset)
                            .padding(.vertical, 10)
                        }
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
                            .padding(.trailing, RascSurfaceLayout.horizontalInset)
                            .padding(.bottom, 8)
                            .accessibilityLabel(MeetingCopy.transcriptJumpToLatest)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: lines.isEmpty ? nil : 188)
        .background(palette.subtleFill(for: colorScheme))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.border(for: colorScheme).opacity(0.65))
                .frame(height: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MeetingCopy.transcriptTitle)
    }

    private func drawerLineRow(_ line: MeetingUITranscriptLine) -> some View {
        let isYou = line.speaker == .you
        return HStack(alignment: .top, spacing: 0) {
            if isYou {
                Spacer(minLength: 48)
            }

            VStack(alignment: isYou ? .trailing : .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(line.speaker.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText(for: colorScheme))

                    Text(MeetingHeaderFormatting.transcriptTimestamp(milliseconds: line.startMilliseconds))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadataText(for: colorScheme))
                }

                Text(line.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.noteText(for: colorScheme))
                    .multilineTextAlignment(isYou ? .trailing : .leading)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isYou ? palette.raisedFill(for: colorScheme) : palette.canvas(for: colorScheme))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.border(for: colorScheme).opacity(0.55), lineWidth: 1)
                    }
            }

            if !isYou {
                Spacer(minLength: 48)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(MeetingHeaderFormatting.transcriptRow(line))
    }
}

/// Collapsed post-call **Transcript** section for displaying saved meeting lines inside a Thought.
/// Format: `You 12:04 — …`, `Others 12:05 — …`, with a monochrome Copy button.
struct MeetingTranscriptSectionView: View {
    let lines: [MeetingUITranscriptLine]
    @State private var isExpanded = false
    @State private var didCopy = false
    var onCopy: ((String) -> Void)? = nil

    @Environment(\.rascPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.metadataText(for: colorScheme))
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
                    Button(action: copyTranscript) {
                        Text(didCopy ? MeetingCopy.transcriptCopied : MeetingCopy.transcriptCopy)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText(for: colorScheme))
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.subtleFill(for: colorScheme))
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy transcript")
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(line.speaker.label) ")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.secondaryText(for: colorScheme))
                            Text("\(MeetingHeaderFormatting.transcriptTimestamp(milliseconds: line.startMilliseconds)) — ")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.metadataText(for: colorScheme))
                            Text(line.text)
                                .font(.system(size: 12.5))
                                .foregroundStyle(palette.noteText(for: colorScheme))
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 2)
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
