#if DEBUG
import AppKit
import AVFoundation
import RascCore
import SwiftUI

/// DEBUG-only, end-to-end check of the meeting pipeline with real audio: capture, on-device
/// transcription, persistence and the window.
///
/// `Rasc.app/Contents/MacOS/Rasc --meeting-audio-check <output dir> [--play file.aiff] [--expect "words"] [--seconds N] [--others-only]`
///
/// Uses a temporary database and defaults, never the person's notes. Prints counts and whether the
/// expected words were heard; it never prints or keeps other speech, and never asks for permission.
@MainActor
enum MeetingAudioCheckCommandLine {
    static let launchArgument = "--meeting-audio-check"

    static func runIfRequested() -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: launchArgument), index + 1 < arguments.count else { return false }
        let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        Task { @MainActor in
            do {
                exit(try await run(in: directory, arguments: arguments) ? 0 : 1)
            } catch {
                print("Check failed: \(type(of: error))")
                exit(1)
            }
        }
        return true
    }

    private struct Clip: Decodable { let audio: String; let reference: String }

    /// Joins clips into one uninterrupted speaker and compares segment limits on the same audio.
    private static func compareSegmentation(corpus: URL) async throws -> Bool {
        let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: corpus)).prefix(14)
        var stream: [Float] = []
        for clip in clips {
            let file = try AVAudioFile(forReading: corpus.deletingLastPathComponent().appending(path: clip.audio))
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
                  file.fileFormat.sampleRate == 16_000,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { continue }
            try file.read(into: buffer)
            guard let samples = buffer.floatChannelData?[0] else { continue }
            stream += UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
        }
        let model = VoiceModel()
        try await model.acquireMeetingSession()
        let reference = tokens(clips.map(\.reference).joined(separator: " "))
        for (name, config) in [
            ("before", MeetingSegmenter.Config(maxDurationMs: 30_000, settledHangoverMs: 700)),
            ("breath only", MeetingSegmenter.Config(maxDurationMs: 30_000)),
            ("breath + 15 s", MeetingSegmenter.Config()),
        ] {
            var segmenter = MeetingSegmenter(track: .others, config: config)
            var estimator = MeetingEnergyActivityEstimator()
            var segments: [MeetingSpeechSegment] = []
            for start in stride(from: 0, to: stream.count, by: 1_600) {
                segments += segmenter.push(Array(stream[start..<min(stream.count, start + 1_600)]), estimator: &estimator)
            }
            segments += segmenter.flush()
            var text: [String] = []
            for segment in segments { text.append(try await model.transcribeMeetingSegment(segment.samples)) }
            let errors = distance(reference, tokens(text.joined(separator: " ")))
            let lengths = segments.map { Double($0.samples.count) / 16_000 }.sorted()
            print(String(
                format: "%@: %d segments, median %.1f s, longest %.1f s, word error %.1f%% (%d/%d)", name, segments.count,
                lengths.isEmpty ? 0 : lengths[lengths.count / 2], lengths.last ?? 0, 100 * Double(errors) / Double(reference.count), errors, reference.count
            ))
        }
        await model.releaseMeetingSession()
        return true
    }

    private static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func distance(_ a: [String], _ b: [String]) -> Int {
        var row = Array(0...b.count)
        for i in 0..<a.count {
            var diagonal = row[0]
            row[0] = i + 1
            for j in 0..<b.count {
                let cost = min(diagonal + (a[i] == b[j] ? 0 : 1), row[j] + 1, row[j + 1] + 1)
                diagonal = row[j + 1]
                row[j + 1] = cost
            }
        }
        return row[b.count]
    }

    private static func run(in directory: URL, arguments: [String]) async throws -> Bool {
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let corpus = value("--segments") { return try await compareSegmentation(corpus: URL(fileURLWithPath: corpus)) }
        let verdict = await Task.detached { MeetingSystemAudioCheck.run() }.value
        print("system audio: \(verdict)")
        let othersOnly = arguments.contains("--others-only")
        guard othersOnly || MeetingAudioCapture.microphonePermissionStatus() == .authorized else {
            print("microphone: not authorized, stopping here")
            return false
        }

        let suite = "rasc.meeting-check.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        MeetingConsentStore.markAccepted(in: defaults)
        let database = FileManager.default.temporaryDirectory.appending(path: "\(suite).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: database.path + suffix) }
        }
        let repository = try NoteRepository(databaseURL: database)
        let model = VoiceModel()
        let session = MeetingSession(
            repository: repository,
            makeCapture: { () -> any MeetingAudioCapturing in
                if othersOnly { return OthersOnlyCapture() }
                return MeetingAudioCapture()
            },
            decoder: VoiceModelMeetingDecoder(model: model),
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            usesNotchSurface: false
        )
        guard await session.startAndWait() else {
            print("start failed: \(session.state)")
            return false
        }

        let player = Process()
        if let audio = value("--play") {
            player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            player.arguments = ["-v", "0.06", audio]
            try player.run()
        }
        var deniedTicks = 0
        var peakOthers = 0.0
        var firstOthersLine: Double?
        let began = ContinuousClock.now
        let seconds = value("--seconds").flatMap(Double.init) ?? 25
        while began.duration(to: .now) < .seconds(seconds) {
            try await Task.sleep(for: .milliseconds(100))
            if session.isSystemAudioDenied { deniedTicks += 1 }
            peakOthers = max(peakOthers, session.levels.others)
            if firstOthersLine == nil, session.transcriptLines.contains(where: { $0.speaker == .others }) {
                firstOthersLine = Double(began.duration(to: .now).components.seconds)
            }
        }
        let info = await session.stopAndWait()
        if player.isRunning { player.terminate() }

        let others = info?.transcriptLines.filter { $0.speaker == .others } ?? []
        let heard = Set(others.flatMap { tokens($0.text) })
        let expected = tokens(value("--expect") ?? "")
        let missed = expected.filter { !heard.contains($0) }
        print("warning shown: \(deniedTicks) of the checks, others peak level: \(peakOthers)")
        print("lines: others \(others.count), you \((info?.transcriptLines.count ?? 0) - others.count)")
        print("first others line after: \(firstOthersLine.map { "\($0) s" } ?? "never")")
        print("expected words heard: \(expected.count - missed.count)/\(expected.count), missed: \(missed)")
        return deniedTicks == 0 && !others.isEmpty && missed.count * 5 <= expected.count
    }
}

