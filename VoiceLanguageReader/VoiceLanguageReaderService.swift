import Darwin
import Foundation
import TinyASR

@main
final class VoiceLanguageReaderMain: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let service = VoiceLanguageReaderService()
    private let lock = NSLock()
    private var connections = 0

    static func main() {
        let delegate = VoiceLanguageReaderMain()
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        listener.resume()
        RunLoop.current.run()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: VoiceLanguageReaderProtocol.self)
        newConnection.exportedObject = service
        lock.withLock { connections += 1 }
        // Rasc hangs up when nobody has dictated for a while: the memory goes with the process.
        newConnection.invalidationHandler = { [weak self] in
            guard let self else { return }
            if self.lock.withLock({ self.connections -= 1; return self.connections == 0 }) { exit(0) }
        }
        newConnection.resume()
        return true
    }
}

final class VoiceLanguageReaderService: NSObject, VoiceLanguageReaderProtocol, @unchecked Sendable {
    /// The library asks for one call at a time on a queue that is not in the background.
    private let queue = DispatchQueue(label: "app.rasc.VoiceLanguageReader", qos: .userInitiated)
    private var detector: OpaquePointer?
    private var pack: (file: FileID, models: OpaquePointer)?

    private struct FileID: Equatable {
        let device: dev_t
        let node: ino_t
    }

    private static let threads: UInt32 = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0 else { return 1 }
        return UInt32(min(4, max(1, count)))
    }()

    func prepare(detector file: FileHandle, activity: FileHandle, reply: @escaping @Sendable () -> Void) {
        queue.async {
            _ = self.loadedDetector(file, activity: activity)
            reply()
        }
    }

    func detect(_ samples: Data, candidates: String, detector file: FileHandle, activity: FileHandle,
                reply: @escaping @Sendable (String, Float) -> Void) {
        queue.async {
            guard let detector = self.loadedDetector(file, activity: activity) else { return reply("", 0) }
            var code = [CChar](repeating: 0, count: 32)
            var likelihood: Float = 0
            let found = Self.floats(samples) { audio in
                tinylid_detect(detector, audio.baseAddress, audio.count, candidates, &code, code.count, &likelihood)
            }
            guard found == 1 else { return reply("", 0) }
            reply(String(decoding: code.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self), likelihood)
        }
    }

    func read(_ samples: Data, language: String, pack file: FileHandle, activity: FileHandle,
              reply: @escaping @Sendable (String?) -> Void) {
        queue.async {
            guard let models = self.loadedPack(file, activity: activity) else { return reply(nil) }
            // The wider search sometimes returns nothing for speech the simple one reads.
            guard let text = Self.read(samples, language: language, models: models, beam: 4) else { return reply(nil) }
            reply(text.isEmpty ? Self.read(samples, language: language, models: models, beam: 1) : text)
        }
    }

    private static func read(_ samples: Data, language: String, models: OpaquePointer, beam: UInt32) -> String? {
        guard let file = tinyasr_file_new(models, language, beam, nil, 0) else { return nil }
        defer { tinyasr_file_free(file) }
        // Speech that starts or ends right at the edge is lost without silence around it.
        let silence = [Float](repeating: 0, count: 8_000)
        var text = ""
        func drain() {
            while let piece = tinyasr_file_next(file) {
                let words = (try? JSONDecoder().decode([Word].self, from: Data(String(cString: piece).utf8))) ?? []
                for word in words {
                    if !text.isEmpty, word.join != true { text += " " }
                    text += word.text
                }
            }
        }
        tinyasr_file_push(file, silence, silence.count)
        floats(samples) { audio in
            // Half a minute at a time, so a long recording is not held twice.
            for start in stride(from: 0, to: audio.count, by: 480_000) {
                tinyasr_file_push(file, audio.baseAddress! + start, min(480_000, audio.count - start))
                drain()
            }
        }
        tinyasr_file_push(file, silence, silence.count)
        tinyasr_file_finish(file)
        drain()
        // Japanese sentences sometimes end twice.
        return text.replacingOccurrences(of: "。.", with: "。")
    }

    private struct Word: Decodable {
        let text: String
        let join: Bool?
    }

    private func loadedDetector(_ file: FileHandle, activity: FileHandle) -> OpaquePointer? {
        if let detector { return detector }
        guard let model = Self.mapped(file), let voice = Self.mapped(activity),
              let loaded = Self.bytes(model, { tinylid_load($0.baseAddress, $0.count) }) else { return nil }
        guard Self.bytes(voice, { tinylid_set_vad(loaded, $0.baseAddress, $0.count) }) == 0 else {
            tinylid_free(loaded)
            return nil
        }
        detector = loaded
        return loaded
    }

    /// One pack at a time: a second language takes the first one's place in memory.
    private func loadedPack(_ file: FileHandle, activity: FileHandle) -> OpaquePointer? {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { return nil }
        let id = FileID(device: info.st_dev, node: info.st_ino)
        if let pack, pack.file == id { return pack.models }
        if let pack { tinyasr_free(pack.models) }
        pack = nil
        guard let model = Self.mapped(file), let voice = Self.mapped(activity) else { return nil }
        let loaded = Self.bytes(model) { model in
            Self.bytes(voice) { voice in
                tinyasr_load(model.baseAddress, model.count, voice.baseAddress, voice.count, nil, 0)
            }
        }
        guard let loaded else { return nil }
        tinyasr_set_threads(loaded, Self.threads)
        pack = (id, loaded)
        return loaded
    }

    /// The open file as memory the system can take back; the library copies what it keeps.
    private static func mapped(_ file: FileHandle) -> Data? {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return nil }
        let size = Int(info.st_size)
        guard let start = mmap(nil, size, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0), start != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: start, count: size, deallocator: .unmap)
    }

    private static func bytes<T>(_ data: Data, _ body: (UnsafeBufferPointer<UInt8>) -> T) -> T {
        data.withUnsafeBytes { body($0.bindMemory(to: UInt8.self)) }
    }

    @discardableResult
    private static func floats<T>(_ data: Data, _ body: (UnsafeBufferPointer<Float>) -> T) -> T {
        // Data from a message need not start where a Float may.
        let count = data.count / MemoryLayout<Float>.stride
        let samples = [Float](unsafeUninitializedCapacity: count) { buffer, filled in
            filled = data.copyBytes(to: buffer, count: count * MemoryLayout<Float>.stride) / MemoryLayout<Float>.stride
        }
        return samples.withUnsafeBufferPointer(body)
    }
}
