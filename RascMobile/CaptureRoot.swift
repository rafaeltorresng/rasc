import SwiftUI

struct CaptureRoot: View {
    let session: CaptureSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.undoManager) private var undoManager
    @State private var showThoughts = false
    @State private var exportDocument = ThoughtMarkdown()
    @State private var exportName = "Thought"
    @State private var showExporter = false

    var body: some View {
        NavigationStack {
            ScratchEditor(session: session)
                .navigationTitle("Scratchpad")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Thoughts") { showThoughts = true }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Export") { exportCurrent() }
                            .disabled(!session.canExport)
                        Button("Discard") { discardCurrent() }
                            .disabled(!session.canDiscard)
                            .tint(MobilePalette.destructive(scheme))
                        Button("Keep") { keepCurrent() }
                            .buttonStyle(KeepButtonStyle())
                            .disabled(!session.canKeep)
                    }
                }
                .navigationDestination(isPresented: $showThoughts) {
                    ThoughtsList(session: session)
                }
        }
        .background(MobilePalette.paper(scheme).ignoresSafeArea())
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: MobileMarkdownExport.contentType,
            defaultFilename: exportName
        ) { result in
            guard case .failure(let error) = result else { return }
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            session.reportExportFailure()
        }
    }

    private func keepCurrent() {
        Task {
            try? await session.keep()
        }
    }

    private func discardCurrent() {
        Task {
            guard let receipt = try? await session.discard() else { return }
            undoManager?.setActionName("Discard")
            undoManager?.registerUndo(withTarget: session) { target in
                Task { @MainActor in
                    await target.undoDiscard(receipt)
                }
            }
        }
    }

    private func exportCurrent() {
        Task {
            do {
                let exported = try await session.markdownTextForCurrentThought()
                exportDocument = ThoughtMarkdown(text: exported)
                exportName = session.exportFilename
                showExporter = true
            } catch {
                session.reportExportFailure()
            }
        }
    }
}
