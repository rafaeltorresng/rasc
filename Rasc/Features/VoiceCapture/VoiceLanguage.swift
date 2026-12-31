import CryptoKit
import Foundation

/// Languages the speech model does not read. A person adds the ones they speak; Rasc notices which is being
/// spoken, so there is nothing to switch.
enum VoiceLanguage: String, CaseIterable, Identifiable, Sendable {
    case arabic = "ar", bengali = "bn", cantonese = "yue", chinese = "zh", hindi = "hi", indonesian = "id"
    case japanese = "ja", korean = "ko", persian = "fa", thai = "th", turkish = "tr", vietnamese = "vi"

    var id: String { rawValue }

    var name: String {
        (Locale.current.localizedString(forLanguageCode: rawValue) ?? rawValue).capitalized(with: .current)
    }

    /// What the speech model reads, as the detector names them.
    static let alreadyRead = "bg,hr,cs,da,nl,en,et,fi,fr,de,el,hu,it,lv,lt,mt,pl,pt,ro,sk,sl,es,sv,ru,uk"

    /// Whether the likeliest language of a recording, an added one, is really what was spoken.
    ///
    /// `confidence` is how sure the speech model was of its own words, 0...1. Unsure words are what it writes
    /// for a language it does not know. Measured in Experiments/VoiceCapture/MEASUREMENTS.md.
    static func isSpoken(likelihood: Float, confidence: Float?) -> Bool {
        likelihood >= 0.6 || (confidence.map { $0 < 0.7 } ?? true)
    }
}

/// The downloaded files of the added languages. A language is added when its file is here.
enum VoiceLanguageFiles {
    struct File: Equatable, Sendable {
        let name: String
        /// As downloaded, compressed.
        let packedBytes: Int
        let packedSHA256: String
        let bytes: Int
        let sha256: String

        var path: String { "models/\(name).gz" }
    }

    /// Notices which language is spoken.
    static let detector = File(
        name: "tinylid.bin", packedBytes: 3_877_996, packedSHA256: "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
        bytes: 4_443_098, sha256: "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")
    /// Tells speech from silence.
    static let activity = File(
        name: "silero_vad.onnx", packedBytes: 1_936_861, packedSHA256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
        bytes: 2_204_103, sha256: "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")

    static func pack(_ language: VoiceLanguage) -> File {
        switch language {
        case .arabic:
            File(name: "ar.tzf", packedBytes: 31_288_180, packedSHA256: "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3",
                 bytes: 47_732_701, sha256: "9d7104277ee5cb5e6e2b66ad135ea1eea841ea43b1eb4108227e1ad47bcfaf41")
        case .bengali:
            File(name: "bn.tzf", packedBytes: 35_834_382, packedSHA256: "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791",
                 bytes: 40_115_488, sha256: "4ffebaba81f6b29ea4a17e36c7027469b582ef53bd813c640176db3418bb8d04")
        case .cantonese:
            File(name: "yue.tzf", packedBytes: 39_728_127, packedSHA256: "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e",
                 bytes: 44_359_429, sha256: "a1976fee77ded43003a17bfd6c77645b264c79b3d09543e2bb07d26fa648132c")
        case .chinese:
            File(name: "zh.tzf", packedBytes: 37_248_428, packedSHA256: "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59",
                 bytes: 49_852_403, sha256: "77e634e6b16298862169df056b9f279dc9d4fd13f982eccc4f690c86a35e1bdd")
        case .hindi:
            File(name: "hi-mr-ur.tzf", packedBytes: 31_845_582, packedSHA256: "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed",
                 bytes: 42_916_681, sha256: "8b936c34c4aa1857425c016e5e304db87419129d3509835fd539ade5ddd4a133")
        case .indonesian:
            File(name: "id-ms.tzf", packedBytes: 31_307_736, packedSHA256: "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac",
                 bytes: 37_020_915, sha256: "6cf71c6dff66da4e56b82cba4aa1b2042674cd3da3ba599e84e9fdf9b3533b3b")
        case .japanese:
            File(name: "ja.tzf", packedBytes: 38_764_152, packedSHA256: "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7",
                 bytes: 43_302_166, sha256: "a26b9d0a81371d26fd8bb53feff6488051496d9843da86a74f5838dc560b6da8")
        case .korean:
            File(name: "ko.tzf", packedBytes: 37_771_646, packedSHA256: "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0",
                 bytes: 42_241_406, sha256: "e35c44fd5da9f41daed7a7a2f18ef5cf3c00946a828de698258a28dce367dc4b")
        case .persian:
            File(name: "fa.tzf", packedBytes: 35_815_690, packedSHA256: "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f",
                 bytes: 40_114_515, sha256: "a80a02ad9ebf8d07b44ab748f7117a76406dab060b4db24d919095e4aab18d8e")
        case .thai:
            File(name: "th-lo.tzf", packedBytes: 36_804_870, packedSHA256: "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8",
                 bytes: 41_183_271, sha256: "2d80ed75a6ac3e7e7bf7a584f8ec3c879e82f100e5d0a5559147623e1764a42e")
        case .turkish:
            File(name: "tr-az.tzf", packedBytes: 31_313_496, packedSHA256: "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78",
                 bytes: 37_020_527, sha256: "7026d94521e77c9a85daa14a24a5b255cb27fce9455de2bb4d1c92a3ff2cd3e6")
        case .vietnamese:
            File(name: "vi.tzf", packedBytes: 36_794_068, packedSHA256: "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe",
                 bytes: 41_179_177, sha256: "6c4f2ad58ad6444bae8c636c98d0ed6ef8305f266bac5769d948dcb366ade31f")
        }
    }

