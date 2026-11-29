import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

@main
final class VoiceInsertionMain: NSObject, NSXPCListenerDelegate {
    static func main() {
        let delegate = VoiceInsertionMain()
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        listener.resume()
        // The listener does not install a source on this run loop. Keep the
        // main thread alive for AppKit and MainActor work between XPC calls.
        let keepAlive = Timer(timeInterval: 3600, repeats: true) { _ in }
        RunLoop.current.add(keepAlive, forMode: .default)
        RunLoop.current.run()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: VoiceInsertionProtocol.self)
        let service = VoiceInsertionService(clientPID: connection.processIdentifier)
        connection.exportedObject = service
        connection.invalidationHandler = { service.cancel() }
        connection.resume()
        return true
    }
}

final class VoiceInsertionService: NSObject, VoiceInsertionProtocol, @unchecked Sendable {
    private let clientPID: pid_t
    private let lock = NSLock()
    private var invalidated = false
    private var insertionTask: Task<Void, Never>?
    @MainActor private var targetApp: NSRunningApplication?
    @MainActor private var target: VoiceTextInsertion.FocusedTarget?
    @MainActor private var startedSecure = false

    init(clientPID: pid_t) { self.clientPID = clientPID }

    func captureTarget(_ processID: Int32, reply: @escaping @Sendable (String) -> Void) {
        Task { @MainActor in
            self.target = nil
            self.targetApp = nil
            self.startedSecure = IsSecureEventInputEnabled()
            guard !self.startedSecure else { reply("secure"); return }
            guard processID != self.clientPID else { reply("unavailable"); return }
            guard AXIsProcessTrusted() else { reply("permission"); return }
            guard let app = NSRunningApplication(processIdentifier: processID),
                  NSWorkspace.shared.frontmostApplication == app else { reply("unavailable"); return }
            self.targetApp = app
            self.target = VoiceTextInsertion.captureTarget(app)
            self.startedSecure = self.target?.isSecure == true
            reply(self.startedSecure ? "secure" : "ready")
        }
    }

    func cancel() {
        let task = lock.withLock {
            invalidated = true
            return insertionTask
        }
        task?.cancel()
    }

    func insertText(_ text: String, reply: @escaping @Sendable (String) -> Void) {
        let task = Task { @MainActor in
            guard !self.startedSecure else { reply("secure"); return }
            guard let app = self.targetApp, NSWorkspace.shared.frontmostApplication == app else {
                reply("focusChanged"); return
            }
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let result = await VoiceTextInsertion.insert(text, target: app, expectedTarget: self.target,
                requireCapturedTarget: true, pasteboard: pasteboard)
            switch result {
            case .inserted: reply("inserted")
            case .blockedBySecureInput: reply("secure")
            case .cancelled: reply("unconfirmed")
            case .copiedToClipboard(let reason):
                switch reason {
                case .noAccessibilityPermission: reply("permission")
                case .noFocusedTextField: reply("noField")
                case .focusChanged: reply("focusChanged")
                case .deliveryUnconfirmed: reply("unconfirmed")
                default: reply("failed")
                }
            }
        }
        let alreadyInvalidated = lock.withLock {
            insertionTask = task
            return invalidated
        }
        if alreadyInvalidated { task.cancel() }
    }
}
