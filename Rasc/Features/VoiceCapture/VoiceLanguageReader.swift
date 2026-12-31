import Foundation

/// Reads a recording again when it is in a language the person added. Whatever goes wrong here, the speech
/// model's own words are kept.
struct VoiceLanguageReading: Sendable {
    var added: @Sendable () -> [VoiceLanguage]
    /// The likeliest of the languages the speech model reads and the added ones. Nil when nobody speaks.
    var detect: @Sendable ([Float], [VoiceLanguage]) async -> (code: String, likelihood: Float)?
    var read: @Sendable ([Float], VoiceLanguage) async -> String?

    func reading(_ heard: VoiceReading, of audio: VoiceAudio) async -> VoiceReading {
        let added = added()
        guard !added.isEmpty, let samples = try? audio.mono16k(),
              let language = await language(of: samples, among: added, confidence: heard.confidence),
              let text = await read(samples, language), text.contains(where: { $0.isLetter || $0.isNumber })
        else { return heard }
        return VoiceReading(text)
    }

    func language(of samples: [Float], among added: [VoiceLanguage], confidence: Float?) async -> VoiceLanguage? {
        // The first minute is enough to know the language.
        guard let found = await detect(Array(samples.prefix(960_000)), added),
              let language = added.first(where: { $0.rawValue == found.code }),
              VoiceLanguage.isSpoken(likelihood: found.likelihood, confidence: confidence)
        else { return nil }
        return language
    }
}

extension VoiceReading {
    /// How sure the speech model was of its words, on average. Nil without words.
    var confidence: Float? {
        words.isEmpty ? nil : words.reduce(0) { $0 + $1.confidence } / Float(words.count)
    }
}

