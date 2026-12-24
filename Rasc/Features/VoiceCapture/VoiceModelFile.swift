import CryptoKit
import Darwin
import Foundation

/// Brings one downloaded file from the helper into Rasc's own folder.
///
/// An APFS clone shares the helper's blocks, so it needs no space of its own and later changes to either
/// file never reach the other. Where cloning is not possible the bytes are copied. Both are hashed in
/// Rasc's folder, never in the helper's, and the helper's file is only read.
enum VoiceModelFile {
    struct NotEnoughSpace: Error, Equatable {
        let needed: Int64
    }

    /// Room left over for the system while the model is installed.
    static let reserve: Int64 = 200_000_000

    static func spaceNeeded(toDownload: Int64, toCopy: Int64) -> Int64 {
        max(0, toDownload) + max(0, toCopy) + reserve
    }

    static func requireSpace(toDownload: Int64, toCopy: Int64, available: Int64?) throws {
        let needed = spaceNeeded(toDownload: toDownload, toCopy: toCopy)
        if let available, available < needed { throw NotEnoughSpace(needed: needed) }
    }

    static func availableSpace(at url: URL) -> Int64? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage)
            ?? (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init)
    }

    static func supportsCloning(at url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning) == true
    }

    /// False when the file cannot be cloned; nothing is left at `destination` then.
    static func clone(_ handle: FileHandle, to destination: URL) -> Bool {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              fclonefileat(handle.fileDescriptor, AT_FDCWD, destination.path, 0) == 0 else { return false }
        chmod(destination.path, 0o644)
        return true
    }

    static func copy(_ handle: FileHandle, to destination: URL, bytes: Int) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try handle.seek(toOffset: 0)
        var written = 0
        while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            written += block.count
            guard written <= bytes else { throw VoiceModelAssets.Issue.invalid }
            try output.write(contentsOf: block)
        }
    }

    /// The pinned size and hash, read from Rasc's own copy.
    static func verify(_ url: URL, bytes: Int, sha256: String) throws {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard try input.seekToEnd() == UInt64(bytes) else { throw VoiceModelAssets.Issue.invalid }
        try input.seek(toOffset: 0)
        var hash = SHA256()
        while let block = try input.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw VoiceModelAssets.Issue.invalid }
        // A clone carries the helper's quarantine mark, which a copy never had. Only a file proven to be
        // the pinned one loses it, so both paths install the same thing.
        removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
    }
}
