import SwiftUI
import UIKit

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
                    MobileLaunchBackground()
                }
            }
            .task {
                guard !MobileRuntime.isUnitTest, session == nil, openError == nil else { return }
                await openStore()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .inactive || phase == .background, let session else { return }
                let shouldCheckpoint = phase == .background
                MobileBackgroundKeepalive.perform {
                    try? await session.flush()
                    if shouldCheckpoint {
                        await session.checkpoint()
                    }
                }
            }
        }
    }

    /// SQLite open, the integrity check, and migrations stay off the main thread.
    private func openStore() async {
        do {
            let repository = try await Task.detached {
                try CaptureSession.openRepository()
            }.value
            guard !Task.isCancelled else { return }
            let opened = CaptureSession(repository: repository)
            opened.launch()
            session = opened
        } catch {
            openError = "Notes stay on this iPhone. Rasc couldn't open the local database."
        }
    }
}

private struct MobileLaunchBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        MobilePalette.paper(scheme)
    }
}

/// Asks iOS for time to finish the save before suspension. Without this, a
/// pending autosave can be lost or SQLite can still hold its lock (`0xdead10cc`).
@MainActor
enum MobileBackgroundKeepalive {
    static func perform(_ work: @escaping @MainActor () async -> Void) {
        let application = UIApplication.shared
        let token = Token()
        token.store(
            application.beginBackgroundTask(withName: "Save notes") {
                // UIKit calls this on the main thread and requires the task to end
                // before the handler returns.
                MainActor.assumeIsolated {
                    token.end()
                }
            }
        )
        Task { @MainActor in
            await work()
            token.end()
        }
    }

    @MainActor
    private final class Token {
        private let lock = NSLock()
        private var identifier: UIBackgroundTaskIdentifier = .invalid
        private var ended = false

        func store(_ identifier: UIBackgroundTaskIdentifier) {
            let stale: UIBackgroundTaskIdentifier? = lock.withLock {
                if ended {
                    return identifier == .invalid ? nil : identifier
                }
                self.identifier = identifier
                return nil
            }
            if let stale, stale != .invalid {
                UIApplication.shared.endBackgroundTask(stale)
            }
        }

        func end() {
            let ending: UIBackgroundTaskIdentifier? = lock.withLock {
                let current = identifier
                identifier = .invalid
                let shouldEnd = !ended && current != .invalid
                ended = true
                return shouldEnd ? current : nil
            }
            if let ending {
                UIApplication.shared.endBackgroundTask(ending)
            }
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
