import Foundation

@objc protocol VoiceModelDownloadProgressProtocol {
    func didSetInitialBytes(_ bytes: Int64, forPath relativePath: String)
    func didReceiveBytes(_ delta: Int64, forPath relativePath: String)
}

@objc protocol VoiceModelDownloaderProtocol {
    func downloadFile(
        revision: String,
        relativePath: String,
        expectedBytes: Int64,
        reply: @escaping @Sendable (FileHandle?, NSError?) -> Void
    )
    /// Bytes an earlier attempt left in the helper's cache.
    func downloadedBytes(revision: String, reply: @escaping @Sendable (Int64) -> Void)
    func cancelDownload()
    func clearCache(revision: String, reply: @escaping @Sendable () -> Void)
}

enum VoiceModelDownloaderConstants {
    static let serviceName = "com.rafaeltorres.rasc.VoiceModelDownloader"
    /// The one revision of TinyASR whose files the helper downloads. Any other is the speech model's.
    static let languageRevision = "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"
    static let errorDomain = "app.rasc.VoiceModelDownloader"
    static let invalidRequestCode = 1
    static let invalidResponseCode = 2
    static let sizeMismatchCode = 3
}
