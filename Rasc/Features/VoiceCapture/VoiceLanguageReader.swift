import Foundation

/// Reads a recording again when it is in a language the person added. Whatever goes wrong here, the accurate
/// model's own words are kept.
struct VoiceLanguageReading: Sendable {
    /// Everything downloaded, also what only the light model needs.
    var added: @Sendable () -> [VoiceLanguage]
    /// The likeliest of these languages. Nil when nobody speaks; throws when the helper could not tell.
    var detect: @Sendable ([Float], _ codes: [String]) async throws -> (code: String, likelihood: Float)?
    var read: @Sendable ([Float], _ code: String, VoiceLanguage) async -> String?

    func reading(_ heard: VoiceReading, of audio: VoiceAudio) async -> VoiceReading {
        guard !others.isEmpty, let samples = try? audio.mono16k(),
              let language = await addedLanguage(of: samples, confidence: heard.confidence),
              let text = await read(samples, language.codes[0], language), text.contains(where: { $0.isLetter || $0.isNumber })
        else { return heard }
        return VoiceReading(text)
    }

    /// The added languages the accurate model does not read.
    var others: [VoiceLanguage] { added().filter { !$0.isAlreadyRead } }

    func addedLanguage(of samples: [Float], confidence: Float?) async -> VoiceLanguage? {
        let others = others
        let codes = VoiceLanguage.alreadyRead.split(separator: ",").map(String.init) + others.map { $0.codes[0] }
        guard let found = try? await language(of: samples, among: codes),
              let language = others.first(where: { $0.codes[0] == found.code }),
              VoiceLanguage.isSpoken(likelihood: found.likelihood, confidence: confidence)
        else { return nil }
        return language
    }

    /// The language the light model reads a recording in. Short phrases are easily taken for a neighboring
    /// language, so a doubtful guess gives way to the likeliest language of this Mac.
    func lightLanguage(
        of samples: [Float], preferred: [String] = VoiceLanguage.spoken()
    ) async throws -> (code: String, isSure: Bool)? {
        let codes = added().flatMap(\.codes).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard let found = try await language(of: samples, among: codes) else { return nil }
        if found.likelihood >= 0.6 { return (found.code, true) }
        let own = preferred.filter(codes.contains)
        guard !own.isEmpty, !own.contains(found.code), let likelier = try await language(of: samples, among: own)
        else { return (found.code, false) }
        return (likelier.code, false)
    }

    /// Half a minute is enough to know the language: the first with speech in it, or the next when that one
    /// leaves a doubt.
    private func language(of samples: [Float], among codes: [String]) async throws -> (code: String, likelihood: Float)? {
        var doubtful: (code: String, likelihood: Float)?
        // Less than a second at the end says nothing.
        for from in stride(from: 0, to: samples.count, by: Self.window) where from == 0 || samples.count - from >= 16_000 {
            let found = try await detect(Array(samples[from..<min(from + Self.window, samples.count)]), codes)
            if let found, found.likelihood >= 0.6 { return found }
            if let doubtful, let found { return found.likelihood > doubtful.likelihood ? found : doubtful }
            doubtful = doubtful ?? found
        }
        return doubtful
    }

    static let window = 480_000
}

extension VoiceReading {
    /// How sure the accurate model was of its words, on average. Nil without words.
    var confidence: Float? {
        words.isEmpty ? nil : words.reduce(0) { $0 + $1.confidence } / Float(words.count)
    }
}

