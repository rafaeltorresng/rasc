import RascCore
import Accelerate
import CoreML
import CryptoKit
import Darwin
import FluidAudio
import Foundation
import OSLog

enum VoiceModelAssets {
    static let revision = "3b9d38a93d606f84011e5a0a669b7ea146375a22"

    struct File: Decodable {
        let bytes: Int
        let sha256: String
    }

    enum Issue: Error {
        case missing, invalid
    }

    private static func manifest() throws -> [String: File] {
        guard let url = Bundle.main.url(forResource: "VoiceModelManifest", withExtension: "json") else {
            throw Issue.missing
        }
        return try JSONDecoder().decode([String: File].self, from: Data(contentsOf: url))
    }

    static func packagedFolder() -> URL? {
        Bundle.main.url(forResource: "VoiceModel", withExtension: nil)
    }

    static func totalManifestBytes() -> Int64 {
        guard let expected = try? manifest() else { return 652_304_885 }
        return expected.values.reduce(0) { $0 + Int64($1.bytes) }
    }

    static func hasInstalledFolder() -> Bool {
        guard let expected = try? manifest(),
              let installed = try? storage().appending(path: revision) else { return false }
        return isComplete(installed, expected: expected)
    }

    private static func storage() throws -> URL {
        try NoteRepository.defaultDatabaseURL.deletingLastPathComponent().appending(path: "VoiceModels")
    }

    static func availableFolder() throws -> URL {
        let expected = try manifest()
        if let installed = try? storage().appending(path: revision), isComplete(installed, expected: expected) {
            return installed
        }
        if let packaged = packagedFolder(), isComplete(packaged, expected: expected) {
            return packaged
        }
        throw Issue.missing
    }

    private static func isComplete(_ folder: URL, expected: [String: File]) -> Bool {
        expected.allSatisfy { path, file in
            (try? regularFile(in: folder, at: path, size: file.bytes)) != nil
        }
    }

    private static func regularFile(in folder: URL, at path: String, size: Int) throws -> URL {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let parts = path.split(separator: "/")
        var url = folder
        for part in parts.dropLast() {
            url = url.appending(path: String(part))
            let values = try url.resourceValues(forKeys: keys)
            guard values.isDirectory == true, values.isSymbolicLink == false else { throw Issue.invalid }
        }
        guard let name = parts.last else { throw Issue.invalid }
        url = url.appending(path: String(name))
        let values = try url.resourceValues(forKeys: keys)
        guard values.isRegularFile == true, values.isSymbolicLink == false, values.fileSize == size else {
            throw Issue.invalid
        }
        return url
    }

    // Only copy pinned files. Core ML sees the stable versioned URL after an atomic rename.
    static func install(from source: URL) throws {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        let expected = try manifest()
        let fm = FileManager.default
        let storage = try storage()
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)
        for url in try fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)
            where url.lastPathComponent.hasPrefix(".incoming-") {
            try? fm.removeItem(at: url)
        }
        let staging = storage.appending(path: ".incoming-\(UUID())")
        let installed = storage.appending(path: revision)
        defer { try? fm.removeItem(at: staging) }

        for (path, file) in expected.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let original = try regularFile(in: source, at: path, size: file.bytes)
            let destination = staging.appending(path: path)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: original, to: destination)
            _ = try regularFile(in: staging, at: path, size: file.bytes)
            let stream = try FileHandle(forReadingFrom: destination)
            defer { try? stream.close() }
            var hash = SHA256()
            while let block = try stream.read(upToCount: 1 << 20), !block.isEmpty {
                try Task.checkCancellation()
                hash.update(data: block)
            }
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            guard digest == file.sha256 else { throw Issue.invalid }
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: installed.path) {
            _ = try fm.replaceItemAt(installed, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: installed)
        }
        pruneOtherRevisions(in: storage, keeping: revision)
    }

    static func removeInstalled() throws {
        let fm = FileManager.default
        let storage = try storage()
        if fm.fileExists(atPath: storage.path) {
            try fm.removeItem(at: storage)
        }
        clearDownloaderCache()
    }

    static func installFromDownloader(
        progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        let expected = try manifest()
        let totalBytes = expected.values.reduce(0) { $0 + Int64($1.bytes) }
        let fm = FileManager.default
        let storage = try storage()
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)

        for url in try fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)
            where url.lastPathComponent.hasPrefix(".incoming-") {
            try? fm.removeItem(at: url)
        }
        let staging = storage.appending(path: ".incoming-\(UUID())")
        let installed = storage.appending(path: revision)
        defer { try? fm.removeItem(at: staging) }

        let receiver = VoiceModelDownloadProgressReceiver(totalBytes: totalBytes, onProgress: progress)
        let box = DownloaderConnectionBox(serviceName: VoiceModelDownloaderConstants.serviceName, receiver: receiver)
        defer { box.connection.invalidate() }

        // What an earlier attempt already fetched is on this disk, so it is not asked for twice.
        let cached = await downloadedBytes(using: box.connection)
        var clones = VoiceModelFile.supportsCloning(at: storage)
        try VoiceModelFile.requireSpace(
            toDownload: totalBytes - cached, toCopy: clones ? 0 : totalBytes,
            available: VoiceModelFile.availableSpace(at: storage)
        )
        var remaining = totalBytes

        let entries = expected.sorted { $0.key < $1.key }
        do {
            try await withTaskCancellationHandler {
                for (path, file) in entries {
                    try Task.checkCancellation()
                    let handle: FileHandle = try await withCheckedThrowingContinuation { continuation in
                        let proxy = box.connection.remoteObjectProxyWithErrorHandler { error in
                            continuation.resume(throwing: error)
                        } as? VoiceModelDownloaderProtocol
                        guard let proxy else {
                            continuation.resume(throwing: Issue.missing)
                            return
                        }
                        proxy.downloadFile(revision: revision, relativePath: path, expectedBytes: Int64(file.bytes)) { fileHandle, error in
                            if let error {
                                continuation.resume(throwing: error)
                            } else if let fileHandle {
                                continuation.resume(returning: fileHandle)
                            } else {
                                continuation.resume(throwing: Issue.invalid)
                            }
                        }
                    }
                    defer { try? handle.close() }
                    try Task.checkCancellation()

                    let destination = staging.appending(path: path)
                    try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if clones { clones = VoiceModelFile.clone(handle, to: destination) }
                    if !clones {
                        let after = remaining - Int64(file.bytes)
                        let cachedAfter = max(0, cached - (totalBytes - after))
                        try VoiceModelFile.requireSpace(
                            toDownload: after - cachedAfter, toCopy: remaining,
                            available: VoiceModelFile.availableSpace(at: storage)
                        )
                        try VoiceModelFile.copy(handle, to: destination, bytes: file.bytes)
                    }
                    try VoiceModelFile.verify(destination, bytes: file.bytes, sha256: file.sha256)
                    remaining -= Int64(file.bytes)
                }

                try Task.checkCancellation()
                if fm.fileExists(atPath: installed.path) {
                    _ = try fm.replaceItemAt(installed, withItemAt: staging)
                } else {
                    try fm.moveItem(at: staging, to: installed)
                }
                pruneOtherRevisions(in: storage, keeping: revision)
            } onCancel: {
                (box.connection.remoteObjectProxy as? VoiceModelDownloaderProtocol)?.cancelDownload()
            }
        } catch Issue.invalid {
            await clearDownloaderCacheAsync(using: box.connection)
            throw Issue.invalid
        } catch let error as NSError where
            (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError)
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC)) {
            await clearDownloaderCacheAsync(using: box.connection)
            throw VoiceModel.PreparationError.lowDiskSpace
        }

        await clearDownloaderCacheAsync(using: box.connection)
    }

    private static func downloadedBytes(using connection: NSXPCConnection) async -> Int64 {
        await withCheckedContinuation { (continuation: CheckedContinuation<Int64, Never>) in
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                continuation.resume(returning: 0)
            } as? VoiceModelDownloaderProtocol
            guard let proxy else {
                continuation.resume(returning: 0)
                return
            }
            proxy.downloadedBytes(revision: revision) { continuation.resume(returning: $0) }
        }
    }

    private static func clearDownloaderCacheAsync(using connection: NSXPCConnection) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                continuation.resume()
            } as? VoiceModelDownloaderProtocol
            guard let proxy else {
                continuation.resume()
                return
            }
            proxy.clearCache(revision: revision) {
                continuation.resume()
            }
        }
    }

    private static func clearDownloaderCache() {
        let box = DownloaderConnectionBox(serviceName: VoiceModelDownloaderConstants.serviceName, receiver: nil)
        let proxy = box.connection.remoteObjectProxyWithErrorHandler { _ in
            box.connection.invalidate()
        } as? VoiceModelDownloaderProtocol
        proxy?.clearCache(revision: revision) {
            box.connection.invalidate()
        }
    }

    private static func pruneOtherRevisions(in storage: URL, keeping current: String) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent != current && !item.lastPathComponent.hasPrefix(".") {
            try? fm.removeItem(at: item)
        }
    }
}

