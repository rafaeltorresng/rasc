import SwiftUI

struct ThoughtsList: View {
    let session: CaptureSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""

    var body: some View {
        Group {
            if session.searchResults.isEmpty {
                ContentUnavailableView(
                    emptyTitle,
                    systemImage: session.actionError == nil ? "text.magnifyingglass" : "exclamationmark.triangle"
                )
            } else {
                List(session.searchResults, id: \.id) { note in
                    Button {
                        Task {
                            do {
                                guard try await session.open(id: note.id) else { return }
                                dismiss()
                            } catch {
                                return
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(note.displayTitle)
                                    .foregroundStyle(MobilePalette.ink(scheme))
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                if note.isKept {
                                    Text("Kept")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(MobilePalette.keepAccent(scheme))
                                }
                            }
                            HStack(alignment: .firstTextBaseline) {
                                if let snippet = note.displayRetrievalSnippet ?? note.displaySnippet {
                                    Text(snippet)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 8)
                                Text(note.updatedAt, format: .relative(presentation: .named))
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(note.isKept ? "\(note.displayTitle), Kept" : note.displayTitle)
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Thoughts")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search")
        .background(MobilePalette.paper(scheme))
        .safeAreaInset(edge: .bottom) {
            if session.searchResults.isEmpty, session.actionError != nil {
                EmptyView()
            } else if let message = session.actionError ?? session.saveError {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
        .task(id: query) {
            do {
                _ = try await session.search(query)
            } catch is CancellationError {
                return
            } catch {
                return
            }
        }
    }

    private var emptyTitle: String {
        if session.actionError != nil {
            "Couldn't search"
        } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            "No thoughts yet"
        } else {
            "No matches"
        }
    }
}