/// The connection to `VoiceLanguageReader.xpc`. The helper starts with the first recording that needs it and
/// ends a minute after the last one.
actor VoiceLanguageReader {
    private let folder: @Sendable () throws -> URL
    private let retention: Duration
    private var connection: Connection?
    private var expiry: Task<Void, Never>?
    /// macOS holds a helper that failed for 10 seconds before starting it again. Nobody waits for that.
    private var restsUntil: ContinuousClock.Instant?
    /// The accurate model's live words stop once a recording is known to be in an added language.
    private var live: (id: UUID, checkedAt: Int, isOther: Bool)?
    /// The recording the light model reads while it is said.
    private var following: Following?
    private var step: Task<String?, Never>?

    private struct Connection {
        let id: UUID
        let link: NSXPCConnection
        /// For what needs no answer.
        var helper: (any VoiceLanguageReaderProtocol)? { link.remoteObjectProxy as? VoiceLanguageReaderProtocol }
    }

    private struct Following {
        let id: UUID
        /// Nobody spoke before this sample.
        var searchFrom = 0
        /// Samples after it when the language was last looked for.
        var checkedAt = 0
        var code: String?
        var pushed = 0
        var text = ""
        /// The helper ended. The language is still known.
        var isBroken = false
    }

    init(folder: @escaping @Sendable () throws -> URL = { try VoiceLanguageFiles.defaultFolder() }, retention: Duration = .seconds(60)) {
        self.folder = folder
        self.retention = retention
    }

    nonisolated var reading: VoiceLanguageReading {
        VoiceLanguageReading(
            added: { (try? self.folder()).map(VoiceLanguageFiles.added) ?? [] },
            detect: { try await self.detect($0, among: $1) },
            read: { await self.read($0, in: $1, of: $2) }
        )
    }

    /// `forLight` also loads the pack a recording most likely needs.
    func prepare(forLight: Bool = false) async {
        let reading = reading
        guard !(forLight ? reading.added() : reading.others).isEmpty, let detector = open(VoiceLanguageFiles.detector),
              let activity = open(VoiceLanguageFiles.activity) else { return }
        let code = lastCode ?? VoiceLanguage.spoken().first
        let pack = forLight ? (code.flatMap(language) ?? reading.added().first).flatMap { open(VoiceLanguageFiles.pack($0)) } : nil
        _ = await ask(within: .seconds(20)) { helper, answer in
            helper.prepare(detector: detector, activity: activity, pack: pack) { answer(true) }
        } as Bool?
    }

    func detect(_ samples: [Float], among codes: [String]) async throws -> (code: String, likelihood: Float)? {
        guard let detector = open(VoiceLanguageFiles.detector), let activity = open(VoiceLanguageFiles.activity)
        else { throw VoiceModel.PreparationError.unavailable }
        let audio = Self.data(samples[...])
        let found: (String, Float)? = await ask(within: .seconds(10)) { helper, answer in
            helper.detect(audio, candidates: codes.joined(separator: ","), detector: detector, activity: activity) { answer(($0, $1)) }
        }
        guard let found else { throw VoiceModel.PreparationError.unavailable }
        return found.0.isEmpty ? nil : (found.0, found.1)
    }

    /// The whole recording in one language. Nil when the helper could not read it, empty when it heard no words.
    /// `working` is called as it goes, so a long recording is not taken for a helper that stopped.
    func read(
        _ samples: [Float], in code: String, of language: VoiceLanguage, working: @Sendable () async -> Void = {}
    ) async -> String? {
        let id = UUID()
        // The wider search sometimes returns nothing for speech the simple one reads.
        for isWide in [true, false] {
            guard !Task.isCancelled, await start(id, in: code, of: language, isWide: isWide) else { return nil }
            await working()
            var text = ""
            // Half a minute at a time.
            for from in stride(from: 0, to: samples.count, by: 480_000) {
                guard !Task.isCancelled, let words = await push(samples[from..<min(from + 480_000, samples.count)], to: id) else {
                    connection?.helper?.cancel(id)
                    return nil
                }
                text += words
                await working()
            }
            guard let rest = await finish(id) else { return nil }
            text += rest
            if Self.hasWords(text) { return Self.tidy(text) }
        }
        return ""
    }

    // MARK: The light model

    /// Reads what was said since the last time, and returns the text so far. Nil when it cannot go on: Stop then
    /// reads the whole recording.
    func follow(_ id: UUID, buffer: MicBuffer) async -> String? {
        let step = Task { await advance(id, buffer: buffer) }
        self.step = step
        return await step.value
    }

    private func advance(_ id: UUID, buffer: MicBuffer) async -> String? {
        if following?.id != id { following = Following(id: id) }
        guard var now = following, !now.isBroken else { return nil }
        if now.code == nil {
            guard let samples = buffer.liveSamples(from: now.searchFrom) else { return nil }
            // Two seconds are enough to tell most languages apart; a doubtful guess waits for five.
            guard samples.count >= max(32_000, now.checkedAt * 3 / 2) else { return "" }
            following?.checkedAt = samples.count
            let answer: (code: String, isSure: Bool)?
            do {
                answer = try await reading.lightLanguage(of: samples)
            } catch {
                if following?.id == id { following?.isBroken = true }
                return nil
            }
            guard following?.id == id else { return nil }
            guard let found = answer, found.isSure || samples.count >= 80_000 else {
                if answer == nil, samples.count >= VoiceLanguageReading.window {
                    following?.searchFrom += samples.count - 16_000
                    following?.checkedAt = 0
                }
                return ""
            }
            guard let language = language(found.code), await start(id, in: found.code, of: language, isWide: true),
                  following?.id == id else { return nil }
            now.code = found.code
            following?.code = found.code
        }
        guard let samples = buffer.liveSamples(from: now.pushed) else { return nil }
        guard samples.count >= 8_000 else { return now.text }
        guard let words = await push(samples[...], to: id), following?.id == id else {
            if following?.id == id { following?.isBroken = true }
            return nil
        }
        following?.pushed = now.pushed + samples.count
        following?.text = now.text + words
        return Self.tidy(now.text + words)
    }

    /// The final text: the rest of what was being read while it was said, or the whole recording when that was
    /// not possible or was in another language. Throws only when the recording could not be read. `isAlone`: no
    /// other model is here, so a helper that macOS is holding is worth waiting for.
    func readLight(
        _ id: UUID, audio: VoiceAudio, isAlone: Bool = true, working: @Sendable () async -> Void
    ) async throws -> String {
        _ = await step?.value
        step = nil
        let followed = following?.id == id ? following : nil
        following = nil
        let samples = try audio.mono16k()
        let found: (code: String, isSure: Bool)?
        do {
            found = try await reading.lightLanguage(of: samples)
        } catch {
            try await rest(isAlone: isAlone, working: working)
            found = try await reading.lightLanguage(of: samples)
        }
        try Task.checkCancellation()
        if let followed, !followed.isBroken, let code = followed.code, followed.pushed <= samples.count, found == nil || found?.code == code {
            await working()
            if let words = await push(samples[followed.pushed...], to: id), let rest = await finish(id) {
                let text = followed.text + words + rest
                lastCode = code
                if Self.hasWords(text) { return Self.tidy(text) }
            }
        }
        // Speech too quiet for the detector is still read, in the first language of this Mac.
        let code = found?.code ?? followed?.code ?? VoiceLanguage.spoken().first(where: { language($0) != nil }) ?? reading.added().first?.codes[0]
        guard let code, let language = language(code) else { throw VoiceModel.PreparationError.unavailable }
        for isLastTry in [false, true] {
            try await rest(isAlone: isAlone, working: working)
            if let text = await read(samples, in: code, of: language, working: working) {
                if !text.isEmpty { lastCode = code }
                return text
            }
            try Task.checkCancellation()
            if isLastTry { break }
        }
        throw VoiceModel.PreparationError.unavailable
    }

    func forget(_ id: UUID) {
        if following?.id == id { following = nil }
        connection?.helper?.cancel(id)
    }

    private var lastCode: String?

    private func language(_ code: String) -> VoiceLanguage? {
        reading.added().first { $0.codes.contains(code) }
    }

    /// Waits until macOS starts the helper again.
    private func rest(isAlone: Bool, working: @Sendable () async -> Void) async throws {
        guard let restsUntil, ContinuousClock.now < restsUntil else { return }
        guard isAlone else { throw VoiceModel.PreparationError.unavailable }
        // A wait with an end, not a reader that stopped.
        await working()
        try await Task.sleep(until: restsUntil, clock: .continuous)
        await working()
    }

    private static func hasWords(_ text: String) -> Bool { text.contains { $0.isLetter || $0.isNumber } }

    /// Japanese sentences sometimes end twice.
    private static func tidy(_ text: String) -> String { text.replacingOccurrences(of: "。.", with: "。") }

    private func start(_ id: UUID, in code: String, of language: VoiceLanguage, isWide: Bool) async -> Bool {
        guard let pack = open(VoiceLanguageFiles.pack(language)), let activity = open(VoiceLanguageFiles.activity) else { return false }
        return await ask(within: .seconds(20)) { helper, answer in
            helper.start(id, language: code, isWide: isWide, pack: pack, activity: activity) { answer($0) }
        } ?? false
    }

    private func push(_ samples: ArraySlice<Float>, to id: UUID) async -> String? {
        guard !samples.isEmpty else { return "" }
        let audio = Self.data(samples)
        // Ten times what the slowest Mac measured needs, so only a helper that stopped answering is given up.
        let limit = Duration.seconds(10) + .seconds(Double(samples.count) / 16_000 * 0.5)
        let words: String?? = await ask(within: limit) { helper, answer in helper.push(audio, to: id) { answer($0) } }
        return words ?? nil
    }

    private func finish(_ id: UUID) async -> String? {
        let words: String?? = await ask(within: .seconds(20)) { helper, answer in helper.finish(id) { answer($0) } }
        return words ?? nil
    }

    /// Whether the recording so far is in an added language, looked at again as it grows.
    func isOther(_ id: UUID, buffer: MicBuffer) async -> Bool {
        if live?.id != id { live = (id, 0, false) }
        guard let live else { return false }
        if live.isOther { return true }
        guard !reading.others.isEmpty, buffer.pauseState().analyzed < 960_000, let samples = buffer.liveSamples(from: 0),
              samples.count >= max(32_000, live.checkedAt * 2) else { return false }
        self.live?.checkedAt = samples.count
        let isOther = await reading.addedLanguage(of: samples, confidence: 1) != nil
        if self.live?.id == id { self.live?.isOther = isOther }
        return isOther
    }

    func release() {
        expiry?.cancel()
        expiry = nil
        following?.isBroken = true
        connection?.link.invalidate()
        connection = nil
    }

    private func open(_ file: VoiceLanguageFiles.File) -> FileHandle? {
        (try? folder()).flatMap { try? FileHandle(forReadingFrom: $0.appending(path: file.name)) }
    }

    private static func data(_ samples: ArraySlice<Float>) -> Data {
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

    private func connect() -> Connection {
        let id = UUID()
        let link = NSXPCConnection(serviceName: VoiceLanguageReaderConstants.serviceName)
        link.remoteObjectInterface = NSXPCInterface(with: VoiceLanguageReaderProtocol.self)
        link.interruptionHandler = { @Sendable [weak self] in
            guard let self else { return }
            Task { await self.failed(id) }
        }
        link.resume()
        let connection = Connection(id: id, link: link)
        self.connection = connection
        return connection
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
            guard !Task.isCancelled else { return }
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
