import AVFoundation
import FluidAudio
import Foundation
import os
import Testing
@testable import Rasc
@testable import RascCore

/// Word error, time and peak memory of one recording, through **Transcribe File…** or through the meeting
/// pipeline. It runs only when asked, with a model on this Mac and a temporary database, in the package that
/// `Scripts/test-domain.py` makes, one process per run so that the peak is that run's:
///
///     RASC_FILE_BENCH_AUDIO=talk.wav RASC_FILE_BENCH_TEXT=talk.txt RASC_FILE_BENCH_PATH=file|meeting \
///     RASC_FILE_BENCH_MODEL=folder swift test --package-path .derivedData/DomainVerification --filter FileTranscriptionBench
///
/// The meeting path needs 16 kHz mono audio. Only counts are printed, never words.
struct FileTranscriptionBenchTests {
    private static let environment = ProcessInfo.processInfo.environment
    private static func value(_ name: String) -> String? { environment["RASC_FILE_BENCH_" + name] }

    @Test(.enabled(if: ["AUDIO", "TEXT", "PATH", "MODEL"].allSatisfy { environment["RASC_FILE_BENCH_" + $0] != nil }))
    @MainActor
    func oneRecording() async throws {
        let audio = URL(fileURLWithPath: Self.value("AUDIO")!)
        let reference = Self.tokens(try String(contentsOfFile: Self.value("TEXT")!, encoding: .utf8))
        let models = try await AsrModels.loadLocalOnly(
            from: URL(fileURLWithPath: Self.value("MODEL")!), version: .fluidParakeetPro
        )
        let manager = VoiceRecordingTranscription.makeManager()
        try await manager.initialize(models: models)
        let decoder = Decoder(manager: manager)
        // Compiles and warms the model, so that no run pays for it.
        _ = try await decoder.transcribe([Float](repeating: 0, count: 16_000), track: .others)

        let before = Self.footprint()
        let peak = OSAllocatedUnfairLock(initialState: before)
        let sampler = Task.detached {
            while !Task.isCancelled {
                let now = Self.footprint()
                peak.withLock { $0 = max($0, now) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        let start = ContinuousClock.now
        let text = Self.value("PATH") == "file"
            ? try await Self.throughTheFile(audio, decoder: decoder)
            : try await Self.throughAMeeting(audio, decoder: decoder)
        let seconds = Double(start.duration(to: .now).components.seconds)
            + Double(start.duration(to: .now).components.attoseconds) / 1e18
        sampler.cancel()

        let heard = Self.tokens(text)
        let errors = Self.distance(reference, heard)
        let file = try AVAudioFile(forReading: audio)
        print(String(
            format: "bench %@ %@: audio %.0f s, time %.1f s, word error %.2f%% (%d/%d), memory %d MB before, %d MB peak",
            Self.value("PATH")!, audio.lastPathComponent, Double(file.length) / file.fileFormat.sampleRate, seconds,
            100 * Double(errors) / Double(max(1, reference.count)), errors, reference.count,
            before / 1_000_000, peak.withLock { $0 } / 1_000_000
        ))
    }

    private actor Decoder: MeetingTranscriptDecoding {
        let manager: AsrManager
        init(manager: AsrManager) { self.manager = manager }
        func acquire() async throws {}
        func release() async {}
        func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
            try await transcribe(samples, after: [], track: track).text.text
        }
        func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
            var prepared = samples
            if prepared.count < 16_000 { prepared += repeatElement(0, count: 16_000 - prepared.count) }
            return try await VoiceRecordingTranscription.transcribe(
                prepared, after: earlier, decode: VoiceRecordingTranscription.decoder(manager)
            )
        }
    }

    @MainActor
    private static func throughTheFile(_ audio: URL, decoder: Decoder) async throws -> String {
        let database = FileManager.default.temporaryDirectory.appending(path: "rasc-file-bench-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: database.path + suffix) }
        }
        let repository = try NoteRepository(databaseURL: database)
        let files = FileTranscription(repository: repository, decoder: decoder, sleepNotifications: NotificationCenter())
        files.start(audio)
        await files.waitUntilDone()
        guard case let .saved(id) = files.phase else { return "" }
        return try await repository.fetchMeetingSegments(noteID: id).map(\.text).joined(separator: " ")
    }

    private static func throughAMeeting(_ audio: URL, decoder: Decoder) async throws -> String {
        let heard = OSAllocatedUnfairLock(initialState: [Int: String]())
        let transcriber = MeetingTranscriber(decoder: decoder, onEmission: { line in
            heard.withLock { $0[line.startMs] = line.text }
        })
        try await transcriber.start()
        let file = try AVAudioFile(forReading: audio, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 3_200))
        var position = 0
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: 3_200)
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { break }
            position += Int(buffer.frameLength)
            let now = position / 16
            await transcriber.pushAudio(
                Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))), track: .others, enqueuedAtMs: now
            )
            await transcriber.processReady(nowMs: now)
        }
        await transcriber.flush(nowMs: position / 16)
        return heard.withLock { $0.sorted { $0.key < $1.key }.map(\.value).joined(separator: " ") }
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

    nonisolated private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