private final class DownloaderConnectionBox: @unchecked Sendable {
    let connection: NSXPCConnection

    init(serviceName: String, receiver: VoiceModelDownloadProgressReceiver?) {
        let connection = NSXPCConnection(serviceName: serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: VoiceModelDownloaderProtocol.self)
        if let receiver {
            connection.exportedInterface = NSXPCInterface(with: VoiceModelDownloadProgressProtocol.self)
            connection.exportedObject = receiver
        }
        connection.resume()
        self.connection = connection
    }
}

private final class VoiceModelDownloadProgressReceiver: NSObject, VoiceModelDownloadProgressProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let totalBytes: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private var bytesByPath: [String: Int64] = [:]
    private var lastReportedBytes: Int64 = -1

    init(totalBytes: Int64, onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.totalBytes = totalBytes
        self.onProgress = onProgress
    }

    func didSetInitialBytes(_ bytes: Int64, forPath relativePath: String) {
        let report: Int64? = lock.withLock {
            bytesByPath[relativePath] = bytes
            let sum = min(bytesByPath.values.reduce(0, +), totalBytes)
            lastReportedBytes = sum
            return sum
        }
        if let report { onProgress(report, totalBytes) }
    }

    func didReceiveBytes(_ delta: Int64, forPath relativePath: String) {
        let report: Int64? = lock.withLock {
            bytesByPath[relativePath, default: 0] += delta
            let sum = min(bytesByPath.values.reduce(0, +), totalBytes)
            guard sum >= totalBytes || sum - lastReportedBytes >= 262_144 else { return nil }
            lastReportedBytes = sum
            return sum
        }
        if let report { onProgress(report, totalBytes) }
    }
}