/// The app's own system audio source without the microphone, for a shell that may not open one.
private final class OthersOnlyCapture: MeetingAudioCapturing, @unchecked Sendable {
    var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)?
    private let ring = MeetingAudioRingBuffer(capacity: 16_000 * 30, sampleRate: 16_000)
    private lazy var source = MeetingSystemSource(outputRing: ring) { [weak self] in self?.onEvent?($0) }

    func start(aecEnabled: Bool) async throws { try source.start() }
    func stop() { source.stop() }

    func drainChunks() -> [MeetingAudioChunk] {
        source.drainToOutputRing()
        guard let popped = ring.pop(), !popped.samples.isEmpty else { return [] }
        return [MeetingAudioChunk(
            track: .others, samples: popped.samples,
            startHostTimeNs: popped.startHostTimeNs, sampleRate: popped.sampleRate
        )]
    }

    func metricsSnapshot() -> MeetingAudioCaptureMetrics {
        let system = source.metricsSnapshot()
        return MeetingAudioCaptureMetrics(
            micRMS: 0, systemRMS: system.rms, micSampleRate: 0, systemSampleRate: system.sampleRate,
            systemRateChanges: system.rateChanges, micOverflows: 0, systemOverflows: system.overflows,
            micDeviceChanges: 0, outputDeviceChanges: system.outputDeviceChanges, aecActive: false
        )
    }
}
#endif
