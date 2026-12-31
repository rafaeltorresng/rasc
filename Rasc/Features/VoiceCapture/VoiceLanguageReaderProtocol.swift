import Foundation

/// Spoken to `VoiceLanguageReader.xpc`: no network, no files of its own, nothing kept. It gets 16 kHz mono
/// samples and files already open, and a failure inside it ends the helper, never Rasc.
@objc protocol VoiceLanguageReaderProtocol {
    /// Loads the detector, so the first recording does not wait for it.
    func prepare(detector: FileHandle, activity: FileHandle, reply: @escaping @Sendable () -> Void)
    /// Which of `candidates` is spoken, and how likely it is. An empty code when nobody speaks.
    func detect(_ samples: Data, candidates: String, detector: FileHandle, activity: FileHandle,
                reply: @escaping @Sendable (String, Float) -> Void)
    /// What is said, in `language`. Nil when the pack could not be used.
    func read(_ samples: Data, language: String, pack: FileHandle, activity: FileHandle,
              reply: @escaping @Sendable (String?) -> Void)
}

enum VoiceLanguageReaderConstants {
    static let serviceName = "com.rafaeltorres.rasc.VoiceLanguageReader"
}
