import SwiftUI

@main
struct RascMobileApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: CaptureSession?
    @State private var openError: String?

    var body: some Scene {
        WindowGroup {
            Group {
                if MobileRuntime.isUnitTest {
                    Color.clear
                } else if let session {
                    CaptureRoot(session: session)
                } else if let openError {
                    ContentUnavailableView {
                        Label("Couldn't open notes", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(openError)
                    }
                } else {
                    MobilePalette.paperLight
                        .task { openStore() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .background || phase == .inactive, let session else { return }
                Task {
                    try? await session.flush()
                    if phase == .background {
                        await session.checkpoint()
                    }
                }
            }
        }
    }

    private func openStore() {
        do {
            let opened = try CaptureSession.openLocal()
            opened.launch()
            session = opened
        } catch {
            openError = "Notes stay on this iPhone. Rasc couldn't open the local database."
        }
    }
}

enum MobileRuntime {
    static var isUnitTest: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
    }
}
