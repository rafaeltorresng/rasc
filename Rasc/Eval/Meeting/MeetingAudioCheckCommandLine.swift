#if DEBUG
import AppKit
import AVFoundation
import os
import RascCore
import SwiftUI

/// DEBUG-only, end-to-end check of the meeting pipeline with real audio: capture, on-device
/// transcription, persistence and the window.
///
/// `Rasc.app/Contents/MacOS/Rasc --meeting-audio-check <output dir> [--play file.aiff] [--expect "words"] [--seconds N] [--others-only] [--script-only]`
///
/// Uses a temporary database and defaults, never the person's notes. Prints counts and whether the
/// expected words were heard; with `--script-only` what the
/// microphone hears is kept only when it is the script of `--expect` coming back as echo; it never prints or keeps other speech, and never asks for permission.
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

    private struct Clip: Decodable { let audio: String; let reference: String; let others: String? }

    /// Runs the same recording through Dictate and through the live meeting pipeline and compares their
    /// word error. Dictate is the reference for quality. For public recordings only: `--show` prints text.
    private static func compareWithDictate(corpus: URL, arguments: [String]) async throws -> Bool {
        let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: corpus))
        let model = VoiceModel()
        try await model.acquireMeetingSession()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)
        for clip in clips {
            func read(_ name: String) throws -> [Float] {
                let file = try AVAudioFile(forReading: corpus.deletingLastPathComponent().appending(path: name))
                guard let format, file.fileFormat.sampleRate == 16_000,
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
                else { return [] }
                try file.read(into: buffer)
                guard let samples = buffer.floatChannelData?[0] else { return [] }
                return Array(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
            }
            let audio = try read(clip.audio)
            let others = try clip.others.map(read) ?? []
            let reference = tokens(clip.reference)
            func report(_ name: String, _ text: String) {
                let heard = tokens(text)
                let errors = distance(reference, heard)
                print(String(
                    format: "%@: word error %.1f%% (%d/%d), %d words", name,
                    100 * Double(errors) / Double(max(1, reference.count)), errors, reference.count, heard.count
                ))
                if arguments.contains("--show") { print(text) }
            }

            let cleaner = MeetingTranscriber(decoder: VoiceModelMeetingDecoder(model: model))
            let recording = VoiceAudio(samples: audio, rate: 16_000, peak: 1, activitySeconds: Double(audio.count) / 16_000)
            report("dictate", await cleaner.cleanTranscript(try await model.transcribe(recording) {}))

            for track in others.isEmpty ? [MeetingSpeaker.others, .you] : [.you] {
                let emitted = OSAllocatedUnfairLock(initialState: [MeetingTranscriptEmission]())
                let transcriber = MeetingTranscriber(decoder: VoiceModelMeetingDecoder(model: model), onEmission: { line in
                    emitted.withLock { lines in
                        if line.isRevision { lines.removeAll { $0.track == line.track && $0.startMs == line.startMs } }
                        lines.append(line)
                    }
                })
                try await transcriber.start()
                for start in stride(from: 0, to: audio.count, by: 3_200) {
                    let now = start / 16
                    if start < others.count {
                        await transcriber.pushAudio(Array(others[start..<min(others.count, start + 3_200)]), track: .others, enqueuedAtMs: now)
                    }
                    await transcriber.pushAudio(Array(audio[start..<min(audio.count, start + 3_200)]), track: track, enqueuedAtMs: now)
                    _ = await transcriber.processReady(nowMs: now)
                }
                _ = await transcriber.flush(nowMs: audio.count / 16)
                let lines = emitted.withLock { $0 }
                let kept = lines.filter { $0.track == track && !$0.droppedByEcho }.sorted { $0.startMs < $1.startMs }
                report("meeting \(track) (\(kept.count) lines, \(lines.count { $0.droppedByEcho }) dropped as echo)",
                       kept.map(\.text).joined(separator: arguments.contains("--show") ? "\n" : " "))
            }
        }
        await model.releaseMeetingSession()
        return true
    }

    fileprivate nonisolated static func tokens(_ text: String) -> [String] {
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
        if let corpus = value("--against-dictate") {
            return try await compareWithDictate(corpus: URL(fileURLWithPath: corpus), arguments: arguments)
        }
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
            decoder: arguments.contains("--script-only")
                ? ScriptOnlyDecoder(base: VoiceModelMeetingDecoder(model: model), script: Set(tokens(value("--expect") ?? "")))
                : VoiceModelMeetingDecoder(model: model),
            defaults: defaults,
            microphonePermissionProvider: { .authorized },
            usesNotchSurface: arguments.contains("--notch")
        )
        guard await session.startAndWait() else {
            print("start failed: \(session.state)")
            return false
        }

        // The real window, to see what drawing the words costs and how soon they come.
        var window: MeetingWindowController?
        if arguments.contains("--window") {
            let shown = MeetingWindowController(
                model: MeetingWindowModel(session: session, repository: repository),
                frameStore: WindowFrameStore(frameKey: "meetingWindowFrame", userDefaults: defaults)
            )
            session.isTranscriptVisible = { [weak shown] in shown?.showsLiveTranscript == true }
            shown.showLive(takingFocus: false)
            // In front of everything, a full screen app too, or it would count as not seen.
            shown.window?.level = .floating
            shown.window?.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window = shown
        }
        defer { window?.window?.orderOut(nil) }

        let player = Process()
        if let audio = value("--play") {
            player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            player.arguments = ["-v", "0.06", audio]
            try player.run()
        }
        var deniedTicks = 0
        var peakOthers = 0.0
        var firstOthersLine: Double?
        var firstWords: Double?
        var waits: [Double] = []
        var shownText = ""
        var changedAt = 0.0
        let began = ContinuousClock.now
        let seconds = value("--seconds").flatMap(Double.init) ?? 25
        while began.duration(to: .now) < .seconds(seconds) {
            try await Task.sleep(for: .milliseconds(100))
            if session.isSystemAudioDenied { deniedTicks += 1 }
            peakOthers = max(peakOthers, session.levels.others)
            let now = Double(began.duration(to: .now) / .milliseconds(1)) / 1_000
            let text = (session.transcriptLines + session.liveLines).map(\.text).joined(separator: " ")
            if text != shownText {
                if firstWords == nil { firstWords = now } else { waits.append(now - changedAt) }
                (shownText, changedAt) = (text, now)
            }
            if firstOthersLine == nil, session.transcriptLines.contains(where: { $0.speaker == .others }) {
                firstOthersLine = now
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
        print("first words after: \(firstWords.map { "\($0) s" } ?? "never"), longest wait for more: \(waits.max() ?? 0) s, window visible: \(window?.showsLiveTranscript == true)")
        print("expected words heard: \(expected.count - missed.count)/\(expected.count), missed: \(missed)")
        return deniedTicks == 0 && !others.isEmpty && missed.count * 5 <= expected.count
    }
}

