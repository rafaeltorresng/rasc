import Foundation
import RascCore

/// Identifies which audio track produced a meeting segment or transcript line. Not a guess at
/// who is speaking: that merged two people into one in up to a third of recorded calls with two,
/// and a wrong name is worse than Others.
enum MeetingSpeaker: String, Codable, Equatable, Sendable, CaseIterable {
    case you
    case others

    var displayName: String {
        switch self {
        case .you: "You"
        case .others: "Others"
        }
    }

    init(_ track: MeetingTrack) {
        switch track {
        case .you: self = .you
        case .others: self = .others
        }
    }

    var meetingTrack: MeetingTrack {
        switch self {
        case .you: .you
        case .others: .others
        }
    }
}

/// Reason a candidate `You` segment was dropped by `MeetingEchoGuard`.
enum MeetingEchoDropReason: String, Codable, Equatable, Sendable {
    case acousticCorrelation
    case energyRatio
    case textSimilarity
}

/// Structured result of evaluating a candidate segment against `MeetingEchoGuard`.
/// Never contains transcript text.
struct MeetingEchoEvaluation: Equatable, Sendable {
    let shouldDrop: Bool
    let reason: MeetingEchoDropReason?
    let correlation: Float?
    let energyRatio: Float?
    let textSimilarity: Double?
    /// The parts of the segment to transcribe when the rest is echo; `nil` for all of it.
    var ownParts: [Range<Int>]? = nil
    /// At this person's usual level and unlike anything the others said, so no text can make it an echo.
    var isOwnVoice = false
    /// The segment without the echo that could be taken out of it; `nil` when there was none.
    var samplesWithoutEcho: [Float]? = nil

    static let ownVoice = MeetingEchoEvaluation(
        shouldDrop: false, reason: nil, correlation: nil, energyRatio: nil, textSimilarity: nil, isOwnVoice: true
    )

    static let keep = MeetingEchoEvaluation(
        shouldDrop: false,
        reason: nil,
        correlation: nil,
        energyRatio: nil,
        textSimilarity: nil
    )
}

/// One segmented utterance produced by `MeetingSegmenter` for a single track.
struct MeetingSpeechSegment: Equatable, Sendable {
    let track: MeetingSpeaker
    let startMs: Int
    let endMs: Int
    let samples: [Float]
    let rms: Float
    let enqueuedAtMs: Int

    var durationMs: Int {
        max(0, endMs - startMs)
    }

    init(
        track: MeetingSpeaker,
        startMs: Int,
        endMs: Int,
        samples: [Float],
        rms: Float? = nil,
        enqueuedAtMs: Int = 0
    ) {
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.samples = samples
        self.rms = rms ?? MeetingSegmenter.rms(of: samples[...])
        self.enqueuedAtMs = enqueuedAtMs
    }

    func enqueued(atMs: Int) -> MeetingSpeechSegment {
        MeetingSpeechSegment(track: track, startMs: startMs, endMs: endMs, samples: samples, rms: rms, enqueuedAtMs: atMs)
    }

    /// The same moment, heard differently.
    func replacing(_ samples: [Float]) -> MeetingSpeechSegment {
        MeetingSpeechSegment(track: track, startMs: startMs, endMs: endMs, samples: samples, enqueuedAtMs: enqueuedAtMs)
    }

    /// From the first of `parts` to the last, with silence where the echo was.
    func keeping(_ parts: [Range<Int>], sampleRate: Int) -> MeetingSpeechSegment {
        guard let first = parts.first, let last = parts.last else { return self }
        var kept = [Float](repeating: 0, count: last.upperBound - first.lowerBound)
        for part in parts {
            kept.replaceSubrange(part.lowerBound - first.lowerBound..<part.upperBound - first.lowerBound, with: samples[part])
        }
        return MeetingSpeechSegment(
            track: track,
            startMs: startMs + first.lowerBound * 1_000 / sampleRate,
            endMs: startMs + last.upperBound * 1_000 / sampleRate,
            samples: kept,
            enqueuedAtMs: enqueuedAtMs
        )
    }
}

/// Output emitted by `MeetingTranscriber` after decoding, cleanup, and echo guarding.
struct MeetingTranscriptEmission: Equatable, Sendable {
    let track: MeetingSpeaker
    let startMs: Int
    let endMs: Int
    let text: String
    let decodeMs: Double
    let rtf: Double
    let droppedByEcho: Bool
    let echoReason: MeetingEchoDropReason?
    /// Replaces the line already emitted for this track and start time.
    let isRevision: Bool

    init(
        track: MeetingSpeaker,
        startMs: Int,
        endMs: Int,
        text: String,
        decodeMs: Double = 0,
        rtf: Double = 0,
        droppedByEcho: Bool = false,
        echoReason: MeetingEchoDropReason? = nil,
        isRevision: Bool = false
    ) {
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.decodeMs = decodeMs
        self.rtf = rtf
        self.droppedByEcho = droppedByEcho
        self.echoReason = echoReason
        self.isRevision = isRevision
    }
}

/// Abstraction over the local ASR engine so tests run deterministically without a Core ML pack.
protocol MeetingTranscriptDecoding: Sendable {
    func acquire() async throws
    func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String
    /// Transcribes `samples` together with the utterances heard just before it on the same track.
    func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment
    func release() async
}

extension MeetingTranscriptDecoding {
    func transcribe(_ samples: [Float], after earlier: [[Float]], track: MeetingSpeaker) async throws -> MeetingDecodedSegment {
        MeetingDecodedSegment(text: VoiceReading(try await transcribe(samples, track: track)))
    }
}

/// The words of one utterance, and a better reading of the ones before it (`nil` keeps what they had).
struct MeetingDecodedSegment: Equatable, Sendable {
    let text: VoiceReading
    var earlier: [VoiceReading?] = []
}

/// Aggregate numeric telemetry for a meeting transcription session.
/// Contains zero transcript text, note content, or audio.
struct MeetingTranscriptionMetrics: Equatable, Sendable {
    var totalSegments: Int = 0
    var decodedSegments: Int = 0
    var emittedYouSegments: Int = 0
    var emittedOthersSegments: Int = 0
    var emptyDecodedSegments: Int = 0
    var failedSegments: Int = 0
    var totalDecodeMs: Double = 0
    var totalAudioMs: Double = 0
    var maxDecodeMs: Double = 0
    var maxRTF: Double = 0
    var echo: MeetingEchoGuard.Metrics = .init()

    var averageDecodeMs: Double {
        decodedSegments > 0 ? totalDecodeMs / Double(decodedSegments) : 0
    }

    var averageRTF: Double {
        totalAudioMs > 0 ? totalDecodeMs / totalAudioMs : 0
    }
}