actor VoiceModel {
    private static let logger = Logger(subsystem: "app.rasc", category: "VoiceModel")
    enum PreparationError: Error {
        case unavailable, lowDiskSpace
    }

    /// Additive instrumentation; production behavior is unchanged.
    struct TranscriptionTiming: Sendable, Codable, Equatable {
        var modelLoadMs: Double = 0
        var modelReadyMs: Double = 0
        var audioPrepareMs: Double = 0
        var initializeMs: Double = 0
        var inferenceMs: Double = 0
        var cleanupMs: Double = 0
        var totalMs: Double = 0
        var audioSeconds: Double = 0
        /// Windows decoded while recording and reused on Stop; 0 for a plain batch decode.
        var liveWindows: Int = 0
        /// inferenceMs / audioSeconds; lower is faster. Not clamped.
        var realTimeFactor: Double? { audioSeconds > 0 ? inferenceMs / (audioSeconds * 1000) : nil }
    }

    private(set) var lastTiming = TranscriptionTiming()

    private let retention: Duration?
    private var models: AsrModels?
    private var loading: (id: UUID, task: Task<AsrModels, Error>, waiters: Set<UUID>)?
    /// The Core ML call in progress. Only its end matters to the next one, so any result type fits.
    private var prediction: (id: UUID, finished: @Sendable () async -> Void)?
    private var expiry: Task<Void, Never>?
    private var expiryID: UUID?
    private var releaseAfterPrediction = false
    private var isHeldByMeeting = false
    private var meetingManager: AsrManager?

    /// Live partial text for the recording in progress. `windows` makes exactly the
    /// calls the batch path would make, in the same order; previews use their own
    /// manager so they never touch that sequence.
    private struct LiveSession {
        let id: UUID
        let windows: AsrManager
        let previews: AsrManager
        var engine = VoiceIncrementalTranscription()
        /// The final decode made at the latest pause, and the 16 kHz samples it covers.
        var pause: (reading: VoiceReading, count: Int)?
    }
    private var live: LiveSession?

    init(retention: Duration? = nil) {
        self.retention = retention
    }

    func prepare() async throws {
        _ = try await preparedModel()
    }

    func warmIfNeeded() async {
        guard models == nil else {
            renewLease()
            return
        }
        _ = try? await preparedModel()
    }

    private func preparedModel() async throws -> AsrModels {
        try Task.checkCancellation()
        if let models {
            renewLease()
            return models
        }
        while let previous = loading, previous.task.isCancelled {
            _ = await previous.task.result
            if loading?.id == previous.id { loading = nil }
            try Task.checkCancellation()
            if let models {
                renewLease()
                return models
            }
        }
        let waiterID = UUID()
        let job: (id: UUID, task: Task<AsrModels, Error>, waiters: Set<UUID>)
        if var existing = loading {
            existing.waiters.insert(waiterID)
            loading = existing
            job = existing
        } else {
            let created: (id: UUID, task: Task<AsrModels, Error>, waiters: Set<UUID>) = (
                UUID(),
                Task { try await Self.loadModels() },
                [waiterID]
            )
            loading = created
            job = created
        }
        let jobID = job.id
        defer { releaseLoadingWaiter(jobID, waiterID: waiterID, cancelIfEmpty: false) }
        do {
            let loaded = try await withTaskCancellationHandler {
                try await job.task.value
            } onCancel: {
                Task { await self.releaseLoadingWaiter(jobID, waiterID: waiterID, cancelIfEmpty: true) }
            }
            guard !job.task.isCancelled else { throw CancellationError() }
            if loading?.id == job.id {
                loading = nil
                models = loaded
                renewLease()
            }
            try Task.checkCancellation()
            guard let models else { throw CancellationError() }
            return models
        } catch {
            if loading?.id == job.id { loading = nil }
            throw error
        }
    }

    private func releaseLoadingWaiter(_ id: UUID, waiterID: UUID, cancelIfEmpty: Bool) {
        guard var current = loading, current.id == id else { return }
        guard current.waiters.remove(waiterID) != nil else { return }
        loading = current
        if cancelIfEmpty && current.waiters.isEmpty {
            current.task.cancel()
        }
    }

    private static func loadModels() async throws -> AsrModels {
        guard let url = try? VoiceModelAssets.availableFolder() else { throw PreparationError.unavailable }
        let start = ContinuousClock.now
        for attempt in 1...2 {
            do {
                let models = try await AsrModels.loadLocalOnly(from: url, version: .fluidParakeetPro)
                logger.debug("Core ML model load: \(milliseconds(since: start), privacy: .public) ms")
                return models
            } catch {
                try Task.checkCancellation()
                let failure = error as NSError
                logger.error("Local model load attempt \(attempt, privacy: .public) failed: \(failure.domain, privacy: .public) (\(failure.code, privacy: .public))")
                if let capacity = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
                   capacity < 1_000_000_000 {
                    throw PreparationError.lowDiskSpace
                }
                guard attempt == 1, failure.domain == MLModelErrorDomain else { throw PreparationError.unavailable }
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        throw PreparationError.unavailable
    }

    /// `modelReady` is called when the model has loaded and again after each piece read, as a sign of life.
    func transcribe(_ audio: VoiceAudio, modelReady: @escaping @Sendable () async -> Void) async throws -> VoiceReading {
        // A canceled Core ML prediction may still be executing. Drain it before another starts.
        while let previous = prediction {
            await previous.finished()
            finishPrediction(previous.id)
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        let id = UUID()
        let taskStart = ContinuousClock.now
        let task = Task {
            do {
                let models = try await preparedModel()
                let loadedAt = ContinuousClock.now
                try Task.checkCancellation()
                await modelReady()
                let readyAt = ContinuousClock.now
                var samples = try audio.mono16k()
                if samples.count < 16_000 {
                    samples.append(contentsOf: repeatElement(0, count: 16_000 - samples.count))
                }
                try Task.checkCancellation()
                let session = takeLive()
                await session?.previews.cleanup()
                let decoder: @Sendable (AsrManager) -> VoiceRecordingTranscription.Decode = { manager in
                    let decode = VoiceRecordingTranscription.decoder(manager)
                    return { samples in
                        let result = try await decode(samples)
                        await modelReady()
                        return result
                    }
                }
                var manager = session?.windows ?? VoiceRecordingTranscription.makeManager()
                let start = ContinuousClock.now
                do {
                    if session == nil { try await manager.initialize(models: models) }
                    let initialized = ContinuousClock.now
                    var liveText: VoiceReading?
                    var liveWindows = 0
                    if var engine = session?.engine {
                        liveWindows = engine.frozen.count
                        liveText = try await engine.finish(samples, decode: decoder(manager))
                        if liveText == nil {
                            // The audio seen while recording is not this recording's prefix:
                            // decode all of it on a fresh manager, exactly as without previews.
                            liveWindows = 0
                            await manager.cleanup()
                            manager = VoiceRecordingTranscription.makeManager()
                            try await manager.initialize(models: models)
                        }
                    }
                    let text: VoiceReading = if let liveText {
                        liveText
                    } else {
                        try await VoiceRecordingTranscription.transcribe(samples, decode: decoder(manager))
                    }
                    let inferred = ContinuousClock.now
                    try Task.checkCancellation()
                    await manager.cleanup()
                    let cleaned = ContinuousClock.now
                    Self.logger.debug("Local transcription: \(Self.milliseconds(since: start), privacy: .public) ms")
                    lastTiming = TranscriptionTiming(
                        modelLoadMs: Self.ms(taskStart.duration(to: loadedAt)),
                        modelReadyMs: Self.ms(taskStart.duration(to: readyAt)),
                        audioPrepareMs: Self.ms(readyAt.duration(to: start)),
                        initializeMs: Self.ms(start.duration(to: initialized)),
                        inferenceMs: Self.ms(initialized.duration(to: inferred)),
                        cleanupMs: Self.ms(inferred.duration(to: cleaned)),
                        totalMs: Self.ms(taskStart.duration(to: cleaned)),
                        audioSeconds: audio.seconds,
                        liveWindows: liveWindows
                    )
                    return text
                } catch {
                    await manager.cleanup()
                    throw error
                }
            } catch {
                await cleanupLiveSession()
                throw error
            }
        }
        prediction = (id, { _ = await task.result })
        defer { finishPrediction(id) }
        return try await withTaskCancellationHandler {
            let text = try await task.value
            try Task.checkCancellation()
            return text
        } onCancel: {
            task.cancel()
        }
    }

    /// Loads the model and opens a live session for one recording.
    func startLive(id: UUID) async -> Bool {
        await endLiveAfterPrediction()
        guard let models = try? await preparedModel() else { return false }
        let windows = VoiceRecordingTranscription.makeManager()
        let previews = VoiceRecordingTranscription.makeManager()
        do {
            try await windows.initialize(models: models)
            try await previews.initialize(models: models)
        } catch {
            await windows.cleanup()
            await previews.cleanup()
            return false
        }
        guard live == nil, !Task.isCancelled else {
            await windows.cleanup()
            await previews.cleanup()
            return false
        }
        live = LiveSession(id: id, windows: windows, previews: previews)
        return true
    }

    /// Feeds the audio recorded since the last call, freezes windows whose cut is final
    /// and returns the raw preview text. Nil means previews should stop; Stop then
    /// still commits the batch text.
    func previewLive(id: UUID, from buffer: MicBuffer) async -> String? {
        while let previous = prediction {
            await previous.finished()
            finishPrediction(previous.id)
        }
        guard let session = live, session.id == id,
              let chunk = buffer.liveSamples(from: session.engine.count)
        else { return nil }
        let predictionID = UUID()
        let task = Task<String, Error> {
            var engine = session.engine
            do {
                try await engine.append(chunk, decode: VoiceRecordingTranscription.decoder(session.windows))
            } catch {
                // A failed window may leave its manager mid-sequence; fall back to batch.
                if live?.id == id { await cleanupLiveSession() }
                throw error
            }
            guard live?.id == id else { throw CancellationError() }
            live?.engine = engine
            return try await engine.preview(decode: VoiceRecordingTranscription.decoder(session.previews))
        }
        prediction = (predictionID, { _ = await task.result })
        defer { finishPrediction(predictionID) }
        return try? await task.value
    }

    /// Decodes everything recorded so far with the final path, retries included, and keeps
    /// the text with the sample count it covers so Stop can commit it with `commitLive`.
    /// Returns the raw text and that count; nil when there is no session or the decode failed.
    func decodeLive(id: UUID, from buffer: MicBuffer) async -> (text: String, count: Int)? {
        while let previous = prediction {
            await previous.finished()
            finishPrediction(previous.id)
        }
        guard let session = live, session.id == id,
              let chunk = buffer.liveSamples(from: session.engine.count)
        else { return nil }
        let predictionID = UUID()
        let task = Task<VoiceReading, Error> {
            var engine = session.engine
            do {
                try await engine.append(chunk, decode: VoiceRecordingTranscription.decoder(session.windows))
            } catch {
                if live?.id == id { await cleanupLiveSession() }
                throw error
            }
            guard live?.id == id else { throw CancellationError() }
            live?.engine = engine
            var copy = engine
            let text = try await copy.finishHeard(decode: VoiceRecordingTranscription.decoder(session.previews))
            guard live?.id == id else { throw CancellationError() }
            live?.pause = (text, engine.count)
            return text
        }
        prediction = (predictionID, { _ = await task.result })
        defer { finishPrediction(predictionID) }
        guard let reading = try? await task.value, let count = live?.pause?.count else { return nil }
        return (reading.text, count)
    }

    /// Commits the decode made at the pause when it covers at least `minimumCount` samples
    /// of this recording, and ends the live session. Nil leaves the session for `transcribe`.
    func commitLive(id: UUID, audio: VoiceAudio, minimumCount: Int) async -> VoiceReading? {
        while let previous = prediction {
            await previous.finished()
            finishPrediction(previous.id)
        }
        let start = ContinuousClock.now
        guard let session = live, session.id == id, let pause = session.pause, pause.count >= minimumCount,
              let final = try? audio.mono16k(),
              pause.count <= session.engine.count,
              session.engine.isPrefix(of: final),
              !VoicePauseReuse.leavesSoundUnread(final[pause.count...])
        else { return nil }
        _ = takeLive()
        await session.windows.cleanup()
        await session.previews.cleanup()
        renewLease()
        lastTiming = TranscriptionTiming(
            totalMs: Self.ms(start.duration(to: .now)),
            audioSeconds: audio.seconds,
            liveWindows: session.engine.frozen.count
        )
        return pause.reading
    }

    /// Ends a live session without committing anything (cancel, memory pressure).
    func endLive(id: UUID) async {
        guard live?.id == id else { return }
        await endLiveAfterPrediction()
    }

    private func endLiveAfterPrediction() async {
        guard let session = takeLive() else { return }
        while let previous = prediction {
            await previous.finished()
            finishPrediction(previous.id)
        }
        await session.windows.cleanup()
        await session.previews.cleanup()
    }

    private func cleanupLiveSession() async {
        guard let session = takeLive() else { return }
        await session.windows.cleanup()
        await session.previews.cleanup()
    }

    private func takeLive() -> LiveSession? {
        defer { live = nil }
        return live
    }

    /// Acquires and holds the local ASR model for the duration of a meeting session so
    /// the idle 60 s retention timer does not evict it mid-meeting.
    /// Memory pressure (`releaseForMemoryPressure()`) still releases the model cleanly.
    func acquireMeetingSession() async throws {
        isHeldByMeeting = true
        expiry?.cancel()
        expiry = nil
        expiryID = nil
        do {
            let loaded = try await preparedModel()
            guard isHeldByMeeting else { return }
            if meetingManager == nil {
                let manager = VoiceRecordingTranscription.makeManager()
                try await manager.initialize(models: loaded)
                guard isHeldByMeeting else {
                    await manager.cleanup()
                    return
                }
                meetingManager = manager
            }
        } catch {
            if meetingManager == nil { isHeldByMeeting = false }
            throw error
        }
    }

    /// Transcribes a single 16 kHz mono meeting segment using the shared Core ML model
    /// and existing `VoiceRecordingTranscription` windowing/gap recovery, serialized with
    /// Voice/Dictate predictions so calls never collide.
    func transcribeMeetingSegment(_ samples: [Float], after earlier: [[Float]] = []) async throws -> MeetingDecodedSegment {
        while let previous = prediction {
            await previous.finished()
            finishPrediction(previous.id)
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        let id = UUID()
        let task = Task<MeetingDecodedSegment, Error> {
            let loaded = try await preparedModel()
            try Task.checkCancellation()
            var prepared = samples
            if prepared.count < 16_000 {
                prepared.append(contentsOf: repeatElement(0, count: 16_000 - prepared.count))
            }
            let manager: AsrManager
            let ownsTransientManager: Bool
            if let existing = meetingManager {
                manager = existing
                ownsTransientManager = false
            } else {
                let created = VoiceRecordingTranscription.makeManager()
                try await created.initialize(models: loaded)
                if isHeldByMeeting {
                    meetingManager = created
                    ownsTransientManager = false
                } else {
                    ownsTransientManager = true
                }
                manager = created
            }
            do {
                let decoded = try await VoiceRecordingTranscription.transcribe(
                    prepared, after: earlier, decode: VoiceRecordingTranscription.decoder(manager)
                )
                if ownsTransientManager { await manager.cleanup() }
                return decoded
            } catch {
                if ownsTransientManager {
                    await manager.cleanup()
                } else if meetingManager === manager {
                    meetingManager = nil
                    await manager.cleanup()
                }
                throw error
            }
        }
        prediction = (id, { _ = await task.result })
        defer { finishPrediction(id) }
        return try await withTaskCancellationHandler {
            let decoded = try await task.value
            try Task.checkCancellation()
            return decoded
        } onCancel: {
            task.cancel()
        }
    }

    /// Releases the meeting hold on the local ASR model and immediately unloads if no
    /// Voice/Dictate prediction is currently active.
    func releaseMeetingSession() {
        isHeldByMeeting = false
        if prediction == nil {
            release()
        }
    }

    private func finishPrediction(_ id: UUID) {
        guard prediction?.id == id else { return }
        prediction = nil
        if !isHeldByMeeting, let manager = meetingManager {
            meetingManager = nil
            Task { await manager.cleanup() }
        }
        if releaseAfterPrediction {
            releaseAfterPrediction = false
            performRelease()
        } else if models != nil {
            renewLease()
        }
    }

    private func renewLease() {
        expiry?.cancel()
        guard let retention else {
            expiry = nil
            expiryID = nil
            return
        }
        let id = UUID()
        expiryID = id
        expiry = Task { [weak self, retention] in
            do { try await Task.sleep(for: retention) } catch { return }
            await self?.expire(id)
        }
    }

    private func expire(_ id: UUID) {
        guard expiryID == id, prediction == nil, !isHeldByMeeting else { return }
        // Still recording, through a long silence: Stop would have to load it again.
        guard live == nil else { return renewLease() }
        release()
    }

    func release() {
        guard !isHeldByMeeting else { return }
        performRelease()
    }

    func releaseForMemoryPressure() {
        if prediction != nil { releaseAfterPrediction = true }
        else { performRelease() }
    }

    /// A meeting in progress keeps its hold: the next utterance loads the model again, and it stays.
    private func performRelease() {
        if let manager = meetingManager {
            meetingManager = nil
            Task { await manager.cleanup() }
        }
        if let session = takeLive() {
            Task {
                await session.windows.cleanup()
                await session.previews.cleanup()
            }
        }
        // A meeting's words wait for this very load; cancelled, they would be lost.
        if !isHeldByMeeting { loading?.task.cancel() }
        let hadModels = models != nil
        models = nil
        expiry?.cancel()
        expiry = nil
        expiryID = nil
        if hadModels {
            Task.detached(priority: .utility) {
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    private static func ms(_ duration: Duration) -> Double {
        (Double(duration.components.seconds) * 1000) + (Double(duration.components.attoseconds) / 1_000_000_000_000_000)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        Int((start.duration(to: .now) / .milliseconds(1)).rounded())
    }
}

extension VoiceReading {
    init(_ result: ASRResult) {
        self.init(result.text, words: Self.words(result.tokenTimings ?? []))
    }

    /// A word is as sure as its least sure piece; punctuation does not count.
    static func words(_ tokens: [TokenTiming]) -> [Word] {
        var words: [Word] = []
        for token in tokens {
            let isSpoken = token.token.contains { $0.isLetter || $0.isNumber }
            if words.isEmpty || token.token.hasPrefix(" ") { words.append(Word(text: "", confidence: 1)) }
            words[words.count - 1].text += token.token
            if isSpoken { words[words.count - 1].confidence = min(words[words.count - 1].confidence, token.confidence) }
        }
        return words
    }
}

enum VoiceRecordingTranscription {
    private static let sampleRate = 16_000
    private static let maximum = ASRConstants.maxModelSamples
    private static let frame = ASRConstants.samplesPerEncoderFrame
    private static let minimumSignalPower: Float = 0.00000036
    // Soft human speech inside mixed-gain windows can sit around -67 dBFS;
    // level those quiet blocks alongside neighboring -60 dBFS speech once contrast triggers.
    private static let quietSpeechFloor: Float = 0.00000009

    /// One stateless model call on 16 kHz samples. Tests substitute a fake decoder.
    typealias Decode = @Sendable ([Float]) async throws -> ASRResult

    /// The library stops a window at 150 tokens, sized for 11 s of audio, and drops the rest without
    /// saying so. Rasc's windows hold 15 s, where fast speech reaches 170 to 200. The decoder still
    /// moves on after 10 tokens in one frame, so it cannot run away.
    static let maximumTokensPerWindow = 600

    static func makeManager() -> AsrManager {
        AsrManager(config: ASRConfig(tdtConfig: TdtConfig(maxTokensPerChunk: maximumTokensPerWindow)))
    }

    static func transcribe(_ samples: [Float], using manager: AsrManager) async throws -> VoiceReading {
        try await transcribe(samples, decode: decoder(manager))
    }

    static func decoder(_ manager: AsrManager) -> Decode {
        { try await manager.transcribe($0, source: .microphone) }
    }

    static func transcribe(_ samples: [Float], decode: Decode) async throws -> VoiceReading {
        if samples.count <= maximum {
            let result = try await decode(samples)
            // `recoveringBlank` pads by a second, so it has no room past 14 s.
            if !hasWords(result.text), samples.count + sampleRate <= maximum {
                return try await recoveringBlank(VoiceReading(result), in: samples, decode: decode)
            }
            // A sentence said more softly than the one before it can be missing here too.
            return try await recoveringGap(in: samples, range: 0..<samples.count, result: result, decode: decode)
        }

        // Decode contiguous single-model windows. The library's overlapping path
        // can discard or interleave independently decoded subword tokens at joins.
        var components: [VoiceReading] = []
        for range in windows(in: samples) {
            var text = try await window(range, in: samples, decode: decode)
            try await repairJoin(&components, &text, at: range.lowerBound, in: samples, decode: decode)
            components.append(text)
        }
        return joined(components)
    }

    static func joined(_ windows: [VoiceReading]) -> VoiceReading {
        VoiceReading(windows.map(\.text).filter { !$0.isEmpty }.joined(separator: " "), words: windows.flatMap(\.words))
    }

    /// Each window is read on its own, so the model can close one with a period, or open the next with
    /// a capital, in the middle of a sentence. A lowercase next word proves the period false. Otherwise
    /// the audio around the cut is read once more, and only a reading that runs the same two words
    /// together changes the join. Words are never changed, only that period and that capital.
    static func repairJoin(
        _ earlier: inout [VoiceReading], _ text: inout VoiceReading, at cut: Int, in samples: [Float], decode: Decode
    ) async throws {
        guard var before = earlier.last?.text, let last = before.split(separator: " ").last,
              let first = text.text.split(separator: " ").first, let initial = first.first
        else { return }
        let closed = before.hasSuffix(".") && !before.hasSuffix("..")
        // "etc." and "p.m." keep their own period.
        guard !closed || !last.dropLast().contains("."), last.lowercased() != "etc." else { return }
        // "iOS" and "npm" can open a sentence, so a lowercase start alone only counts for a plain word.
        if closed, initial.isLowercase, first.allSatisfy({ !$0.isUppercase }), first != "npm" {
            before.removeLast()
        } else {
            guard initial.isUppercase || closed, closed || before.last?.isLetter == true else { return }
            try Task.checkCancellation()
            let around = max(0, cut - joinContext)..<min(samples.count, cut + joinContext)
            guard let reading = try? await decode(Array(samples[around])).text else { return }
            let words = reading.split(separator: " ")
            let keys = words.map { VoiceGlossary.letters(String($0)) }
            let pair = [String(last), String(first)].map(VoiceGlossary.letters)
            let found = words.indices.dropLast().filter { keys[$0] == pair[0] && keys[$0 + 1] == pair[1] }
            guard !pair.contains(""), found.count == 1, let index = found.first,
                  words[index].last.map({ !".!?…".contains($0) }) == true
            else { return }
            if closed { before.removeLast() }
            // The capital goes only when this reading writes the same word without it.
            if words[index + 1].first?.isLowercase == true {
                text.text = initial.lowercased() + text.text.drop(while: \.isWhitespace).dropFirst()
            }
        }
        earlier[earlier.count - 1].text = before
    }

    /// Audio read on each side of a cut; both sides together stay within one model window.
    static let joinContext = sampleRate * 7

    /// Transcribes one utterance of a conversation in the same model window as the ones before it, the
    /// way Dictate hears a whole recording. A few words on their own are misheard, and even taken for
    /// another language, far more often. The earlier utterances get a second reading, now that what
    /// follows them is known.
    static func transcribe(
        _ samples: [Float], after earlier: [[Float]], decode: Decode
    ) async throws -> MeetingDecodedSegment {
        guard !earlier.isEmpty, earlier.reduce(samples.count, { $0 + $1.count }) <= maximum else {
            return MeetingDecodedSegment(text: try await transcribe(samples, decode: decode))
        }
        let result = try await decode(earlier.flatMap { $0 } + samples)
        var texts = split(result.tokenTimings ?? [], into: earlier.map(\.count))
        // An utterance that lost all its words gave them to a neighbor: this reading cannot be trusted.
        guard !texts.contains(nil), let text = texts.removeLast() else {
            return MeetingDecodedSegment(text: try await transcribe(samples, decode: decode))
        }
        return MeetingDecodedSegment(text: text, earlier: texts)
    }

    /// Gives each word to the utterance in which it starts; the last one takes the rest. `nil` where
    /// no word was heard.
    static func split(_ tokens: [TokenTiming], into counts: [Int]) -> [VoiceReading?] {
        var parts = [[TokenTiming]](repeating: [], count: counts.count + 1)
        var index = 0
        var end = Double(counts.first ?? 0) / Double(sampleRate)
        for token in tokens {
            while token.token.hasPrefix(" "), index < counts.count, token.startTime >= end {
                index += 1
                if index < counts.count { end += Double(counts[index]) / Double(sampleRate) }
            }
            parts[index].append(token)
        }
        return parts.map { tokens in
            let text = tokens.map(\.token).joined()
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            return VoiceReading(text.trimmingCharacters(in: .whitespaces), words: VoiceReading.words(tokens))
        }
    }

    /// One window of the multi-window path, with its gap-recovery retry.
    static func window(_ range: Range<Int>, in samples: [Float], decode: Decode) async throws -> VoiceReading {
        try Task.checkCancellation()
        let crop = Array(samples[range])
        let result = try await decode(crop)
        // Too short for the gap retry: a blank one is read as a short clip is.
        if range.count < shortestGapRetry, !hasWords(result.text) {
            return try await recoveringBlank(VoiceReading(result), in: crop, decode: decode)
        }
        return try await recoveringGap(in: samples, range: range, result: result, decode: decode)
    }

    /// A short clip that holds speech can decode to nothing: the model predicts
    /// blank on every frame. Leading silence changes its acoustic context, but a
    /// single retry also invents confident wrong-language text, so a recovery is
    /// kept only when two different contexts agree on the same words.
    private static func recoveringBlank(
        _ text: VoiceReading, in samples: [Float], decode: Decode
    ) async throws -> VoiceReading {
        guard !hasWords(text.text),
              samples.count + sampleRate <= maximum,
              signalFrames(in: samples) >= 3
        else { return text }
        var agreed: (text: VoiceReading, words: [Substring])?
        for padding in [sampleRate / 5, sampleRate] {
            try Task.checkCancellation()
            let retry = VoiceReading(try await decode([Float](repeating: 0, count: padding) + samples))
            let words = retry.text.lowercased().split { !$0.isLetter && !$0.isNumber }
            guard !words.isEmpty, agreed == nil || agreed?.words == words else { return text }
            agreed = agreed ?? (retry, words)
        }
        return agreed?.text ?? text
    }

    static func signalFrames(in samples: [Float]) -> Int {
        let signalEnergy = Float(frame) * minimumSignalPower
        return stride(from: 0, to: samples.count - frame + 1, by: frame).count { start in
            sliceEnergy(samples[start..<(start + frame)]) > signalEnergy
        }
    }

    static func windows(in samples: [Float]) -> [Range<Int>] {
        var windows: [Range<Int>] = []
        var start = 0
        while samples.count - start > maximum {
            let cut = nextCut(in: samples, from: start)
            windows.append(start..<cut)
            start = cut
        }
        windows.append(start..<samples.count)
        return windows
    }

    /// A word alone in the last window is often misheard, so a cut leaves it this much company.
    static let leastAfterCut = sampleRate * 3

    /// Looks for a pause near the limit, also just above the single-window threshold.
    static func nextCut(in samples: [Float], from start: Int) -> Int {
        let latest = min(start + maximum - frame, samples.count - leastAfterCut) / frame * frame
        return quietCut(in: samples, from: latest - 50 * frame, through: latest)
    }

    private static func sliceEnergy(_ slice: ArraySlice<Float>) -> Float {
        slice.withUnsafeBufferPointer { buffer in
            guard buffer.baseAddress != nil, !buffer.isEmpty else { return 0 }
            let energy = vDSP.sumOfSquares(buffer)
            return energy.isFinite ? energy : 0
        }
    }

    /// The encoder-frame boundary in `earliest...latest` with the least energy
    /// in the two frames around it. Ties keep the latest boundary, so speech
    /// without a pause keeps the longest window.
    static func quietCut(in samples: [Float], from earliest: Int, through latest: Int) -> Int {
        var cut = latest
        var bestEnergy = Float.infinity
        for candidate in stride(from: latest, through: earliest, by: -frame) {
            let energy = sliceEnergy(samples[(candidate - frame)..<(candidate + frame)])
            if energy < bestEnergy {
                bestEnergy = energy
                cut = candidate
            }
        }
        return cut
    }

    private static let shortestGapRetry = 4 * sampleRate

    private static func hasWords(_ text: String) -> Bool { text.contains { $0.isLetter || $0.isNumber } }

    private static func recoveringGap(
        in samples: [Float], range: Range<Int>, result: ASRResult, decode: Decode
    ) async throws -> VoiceReading {
        guard range.count >= shortestGapRetry else { return VoiceReading(result) }
        var bestText = result.text
        var bestTokens = result.tokenTimings ?? []
        var bestUncovered = uncoveredFrames(in: samples[range], tokenStarts: bestTokens.map(\.startTime))
        guard bestUncovered >= 10 else { return VoiceReading(result) }

        func adoptIfBetter(candidateText: String, candidateTokens: [TokenTiming], starts: [Double]) -> Bool {
            let candidateUncovered = uncoveredFrames(in: samples[range], tokenStarts: starts)
            guard retryIsBetter(
                candidateTokenIDs: candidateTokens.map(\.tokenId),
                candidateUncovered: candidateUncovered,
                currentTokenIDs: bestTokens.map(\.tokenId),
                currentUncovered: bestUncovered
            ) else { return false }
            bestText = candidateText
            bestTokens = candidateTokens
            bestUncovered = candidateUncovered
            return true
        }

        // First retry the full window with block leveling when contrast exists,
        // avoiding a split that can clip quiet tail clauses.
        let (retryAudio, leveled) = levelQuietBlocks(samples[range])
        if leveled {
            try Task.checkCancellation()
            let whole = try await decode(retryAudio)
            let wholeTokens = whole.tokenTimings ?? []
            if adoptIfBetter(
                candidateText: whole.text,
                candidateTokens: wholeTokens,
                starts: wholeTokens.map(\.startTime)
            ), bestUncovered < 10 {
                return VoiceReading(bestText, words: VoiceReading.words(bestTokens))
            }
        }

        // A different cut changes the model's acoustic context and isolates
        // mixed-language transitions. Retry at most once via a quiet split.
        let middle = (range.lowerBound + range.count / 2) / frame * frame
        let cut = quietCut(in: samples, from: middle - 12 * frame, through: middle + 12 * frame)
        try Task.checkCancellation()
        let localCut = cut - range.lowerBound
        let left = try await decode(Array(retryAudio[..<localCut]))
        try Task.checkCancellation()
        let right = try await decode(Array(retryAudio[localCut...]))
        let offset = Double(localCut) / Double(sampleRate)
        let leftTokens = left.tokenTimings ?? []
        let rightTokens = right.tokenTimings ?? []
        let retryStarts = leftTokens.map(\.startTime) + rightTokens.map { $0.startTime + offset }
        let retryText = [left.text, right.text].filter { !$0.isEmpty }.joined(separator: " ")
        _ = adoptIfBetter(candidateText: retryText, candidateTokens: leftTokens + rightTokens, starts: retryStarts)
        return VoiceReading(bestText, words: VoiceReading.words(bestTokens))
    }

    /// A retry replaces the current decode only when it emits at least as many
    /// tokens, keeps at least 75% of the current token IDs, and accounts for at
    /// least 10 more energetic encoder frames. A retry can recover a dropped
    /// clause but never trade existing text for a different reading.
    static func retryIsBetter(
        candidateTokenIDs: [Int], candidateUncovered: Int,
        currentTokenIDs: [Int], currentUncovered: Int
    ) -> Bool {
        let candidateIDs = Set(candidateTokenIDs)
        let retained = currentTokenIDs.count(where: { candidateIDs.contains($0) })
        return candidateTokenIDs.count >= currentTokenIDs.count
            && retained * 4 >= currentTokenIDs.count * 3
            && candidateUncovered <= currentUncovered - 10
    }

    static func uncoveredFrames(in samples: ArraySlice<Float>, tokenStarts: [Double]) -> Int {
        // A quiet speaker can fall below MicBuffer's activity floor while
        // another speaker keeps the recording active. Energy alone is only
        // a trigger for retry, never a speech label.
        let signalEnergy = Float(frame) * minimumSignalPower
        var previous = samples.startIndex
        var uncovered = 0
        for time in tokenStarts + [Double(samples.count) / Double(sampleRate)] {
            let next = samples.startIndex + min(samples.count, max(0, Int(time * Double(sampleRate))))
            if next - previous >= 30 * frame {
                for offset in stride(from: previous + 4 * frame, to: next - 5 * frame, by: frame) {
                    if sliceEnergy(samples[offset..<(offset + frame)]) > signalEnergy { uncovered += 1 }
                }
            }
            previous = next
        }
        return uncovered
    }

    static func levelQuietBlocks(_ samples: ArraySlice<Float>) -> (audio: [Float], leveled: Bool) {
        let powers = stride(from: samples.startIndex, to: samples.endIndex, by: sampleRate).map { start in
            let end = min(start + sampleRate, samples.endIndex)
            return sliceEnergy(samples[start..<end]) / Float(end - start)
        }
        guard let loudest = powers.max(),
              powers.contains(where: { $0 > quietSpeechFloor && $0 * 256 < loudest })
        else { return (Array(samples), false) }

        let gains = powers.map { power in
            power > quietSpeechFloor ? max(1, min(24, 0.025 / power.squareRoot())) : 1
        }
        // Interpolate linearly per 1 s block so there is no gain discontinuity or per-sample division.
        var leveled: [Float] = []
        leveled.reserveCapacity(samples.count)
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for block in 0..<gains.count {
                let offset = block * sampleRate
                let count = min(sampleRate, source.count - offset)
                let startGain = gains[block]
                let endGain = gains[min(block + 1, gains.count - 1)]
                let step = (endGain - startGain) / Float(sampleRate)
                var gain = startGain
                for i in 0..<count {
                    leveled.append(max(-1, min(1, base[offset + i] * gain)))
                    gain += step
                }
            }
        }
        return (leveled, true)
    }
}

/// Live partial text built from the batch windowing, so the committed text is the
/// batch text without re-decoding the whole recording on Stop.
///
/// `VoiceRecordingTranscription.nextCut` picks a quiet frame inside
/// `[latest - 50 frames, latest]`, where `latest = min(start + max - frame, count - 3 s)`.
/// Once `count >= start + max - frame + 3 s`, that cut no longer depends on how much
/// more audio arrives, so the window and its gap-recovery retry are decoded and frozen
/// while recording. On Stop only the rest is decoded, with the identical loop.
/// Previews are display-only and never reach the committed text.
struct VoiceIncrementalTranscription {
    typealias Decode = VoiceRecordingTranscription.Decode
    private static let sampleRate = 16_000
    private static let maximum = ASRConstants.maxModelSamples
    private static let frame = ASRConstants.samplesPerEncoderFrame

    /// The audio from `dropped` on: all of it while the recording is short.
    private(set) var samples: [Float] = []
    /// Samples already read and let go, a whole number of encoder frames so every later cut is unmoved.
    private(set) var dropped = 0
    /// Where the next window begins in `samples`.
    private(set) var start = 0
    private(set) var frozen: [VoiceReading] = []

    /// 16 kHz samples of the recording taken in so far.
    var count: Int { dropped + samples.count }
    /// Up to this many samples nothing is let go.
    static let keptWhole = Int(MicBuffer.shortRecordingSeconds) * sampleRate

    /// Appends 16 kHz audio and freezes every window whose cut can no longer move.
    mutating func append(_ chunk: [Float], decode: Decode) async throws {
        samples.append(contentsOf: chunk)
        while samples.count >= start + Self.maximum - Self.frame + VoiceRecordingTranscription.leastAfterCut {
            let cut = VoiceRecordingTranscription.nextCut(in: samples, from: start)
            var text = try await VoiceRecordingTranscription.window(start..<cut, in: samples, decode: decode)
            try await VoiceRecordingTranscription.repairJoin(&frozen, &text, at: start, in: samples, decode: decode)
            frozen.append(text)
            start = cut
        }
        releaseReadAudio()
    }

    /// A long recording would otherwise be held twice, here and by `MicBuffer`, and copied on every read.
    /// Only the unread part and what a join looks back on is needed again.
    private mutating func releaseReadAudio() {
        guard count > Self.keptWhole else { return }
        let drop = max(0, start - VoiceRecordingTranscription.joinContext) / Self.frame * Self.frame
        guard drop > 0 else { return }
        samples = Array(samples[drop...])
        start -= drop
        dropped += drop
    }

    /// Frozen windows plus a plain decode of the current tail; no retries for previews.
    func preview(decode: Decode) async throws -> String {
        var parts = frozen.map(\.text)
        var start = self.start
        // Past the limit but not yet frozen: cut where it stands now, so live words keep up.
        if samples.count - start > Self.maximum {
            let cut = VoiceRecordingTranscription.nextCut(in: samples, from: start)
            parts.append(try await decode(Array(samples[start..<cut])).text)
            start = cut
        }
        if samples.count - start >= Self.sampleRate {
            parts.append(try await decode(Array(samples[start...])).text)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The text `VoiceRecordingTranscription.transcribe(final)` returns, or nil when the
    /// audio seen while recording is not an exact prefix of `final`.
    mutating func finish(_ final: [Float], decode: Decode) async throws -> VoiceReading? {
        guard isPrefix(of: final) else { return nil }
        samples = dropped == 0 ? final : Array(final[dropped...])
        return try await finishSamples(decode: decode)
    }

    /// `finish` for everything heard so far, when the recording itself is not at hand. A recording
    /// shorter than 1 s is padded as the batch path pads it.
    mutating func finishHeard(decode: Decode) async throws -> VoiceReading {
        if count < Self.sampleRate { samples.append(contentsOf: repeatElement(0, count: Self.sampleRate - count)) }
        return try await finishSamples(decode: decode)
    }

    private mutating func finishSamples(decode: Decode) async throws -> VoiceReading {
        // Nothing frozen: the batch path itself, with its short-clip blank retry.
        guard !frozen.isEmpty else { return try await VoiceRecordingTranscription.transcribe(samples, decode: decode) }
        var components = frozen
        while samples.count - start > Self.maximum {
            let cut = VoiceRecordingTranscription.nextCut(in: samples, from: start)
            var text = try await VoiceRecordingTranscription.window(start..<cut, in: samples, decode: decode)
            try await VoiceRecordingTranscription.repairJoin(&components, &text, at: start, in: samples, decode: decode)
            components.append(text)
            start = cut
        }
        var text = try await VoiceRecordingTranscription.window(start..<samples.count, in: samples, decode: decode)
        try await VoiceRecordingTranscription.repairJoin(&components, &text, at: start, in: samples, decode: decode)
        components.append(text)
        return VoiceRecordingTranscription.joined(components)
    }

    /// Whether what was taken in is where `whole` begins. Audio already let go is not compared: the
    /// recorder only ever appends, and the part still held would not match another recording.
    func isPrefix(of whole: [Float]) -> Bool {
        Self.isPrefix(samples, of: whole, from: dropped)
    }

    static func isPrefix(_ prefix: [Float], of whole: [Float], from offset: Int = 0) -> Bool {
        guard offset + prefix.count <= whole.count else { return false }
        return prefix.withUnsafeBytes { head in
            whole.withUnsafeBytes { body in
                head.isEmpty || memcmp(head.baseAddress!, body.baseAddress! + offset * MemoryLayout<Float>.stride, head.count) == 0
            }
        }
    }
}

enum VoiceTranscriptSanitizer {
    private static let artifactPatterns: [String] = [
        #"<\s*unk\s*>"#,
        #"\[\s*unk\s*\]"#,
        #"<\|[^|<>]+\|>"#,
        #"\[\s*blank_audio\s*\]"#,
        #"\[\s*silence\s*\]"#,
        #"\(\s*silence\s*\)"#,
    ]

    static func clean(_ raw: String) -> String {
        var stripped = raw
        for pattern in artifactPatterns {
            stripped = stripped.replacingOccurrences(
                of: pattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        let normalizedNewlines = stripped
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalizedNewlines.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            VoiceRestarts.removing(from: removingStutters(from: removingPauseMarks(from: removingHesitations(from: String(line)))))
                .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        }

        var collapsed: [String] = []
        collapsed.reserveCapacity(lines.count)
        for line in lines {
            if line.isEmpty, collapsed.last?.isEmpty == true {
                continue
            }
            collapsed.append(line)
        }

        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A short function word said twice in a row ("o o problema", "the the bug", "eu eu acho")
    /// keeps one copy. Only words that are never doubled on purpose; punctuation between the
    /// two ("o, o") keeps both. "que que", "no no", "la la", "is is" and "that that" stay.
    private static let stutterPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}'’_.-])(o|a|os|as|um|uma|de|do|da|dos|das|em|e|eu|the|an|to|of|and|i|el|los|las|un|una|del|en|y|yo|we|com|mas|it['’]s)(?:[ \t]+\1)+(?![\p{L}\p{N}'’_-])"#,
        options: [.caseInsensitive]
    )

    static func removingStutters(from line: String) -> String {
        let range = NSRange(line.startIndex..., in: line)
        guard stutterPattern.firstMatch(in: line, range: range) != nil else { return line }
        return stutterPattern.stringByReplacingMatches(in: line, range: range, withTemplate: "$1")
    }

    /// Hesitation sounds that are not words in a supported language: "uh", "uhm",
    /// "umm", "erm", "hmm", "ehm", "äh(m)", "öhm", "euh", "éé", "ehh", "ã", "ãh", "ããh".
    private static let hesitationPattern =
        #"^(?:u+h+m*|u+m{2,}|e+r+m+|h+m{2,}|e+h+m+|ä+h+m*|ö+h+m+|e+u+h+|é{2,}|e{2,}h+|e+h{2,}|ã+h*)$"#
    /// Also real words or questions ("um carro", "um zu", "I hum", "eh?", "hã?").
    /// Removed only when set off as an interjection: after a sentence start or
    /// punctuation, and followed by a comma or an ellipsis.
    private static let interjections: Set<String> = ["um", "hm", "eh", "hã", "ahn", "hum", "ahm", "ãhn"]
    /// Drawn-out spellings of the same, removed only when set off like the ones above.
    private static let drawnOutInterjectionPattern = #"^(?:m{3,}|e{3,})$"#
    private static let quotes = "\"'“”‘’«»`"

    /// Removes standalone hesitation fillers with the pause marks the recognizer
    /// attached to them, keeping every other word and the surrounding punctuation.
    static func removingHesitations(from line: String) -> String {
        var words: [String] = []
        var separators = [""]
        var inWord = false
        let characters = Array(line)
        for (offset, character) in characters.enumerated() {
            // Joiners inside a word keep "uh-huh", "uh-oh", "uh.json" and "UH_RETRY" whole.
            let joinsWord = inWord && "-'’./@:".contains(character) && offset + 1 < characters.count
                && (characters[offset + 1].isLetter || characters[offset + 1].isNumber)
            if character.isLetter || character.isNumber || character == "_" || joinsWord {
                if !inWord { words.append("") }
                inWord = true
                words[words.count - 1].append(character)
            } else {
                if inWord { separators.append("") }
                inWord = false
                separators[separators.count - 1].append(character)
            }
        }
        if inWord { separators.append("") }
        guard !words.isEmpty else { return line }

        var index = 0
        while index < words.count {
            let word = words[index]
            let key = word.lowercased().precomposedStringWithCanonicalMapping
            let before = separators[index]
            let after = separators[index + 1]
            var left = index == 0 ? Substring(before) : Substring(before.reversed().drop(while: \.isWhitespace).reversed())
            var right = after.drop(while: \.isWhitespace)
            let followedByPause = right.hasPrefix(",") || right.hasPrefix("…") || right.hasPrefix("...")
            while let mark = [",", "…", "..."].first(where: { right.hasPrefix($0) }) {
                right = right.dropFirst(mark.count).drop(while: \.isWhitespace)
            }
            let sentenceStart = index == 0 || left.last.map { ".!?".contains($0) } == true
            let setOff = (index == 0 || left.last.map { ",;:.!?…".contains($0) } == true) && followedByPause
            let nextWord = index + 1 < words.count ? words[index + 1].lowercased() : ""
            let quoted = before.last.map { quotes.contains($0) } == true || after.first.map { quotes.contains($0) } == true
            let isHesitation = key.range(of: hesitationPattern, options: .regularExpression) != nil
                // Elsewhere "mm" is a unit, and "MM" a month.
                || (word == "Mm" && sentenceStart && followedByPause && !["cm", "m", "km", "px"].contains(nextWord))
                || ((interjections.contains(key) || key.range(of: drawnOutInterjectionPattern, options: .regularExpression) != nil)
                    && setOff && !(key == "um" && ["dois", "duas"].contains(nextWord)))
            // "Uh uh" is a spoken no.
            let previousWord = index > 0 ? words[index - 1].lowercased() : ""
            let saysNo = key == "uh" && ((nextWord == "uh" && after.allSatisfy(\.isWhitespace))
                || (previousWord == "uh" && before.allSatisfy(\.isWhitespace)))
            guard isHesitation, !quoted, !saysNo else {
                index += 1
                continue
            }

            if let mark = right.first, ".!?".contains(mark) {
                if sentenceStart {
                    // A sentence that was only a hesitation ("Uh. Then…") goes entirely.
                    right = right.dropFirst().drop(while: \.isWhitespace)
                } else if left.last == "," {
                    left = left.dropLast()
                }
            }
            var joined = String(left + right)
            if index > 0, index + 1 < words.count, joined.last?.isWhitespace != true {
                joined += " "
            }
            if sentenceStart, word.first?.isUppercase == true, index + 1 < words.count,
               words[index + 1] == nextWord, let first = nextWord.first {
                words[index + 1] = first.uppercased() + nextWord.dropFirst()
            }
            words.remove(at: index)
            separators[index] = joined
            separators.remove(at: index + 1)
        }

        var result = separators[0]
        for (word, separator) in zip(words, separators.dropFirst()) {
            result += word + separator
        }
        return result
    }

    /// Drops a pause the recognizer wrote as "..." or "…", after filler removal.
    /// The pause becomes one space before any letter (a lowercase word, a capital,
    /// a name, an acronym, or "I"), and at the start or end of the line it is
    /// removed. The recognizer already punctuates the end of a sentence, so a
    /// pause never becomes a period. An ellipsis in quotes, backticks, a path,
    /// or glued inside a token stays. One unmatched quote on the line keeps
    /// every ellipsis on that line.
    private static func removingPauseMarks(from line: String) -> String {
        guard line.contains("…") || line.contains("...") else { return line }
        let characters = Array(line)
        guard quotesAreBalanced(characters) else { return line }

        var result = ""
        result.reserveCapacity(characters.count)
        var stack: [Character] = []
        var index = 0
        while index < characters.count {
            if stack.isEmpty, let next = pauseRunEnd(characters, from: index) {
                if next == characters.count {
                    while let last = result.last, last.isWhitespace { result.removeLast() }
                    break
                }
                // A number or a quote resumes the sentence too, when the pause is attached to a word.
                let resumes = index > 0 && characters[index - 1].isLetter
                    && characters[next - 1].isWhitespace
                    && (characters[next].isNumber || "\"“«".contains(characters[next]))
                if characters[next].isLetter || resumes {
                    while let last = result.last, last.isWhitespace { result.removeLast() }
                    if !result.isEmpty { result.append(" ") }
                    index = next
                    continue
                }
            }
            guard applyQuote(characters, index, &stack) else { return line }
            result.append(characters[index])
            index += 1
        }
        return result
    }

    /// The index after a run of pause marks separated by whitespace, when the
    /// mark at `index` is a pause. A following digit or symbol is not part of
    /// the run, so the caller leaves that mark in place.
    private static func pauseRunEnd(_ characters: [Character], from index: Int) -> Int? {
        guard let length = pauseMarkLength(characters, at: index),
              !pauseMarkIsKept(characters, index, length) else { return nil }
        var cursor = index + length
        while true {
            let next = nextNonWhitespace(characters, from: cursor)
            guard next < characters.count,
                  let mark = pauseMarkLength(characters, at: next),
                  !pauseMarkIsKept(characters, next, mark) else {
                return next
            }
            cursor = next + mark
        }
    }

    /// Exactly three ASCII dots, not a longer run, or one Unicode ellipsis
    /// that is not touching another ellipsis or a dot.
    private static func pauseMarkLength(_ characters: [Character], at index: Int) -> Int? {
        if characters[index] == "…" {
            if index > 0, characters[index - 1] == "." || characters[index - 1] == "…" { return nil }
            if index + 1 < characters.count, characters[index + 1] == "." || characters[index + 1] == "…" { return nil }
            return 1
        }
        guard index + 2 < characters.count,
              characters[index] == ".",
              characters[index + 1] == ".",
              characters[index + 2] == ".",
              index == 0 || characters[index - 1] != ".",
              index + 3 == characters.count || characters[index + 3] != "." else {
            return nil
        }
        return 3
    }

    /// Code and paths keep their dots: glued on both sides (`foo...bar`), or
    /// touching a slash or backslash. `../` and `.../` stay; `v1.2.3` is not a
    /// pause mark.
    private static func pauseMarkIsKept(_ characters: [Character], _ index: Int, _ length: Int) -> Bool {
        let end = index + length
        let before = index > 0 ? characters[index - 1] : nil
        let after = end < characters.count ? characters[end] : nil
        if let before, let after, !before.isWhitespace, !after.isWhitespace {
            return true
        }
        if let before, before == "/" || before == "\\" { return true }
        if let after, after == "/" || after == "\\" { return true }
        return false
    }

    private static func nextNonWhitespace(_ characters: [Character], from index: Int) -> Int {
        var next = index
        while next < characters.count, characters[next].isWhitespace {
            next += 1
        }
        return next
    }

    private static func quotesAreBalanced(_ characters: [Character]) -> Bool {
        var stack: [Character] = []
        for index in characters.indices {
            if !applyQuote(characters, index, &stack) { return false }
        }
        return stack.isEmpty
    }

    /// Quote characters are `quotes`. `'` and `’` between letters, or a
    /// possessive stuck to a word, are apostrophes, so "don't ... know" can
    /// still lose its pause. A closer with no opener unbalances the line.
    @discardableResult
    private static func applyQuote(_ characters: [Character], _ index: Int, _ stack: inout [Character]) -> Bool {
        switch characters[index] {
        case "\"", "`":
            let character = characters[index]
            if stack.last == character { stack.removeLast() } else { stack.append(character) }
        case "“":
            stack.append("“")
        case "”":
            guard stack.last == "“" else { return false }
            stack.removeLast()
        case "«":
            stack.append("«")
        case "»":
            guard stack.last == "«" else { return false }
            stack.removeLast()
        case "‘":
            stack.append("‘")
        case "’":
            if isApostrophe(characters, index, stack) { break }
            if stack.last == "‘" || stack.last == "’" { stack.removeLast() } else { stack.append("’") }
        case "'":
            if isApostrophe(characters, index, stack) { break }
            if stack.last == "'" { stack.removeLast() } else { stack.append("'") }
        default:
            break
        }
        return true
    }

    /// An apostrophe joins a word (`don't`, `l'eau`, `boys'`). A mark between
    /// two letters stays an apostrophe even inside an open quote. A closer for
    /// the quote on the stack is a quote, not an apostrophe.
    private static func isApostrophe(_ characters: [Character], _ index: Int, _ stack: [Character]) -> Bool {
        let character = characters[index]
        let precededByLetter = index > 0 && characters[index - 1].isLetter
        let followedByLetter = index + 1 < characters.count && characters[index + 1].isLetter
        if precededByLetter, followedByLetter { return true }
        if character == "'", stack.last == "'" { return false }
        if character == "’", stack.last == "‘" || stack.last == "’" { return false }
        return precededByLetter
    }
}
