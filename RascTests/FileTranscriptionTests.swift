import AVFoundation
import Foundation
import os
import SQLite3
import Testing
@testable import Rasc
@testable import RascCore

/// Hears a numbered sentence in every utterance, and counts how the model is held and let go.
private actor FileDecoder: MeetingTranscriptDecoding {
    var acquired = 0
    var released = 0
    var heard: [Int] = []
    var failsToLoad = false
    var failsToRead = false
    private var interruptedLoads = 0

    func failLoading() { failsToLoad = true }
    func interruptLoading(times: Int) { interruptedLoads = times }
    func failReading() { failsToRead = true }

    func acquire() async throws {
        if failsToLoad { throw VoiceModel.PreparationError.unavailable }
        if interruptedLoads > 0 {
            interruptedLoads -= 1
            throw CancellationError()
        }
        acquired += 1
    }

    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
        if failsToRead { throw VoiceModel.PreparationError.unavailable }
        heard.append(samples.count)
        return "sentence \(heard.count)"
    }

    func release() async { released += 1 }
}

@MainActor
private final class Flag { var isOn = false }

@MainActor
struct FileTranscriptionTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "RascFileTranscriptionTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func make(_ decoder: FileDecoder) throws -> (FileTranscription, NoteRepository) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let repository = try NoteRepository(databaseURL: root.appending(path: "test.sqlite"))
        let files = FileTranscription(
            repository: repository, decoder: decoder,
            dictionaryLookupProvider: { _ in { _ in true } }, sleepNotifications: NotificationCenter()
        )
        return (files, repository)
    }

    /// Two bursts of a voiced tone, two seconds each, with pauses around them.
    private func wave(_ name: String, rate: Double = 44_100, channels: AVAudioChannelCount = 1, loud: Int = 0) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: name)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
        ])
        let frames = AVAudioFrameCount(rate * 8)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            let samples = try #require(buffer.floatChannelData?[channel])
            for frame in 0..<Int(frames) {
                let second = Double(frame) / rate
                let isSpeech = (1.0..<3.0).contains(second) || (5.0..<7.0).contains(second)
                samples[frame] = channel == loud && isSpeech ? Float(sin(second * 2 * .pi * 220)) * 0.3 : 0
            }
        }
        try file.write(from: buffer)
        return url
    }

    private func transcribe(_ url: URL, with files: FileTranscription) async {
        files.start(url)
        await files.waitUntilDone()
    }

    @Test
    func aStereoFileBecomesATranscriptNamedAfterItWithTimesInTheFile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = FileDecoder()
        let (files, repository) = try make(decoder)
        // Only the right channel has sound: mixing down must not drop it.
        await transcribe(try wave("Interview with Ana.wav", channels: 2, loud: 1), with: files)

        guard case let .saved(id) = files.phase else {
            Issue.record("not saved: \(files.phase)")
            return
        }
        #expect(try await repository.fetch(id: id)?.content == "Interview with Ana")
        let record = try #require(try await repository.fetchMeeting(noteID: id))
        #expect(record.fromFile && abs((record.duration ?? 0) - 8) < 0.1)
        let segments = try await repository.fetchMeetingSegments(noteID: id)
        #expect(segments.map(\.text) == ["sentence 1", "sentence 2"])
        #expect(segments.allSatisfy { $0.track == .others })
        #expect(abs(segments[0].startMs - 1_000) < 600 && abs(segments[1].startMs - 5_000) < 600)
        #expect(await decoder.released == 1)
        // The header may count a few samples more than decode.
        #expect(files.progress > 0.99)
    }

    /// Reading once held a shared thread while it waited, and enough files at once stopped every task.
    @Test func moreFilesThanProcessorsAreReadAtOnce() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try wave("many.wav", rate: 48_000)
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let lengths = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<count {
                group.addTask {
                    let reader = AudioFileReader(url: url)
                    _ = try await reader.open()
                    var samples = 0
                    while let piece = try await reader.read() { samples += piece.count }
                    return samples
                }
            }
            var lengths: [Int] = []
            for try await length in group { lengths.append(length) }
            return lengths
        }
        #expect(lengths.count == count)
        #expect(Set(lengths).count == 1 && lengths[0] > 0)
    }

    @Test
    func theFileIsReadInPiecesOfAboutASecond() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = AudioFileReader(url: try wave("pieces.wav", rate: 48_000))
        #expect(abs(try await reader.open() - 8) < 0.1)
        var total = 0, largest = 0
        while let piece = try await reader.read() {
            total += piece.count
            largest = max(largest, piece.count)
        }
        #expect(abs(total - 8 * 16_000) < 1_600)
        #expect(largest < 2 * 16_000)
    }

    @Test
    func filesThatGiveNoWordsSayWhyAndSaveNothing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (files, repository) = try make(FileDecoder())

        await transcribe(try wave("silence.wav", loud: -1), with: files)
        #expect(files.phase == .failed(.noWords))

        let junk = root.appending(path: "junk.mp3")
        try Data("not a recording".utf8).write(to: junk)
        await transcribe(junk, with: files)
        #expect(files.phase == .failed(.file(.unreadable)))

        await transcribe(try await videoWithoutSound(), with: files)
        #expect(files.phase == .failed(.file(.noSound)))

        #expect(try await repository.fetchAllNonDeleted().isEmpty)
    }

    @Test
    func aModelThatCannotLoadOrReadSavesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = FileDecoder()
        let (files, repository) = try make(decoder)
        let url = try wave("talk.wav")
        await decoder.failReading()
        await transcribe(url, with: files)
        #expect(files.phase == .failed(.transcription))
        await decoder.failLoading()
        await transcribe(url, with: files)
        #expect(files.phase == .failed(.model))
        #expect(try await repository.fetchAllNonDeleted().isEmpty)
    }

    /// A Mac short of memory can stop a load halfway; the file is not to blame.
    @Test
    func aModelLoadCutShortIsTriedAgain() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = FileDecoder()
        let (files, _) = try make(decoder)
        await decoder.interruptLoading(times: 1)
        await transcribe(try wave("talk.wav"), with: files)
        guard case .saved = files.phase else { Issue.record("not saved: \(files.phase)"); return }
    }

    @Test
    func itWaitsForAMeetingAndCancellingSavesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = FileDecoder()
        let (files, repository) = try make(decoder)
        let meeting = Flag()
        meeting.isOn = true
        files.isMeetingActive = { meeting.isOn }
        files.start(try wave("later.wav"))
        try await wait { files.isWaitingForMeeting }
        #expect(await decoder.acquired == 0)

        files.cancel()
        await files.waitUntilDone()
        #expect(files.phase == .cancelled)
        // The meeting holds the model, so it is not taken from it.
        #expect(await decoder.released == 0)
        #expect(try await repository.fetchAllNonDeleted().isEmpty)
    }

    @Test
    func itWaitsForADictationBeforeReadingAndBeforeLettingGoOfTheModel() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = FileDecoder()
        let (files, _) = try make(decoder)
        let voice = Flag()
        voice.isOn = true
        files.isVoiceBusy = { voice.isOn }
        files.start(try wave("after.wav"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(await decoder.acquired == 0)
        #expect(files.isRunning && !files.isWaitingForMeeting)

        voice.isOn = false
        await files.waitUntilDone()
        guard case .saved = files.phase else {
            Issue.record("not saved: \(files.phase)")
            return
        }
    }

    /// Makes the database refuse, or take again, the lines of a transcript, as a full disk would.
    private func database(_ sql: String) {
        var handle: OpaquePointer?
        #expect(sqlite3_open(root.appending(path: "test.sqlite").path, &handle) == SQLITE_OK)
        sqlite3_busy_timeout(handle, 5_000)
        #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
    }

    private func refuseSaving() {
        database("CREATE TRIGGER refuse BEFORE INSERT ON meeting_segments BEGIN SELECT RAISE(ABORT, 'full'); END")
    }

    @Test
    func aTranscriptThatCouldNotBeSavedIsNotReplacedByAnotherFile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (files, repository) = try make(FileDecoder())
        refuseSaving()
        await transcribe(try wave("first.wav"), with: files)
        #expect(files.phase == .failed(.notSaved))
        // What holds an update's relaunch and asks before quitting.
        #expect(files.holdsUnsaved && files.isOccupied)

        let second = try wave("second.wav")
        await transcribe(second, with: files)
        let model = MeetingWindowModel(
            session: StubMeetingSessionController(state: .idle), repository: repository, files: files
        )
        model.transcribe(second)
        await files.waitUntilDone()
        #expect(model.page == .file)
        #expect(files.fileName == "first.wav" && files.phase == .failed(.notSaved))

        database("DROP TRIGGER refuse")
        await files.saveBeforeQuitting()
        #expect(!files.isOccupied)
        guard case let .saved(id) = files.phase else {
            Issue.record("not saved: \(files.phase)")
            return
        }
        #expect(try await repository.fetch(id: id)?.content == "first")
    }

    @Test
    func aTranscriptThatCouldNotBeSavedCanBeGivenUp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (files, repository) = try make(FileDecoder())
        refuseSaving()
        await transcribe(try wave("talk.wav"), with: files)
        var ended = 0
        files.onEnded = { ended += 1 }
        // A quit that cannot save is not held up, and keeps the words.
        await files.saveBeforeQuitting()
        #expect(files.holdsUnsaved && ended == 1)

        files.discardUnsaved()
        #expect(!files.isOccupied && ended == 2)
        #expect(files.phase == .cancelled)
        #expect(try await repository.fetchAllNonDeleted().isEmpty)
    }

    @Test
    func quittingAsksWhatWouldBeLostOfAFileWithTheSafeAnswerFirst() {
        #expect(MeetingQuit.fileLoss(isRunning: false, holdsUnsaved: false, isSystemQuit: false) == nil)
        #expect(MeetingQuit.fileLoss(isRunning: true, holdsUnsaved: false, isSystemQuit: false) == .transcription)
        #expect(MeetingQuit.fileLoss(isRunning: true, holdsUnsaved: true, isSystemQuit: false) == .unsavedTranscript)
        #expect(MeetingQuit.fileLoss(isRunning: false, holdsUnsaved: true, isSystemQuit: false) == .unsavedTranscript)
        #expect(MeetingQuit.fileLoss(isRunning: true, holdsUnsaved: true, isSystemQuit: true) == nil)
        #expect(MeetingQuit.alert(for: .transcription).buttons.map(\.title) == [MeetingQuit.keep, MeetingQuit.stop])
        #expect(MeetingQuit.alert(for: .unsavedTranscript).buttons.map(\.title) == [MeetingQuit.keepOpen, MeetingQuit.quitAnyway])
    }

    @Test
    func aFileAskedForDuringAMeetingIsRefused() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let decoder = FileDecoder()
        let (files, repository) = try make(decoder)
        let session = StubMeetingSessionController()
        let model = MeetingWindowModel(session: session, repository: repository, files: files)
        session.enter(.recording)
        model.transcribe(try wave("during.wav"))
        #expect(model.page == .file && model.fileRefusal == FileTranscriptionCopy.duringMeeting)
        #expect(!files.isRunning)
        #expect(await decoder.acquired == 0)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }

    private func videoWithoutSound() async throws -> URL {
        let url = root.appending(path: "mute.mp4")
        let writer = try AVAssetWriter(url: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        #expect(adaptor.append(try #require(buffer), withPresentationTime: .zero))
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}