/// The connection to `VoiceLanguageReader.xpc`. The helper starts with the first recording that needs it and
/// ends a minute after the last one.
actor VoiceLanguageReader {
    private let folder: @Sendable () throws -> URL
    private let retention: Duration
    private var connection: (id: UUID, link: NSXPCConnection)?
    private var expiry: Task<Void, Never>?
    /// macOS holds a helper that failed for 10 seconds before starting it again. Nobody waits for that.
    private var restsUntil: ContinuousClock.Instant?
    /// The live words of one recording stop once it is known to be in an added language.
    private var live: (id: UUID, checkedAt: Int, isOther: Bool)?

    init(folder: @escaping @Sendable () throws -> URL = { try VoiceLanguageFiles.defaultFolder() }, retention: Duration = .seconds(60)) {
        self.folder = folder
        self.retention = retention
    }

    nonisolated var reading: VoiceLanguageReading {
        VoiceLanguageReading(
            added: { (try? self.folder()).map(VoiceLanguageFiles.added) ?? [] },
            detect: { await self.detect($0, among: $1) },
            read: { await self.read($0, in: $1) }
        )
    }

    func prepare() async {
        guard !reading.added().isEmpty, let detector = open(VoiceLanguageFiles.detector),
              let activity = open(VoiceLanguageFiles.activity) else { return }
        _ = await ask(within: .seconds(5)) { helper, answer in
            helper.prepare(detector: detector, activity: activity) { answer(true) }
        } as Bool?
    }

    func detect(_ samples: [Float], among added: [VoiceLanguage]) async -> (code: String, likelihood: Float)? {
        guard let detector = open(VoiceLanguageFiles.detector), let activity = open(VoiceLanguageFiles.activity) else { return nil }
        let candidates = ([VoiceLanguage.alreadyRead] + added.map(\.rawValue)).joined(separator: ",")
        let audio = Self.data(samples)
        let found: (String, Float)? = await ask(within: .seconds(5)) { helper, answer in
            helper.detect(audio, candidates: candidates, detector: detector, activity: activity) { answer(($0, $1)) }
        }
        guard let found, !found.0.isEmpty else { return nil }
        return (found.0, found.1)
    }

    func read(_ samples: [Float], in language: VoiceLanguage) async -> String? {
        guard let pack = open(VoiceLanguageFiles.pack(language)), let activity = open(VoiceLanguageFiles.activity) else { return nil }
        let audio = Self.data(samples)
        // Ten times what the slowest Mac measured needs, so only a helper that stopped answering is given up.
        let limit = Duration.seconds(20) + .seconds(Double(samples.count) / 16_000 * 0.5)
        let text: String?? = await ask(within: limit) { helper, answer in
            helper.read(audio, language: language.rawValue, pack: pack, activity: activity) { answer($0) }
        }
        return text ?? nil
    }

    /// Whether the recording so far is in an added language, looked at again as it grows.
    func isOther(_ id: UUID, buffer: MicBuffer) async -> Bool {
        if live?.id != id { live = (id, 0, false) }
        guard let live else { return false }
        if live.isOther { return true }
        let added = reading.added()
        guard !added.isEmpty, let samples = buffer.liveSamples(from: 0),
              samples.count >= max(32_000, live.checkedAt * 2), samples.count < 960_000 else { return false }
        self.live?.checkedAt = samples.count
        let isOther = await reading.language(of: samples, among: added, confidence: 1) != nil
        if self.live?.id == id { self.live?.isOther = isOther }
        return isOther
    }

    func release() {
        expiry?.cancel()
        expiry = nil
        connection?.link.invalidate()
        connection = nil
    }

    private func open(_ file: VoiceLanguageFiles.File) -> FileHandle? {
        (try? folder()).flatMap { try? FileHandle(forReadingFrom: $0.appending(path: file.name)) }
    }

    private static func data(_ samples: [Float]) -> Data {
        samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// One question to the helper. Nil when it ends, fails or stops answering.
    private func ask<Value: Sendable>(
        within limit: Duration,
        _ question: (any VoiceLanguageReaderProtocol, @escaping @Sendable (Value) -> Void) -> Void
    ) async -> Value? {
        if let restsUntil, ContinuousClock.now < restsUntil { return nil }
        expiry?.cancel()
        let connection = connection ?? connect()
        let once = VoiceLanguageAnswer<Value>()
        let timeout = Task {
            try? await Task.sleep(for: limit, clock: .suspending)
            if !Task.isCancelled { once.give(nil) }
        }
        let value: Value? = await withCheckedContinuation { continuation in
            once.wait(continuation)
            guard let helper = connection.link.remoteObjectProxyWithErrorHandler({ _ in once.give(nil) }) as? VoiceLanguageReaderProtocol
            else { return once.give(nil) }
            question(helper) { once.give($0) }
        }
        timeout.cancel()
        if value == nil {
            failed(connection.id)
        } else {
            renewLease()
        }
        return value
    }

    private func connect() -> (id: UUID, link: NSXPCConnection) {
        let id = UUID()
        let link = NSXPCConnection(serviceName: VoiceLanguageReaderConstants.serviceName)
        link.remoteObjectInterface = NSXPCInterface(with: VoiceLanguageReaderProtocol.self)
        link.interruptionHandler = { @Sendable [weak self] in
            guard let self else { return }
            Task { await self.failed(id) }
        }
        link.resume()
        connection = (id, link)
        return (id, link)
    }

    private func failed(_ id: UUID) {
        guard connection?.id == id else { return }
        restsUntil = .now + .seconds(15)
        release()
    }

    private func renewLease() {
        expiry?.cancel()
        expiry = Task {
            do { try await Task.sleep(for: retention) } catch { return }
            release()
        }
    }
}

/// Resumes once, with whichever comes first: the answer, a failure or the time limit.
private final class VoiceLanguageAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?
    private var early: Value??

    func wait(_ continuation: CheckedContinuation<Value?, Never>) {
        let ready: Value?? = lock.withLock {
            if early == nil { self.continuation = continuation }
            return early
        }
        if let ready { continuation.resume(returning: ready) }
    }

    func give(_ value: Value?) {
        let waiting = lock.withLock { () -> CheckedContinuation<Value?, Never>? in
            guard early == nil else { return nil }
            early = .some(value)
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}
