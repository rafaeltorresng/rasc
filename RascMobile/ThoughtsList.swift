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
                    query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No thoughts yet" : "No matches",
                    systemImage: "text.magnifyingglass"
                )
            } else {
                List(session.searchResults, id: \.id) { note in
                    Button {
                        Task {
                            try? await session.open(id: note.id)
                            dismiss()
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
        .task {
            try? await session.search(query)
        }
        .onChange(of: query) { _, newValue in
            Task { try? await session.search(newValue) }
        }
    }
}
