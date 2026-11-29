import Foundation

@objc protocol VoiceInsertionProtocol {
    func captureTarget(_ processID: Int32, reply: @escaping @Sendable (String) -> Void)
    func insertText(_ text: String, reply: @escaping @Sendable (String) -> Void)
}

enum VoiceInsertionServiceConstants {
    static let serviceName = "com.rafaeltorres.rasc.VoiceInsertionService"
}
