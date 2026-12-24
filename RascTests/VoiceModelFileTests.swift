import CryptoKit
import Foundation
import Testing
@testable import Rasc

struct VoiceModelFileTests {
    @Test func aFileIsClonedAndLaterChangesToTheOriginalNeverReachIt() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (source, bytes, hash) = try syntheticFile(in: folder)
        let destination = folder.appending(path: "installed.bin")
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        try #require(VoiceModelFile.supportsCloning(at: folder))
        #expect(VoiceModelFile.clone(handle, to: destination))
        try VoiceModelFile.verify(destination, bytes: bytes, sha256: hash)

        let writer = try FileHandle(forWritingTo: source)
        try writer.write(contentsOf: Data(repeating: 0, count: 64))
        try writer.close()
        try VoiceModelFile.verify(destination, bytes: bytes, sha256: hash)
    }

    @Test func copyingGivesTheSameVerifiedFileAndLeavesTheOriginal() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (source, bytes, hash) = try syntheticFile(in: folder)
        let before = try Data(contentsOf: source)
        let destination = folder.appending(path: "installed.bin")
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        // Taken: cloning fails and leaves what was there.
        try Data("taken".utf8).write(to: destination)
        #expect(!VoiceModelFile.clone(handle, to: destination))
        try VoiceModelFile.copy(handle, to: destination, bytes: bytes)
        try VoiceModelFile.verify(destination, bytes: bytes, sha256: hash)
        #expect(try Data(contentsOf: source) == before)
        #expect(throws: VoiceModelAssets.Issue.self) {
            try VoiceModelFile.copy(handle, to: destination, bytes: bytes - 1)
        }
    }

    @Test(arguments: [true, false]) func aWrongFileIsRefusedOnBothPaths(cloned: Bool) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (source, bytes, hash) = try syntheticFile(in: folder)
        let writer = try FileHandle(forWritingTo: source)
        try writer.write(contentsOf: Data([0xFF, 0xFE]))
        try writer.close()
        let destination = folder.appending(path: "installed.bin")
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        if cloned {
            try #require(VoiceModelFile.clone(handle, to: destination))
        } else {
            try VoiceModelFile.copy(handle, to: destination, bytes: bytes)
        }
        #expect(throws: VoiceModelAssets.Issue.self) {
            try VoiceModelFile.verify(destination, bytes: bytes, sha256: hash)
        }
    }

    @Test func onlyARegularFileIsCloned() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let descriptor = open(folder.path, O_RDONLY)
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        #expect(!VoiceModelFile.clone(handle, to: folder.deletingLastPathComponent().appending(path: UUID().uuidString)))
    }

    @Test func spaceAskedForMatchesHowTheFilesWillArrive() throws {
        let model: Int64 = 652_304_885
        #expect(VoiceModelFile.spaceNeeded(toDownload: model, toCopy: 0) == 852_304_885)
        #expect(VoiceModelFile.spaceNeeded(toDownload: model, toCopy: model) == 1_504_609_770)
        // What an earlier attempt left on disk is not asked for again.
        #expect(VoiceModelFile.spaceNeeded(toDownload: model - 400_000_000, toCopy: 0) == 452_304_885)
        try VoiceModelFile.requireSpace(toDownload: model, toCopy: 0, available: 1_000_000_000)
        #expect(throws: VoiceModelFile.NotEnoughSpace(needed: 1_504_609_770)) {
            try VoiceModelFile.requireSpace(toDownload: model, toCopy: model, available: 1_000_000_000)
        }
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "voice-model-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func syntheticFile(in folder: URL) throws -> (URL, bytes: Int, hash: String) {
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let url = folder.appending(path: "source.bin")
        try data.write(to: url)
        return (url, data.count, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }
}