    /// Beside the speech model's folder, which keeps nothing but the speech model.
    static func defaultFolder() throws -> URL {
        try VoiceModelAssets.storage().deletingLastPathComponent()
            .appending(path: "VoiceLanguages").appending(path: VoiceModelDownloaderConstants.languageRevision)
    }

    static func added(in folder: URL) -> [VoiceLanguage] {
        guard isHere(detector, in: folder), isHere(activity, in: folder) else { return [] }
        return VoiceLanguage.allCases.filter { isHere(pack($0), in: folder) }
    }

    static func isHere(_ file: File, in folder: URL) -> Bool {
        let values = try? folder.appending(path: file.name)
            .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == file.bytes
    }

    /// What adding `language` still has to download.
    static func missing(for language: VoiceLanguage, in folder: URL) -> [File] {
        [detector, activity, pack(language)].filter { !isHere($0, in: folder) }
    }

    static func remove(_ language: VoiceLanguage, in folder: URL) throws {
        let fm = FileManager.default
        try fm.removeItem(at: folder.appending(path: pack(language).name))
        if added(in: folder).isEmpty { try? fm.removeItem(at: folder) }
    }

    /// Checks the download, opens it, checks what came out, and only then puts it in its place.
    static func install(_ file: File, from packed: Data, in folder: URL) throws {
        guard packed.count == file.packedBytes, digest(packed) == file.packedSHA256 else { throw VoiceModelAssets.Issue.invalid }
        let opened = try unpacked(packed)
        guard opened.count == file.bytes, digest(opened) == file.sha256 else { throw VoiceModelAssets.Issue.invalid }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try opened.write(to: folder.appending(path: file.name), options: .atomic)
    }

    /// The contents of a gzip file. The pinned ones have the plain header, some with the file's name after it.
    static func unpacked(_ packed: Data) throws -> Data {
        let header = Array(packed.prefix(4))
        guard packed.count > 18, header.starts(with: [0x1f, 0x8b, 8]), header[3] == 0 || header[3] == 8 else {
            throw VoiceModelAssets.Issue.invalid
        }
        var body = packed.dropFirst(10).dropLast(8)
        if header[3] == 8 {
            guard let end = body.firstIndex(of: 0) else { throw VoiceModelAssets.Issue.invalid }
            body = body[(end + 1)...]
        }
        return try (Data(body) as NSData).decompressed(using: .zlib) as Data
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads what `language` needs through the same helper as the speech model, after the person asked.
    static func add(
        _ language: VoiceLanguage, in folder: URL, progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        let files = missing(for: language, in: folder)
        let total = files.reduce(0) { $0 + Int64($1.packedBytes) }
        try VoiceModelFile.requireSpace(
            toDownload: total, toCopy: files.reduce(0) { $0 + Int64($1.bytes) },
            available: VoiceModelFile.availableSpace(at: folder.deletingLastPathComponent().deletingLastPathComponent())
        )
        let revision = VoiceModelDownloaderConstants.languageRevision
        let box = DownloaderConnectionBox(
            serviceName: VoiceModelDownloaderConstants.serviceName,
            receiver: VoiceModelDownloadProgressReceiver(totalBytes: total, onProgress: progress)
        )
        defer { box.connection.invalidate() }
        try await withTaskCancellationHandler {
            for file in files {
                try Task.checkCancellation()
                let handle = try await box.download(revision: revision, path: file.path, bytes: Int64(file.packedBytes))
                defer { try? handle.close() }
                try Task.checkCancellation()
                do {
                    try install(file, from: handle.readToEnd() ?? Data(), in: folder)
                } catch VoiceModelAssets.Issue.invalid {
                    await box.clearCache(revision: revision)
                    throw VoiceModelAssets.Issue.invalid
                }
            }
        } onCancel: {
            (box.connection.remoteObjectProxy as? VoiceModelDownloaderProtocol)?.cancelDownload()
        }
        await box.clearCache(revision: revision)
    }
}
