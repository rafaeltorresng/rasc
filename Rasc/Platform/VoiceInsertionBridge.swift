import AppKit
import Foundation

/// Local XPC boundary for the narrowly scoped, unsandboxed AX client.
@MainActor
final class VoiceInsertionBridge {
    static let shared = VoiceInsertionBridge()
    private var connection: NSXPCConnection?
    private var captureFailure: VoiceTextInsertion.Reason?

    func capture(_ app: NSRunningApplication) async -> String {
        reset()
        let connection = NSXPCConnection(serviceName: VoiceInsertionServiceConstants.serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: VoiceInsertionProtocol.self)
        connection.resume()
        self.connection = connection
        let status: String = await withCheckedContinuation { continuation in
            let once = VoiceInsertionReply(continuation)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { once.resume("unavailable") }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler(once.errorHandler("unavailable")) as? VoiceInsertionProtocol else {
                once.resume("unavailable")
                return
            }
            proxy.captureTarget(app.processIdentifier) { once.resume($0) }
        }
        if status == "unavailable" || status == "permission" || Task.isCancelled {
            if self.connection === connection { reset() }
            if status == "permission" { captureFailure = .noAccessibilityPermission }
        }
        return status
    }

    func insert(_ text: String, pasteboard: NSPasteboard) async -> VoiceTextInsertion.Result {
        guard let connection else {
            VoiceTextInsertion.copy(text, to: pasteboard)
            return .copiedToClipboard(captureFailure ?? .insertionFailed)
        }
        let result: String = await withCheckedContinuation { continuation in
            let once = VoiceInsertionReply(continuation)
            // The service may have accepted a write before disconnecting: never retry it.
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.resume("unconfirmed") }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler(once.errorHandler("unconfirmed")) as? VoiceInsertionProtocol else {
                once.resume("unconfirmed")
                return
            }
            proxy.insertText(text) { once.resume($0) }
        }
        guard !Task.isCancelled else { reset(); return .cancelled }
        if result == "unconfirmed" { reset() }
        switch result {
        case "inserted": return .inserted
        case "secure": return .blockedBySecureInput
        case "permission": return .copiedToClipboard(.noAccessibilityPermission)
        case "noField": return .copiedToClipboard(.noFocusedTextField)
        case "focusChanged": return .copiedToClipboard(.focusChanged)
        case "unconfirmed": return .copiedToClipboard(.deliveryUnconfirmed)
        default: return .copiedToClipboard(.insertionFailed)
        }
    }

    func reset() {
        connection?.invalidate()
        connection = nil
        captureFailure = nil
    }
}

private final class VoiceInsertionReply<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func errorHandler(_ fallback: Value) -> @Sendable (Error) -> Void {
        { [self] _ in resume(fallback) }
    }

    func resume(_ value: Value) {
        let continuation = lock.withLock {
            let result = self.continuation
            self.continuation = nil
            return result
        }
        continuation?.resume(returning: value)
    }
}
