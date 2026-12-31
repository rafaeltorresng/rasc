import Foundation

/// Spoken to `VoiceLanguageReader.xpc`: no network, no files of its own, nothing kept. It gets 16 kHz mono
/// samples and files already open, and a failure inside it ends the helper, never Rasc.
@objc protocol VoiceLanguageReaderProtocol {
    /// Loads the detector, and the pack when there is one, so the first recording does not wait for them.
    func prepare(detector: FileHandle, activity: FileHandle, pack: FileHandle?, reply: @escaping @Sendable () -> Void)
    /// Which of `candidates` is spoken, and how likely it is. An empty code when nobody speaks.
    func detect(_ samples: Data, candidates: String, detector: FileHandle, activity: FileHandle,
                reply: @escaping @Sendable (String, Float) -> Void)
    /// Starts reading in `language`, in place of any other reading. False when the pack could not be used.
    func start(_ id: UUID, language: String, isWide: Bool, pack: FileHandle, activity: FileHandle,
               reply: @escaping @Sendable (Bool) -> Void)
    /// The recording goes on: what follows the text so far, often nothing. Nil when `id` is not being read.
    func push(_ samples: Data, to id: UUID, reply: @escaping @Sendable (String?) -> Void)
    /// The recording ended: the rest of the text.
    func finish(_ id: UUID, reply: @escaping @Sendable (String?) -> Void)
    /// Forgets the sound of a recording nobody wants.
    func cancel(_ id: UUID)
}

enum VoiceLanguageReaderConstants {
    static let serviceName = "com.rafaeltorres.rasc.VoiceLanguageReader"
}