/// Lets the others' script through as echo under You and drops anything else said in the room.
private struct ScriptOnlyDecoder: MeetingTranscriptDecoding {
    let base: VoiceModelMeetingDecoder
    let script: Set<String>

    func acquire() async throws { try await base.acquire() }
    func release() async { await base.release() }

    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
        let text = try await base.transcribe(samples, track: track)
        guard track == .you else { return text }
        let words = MeetingAudioCheckCommandLine.tokens(text)
        let known = words.count { script.contains($0) }
        print(String(format: "microphone: %.1f s got past the acoustic guard, %d of %d words are the others'",
                     Double(samples.count) / 16_000, known, words.count))
        return known * 10 >= words.count * 7 ? text : ""
    }

    func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
        track == .you
            ? MeetingDecodedSegment(text: VoiceReading(try await transcribe(samples, track: track)))
            : try await base.transcribe(samples, after: earlier, track: track)
    }
}

/// The app's own system audio source without the microphone, for a shell that may not open one.
private final class OthersOnlyCapture: MeetingAudioCapturing, @unchecked Sendable {
    var onEvent: (@Sendable (MeetingAudioCaptureEvent) -> Void)?
    private let ring = MeetingAudioRingBuffer(capacity: 16_000 * 30, sampleRate: 16_000)
    private lazy var source = MeetingSystemSource(outputRing: ring) { [weak self] in self?.onEvent?($0) }

    func start(aecEnabled: Bool) async throws { source.start() }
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
