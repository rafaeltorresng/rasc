import Foundation

public enum Track: String, Codable, Sendable, CaseIterable {
    case you
    case others

    public var displayName: String {
        switch self {
        case .you: "You"
        case .others: "Others"
        }
    }
}

public struct AudioChunk: Sendable {
    public let track: Track
    public let samples: [Float]
    public let startHostTimeNs: UInt64
    public let sampleRate: Double

    public init(track: Track, samples: [Float], startHostTimeNs: UInt64, sampleRate: Double = 16_000) {
        self.track = track
        self.samples = samples
        self.startHostTimeNs = startHostTimeNs
        self.sampleRate = sampleRate
    }
}

public struct SpeechSegment: Sendable, Equatable {
    public let track: Track
    public let startMs: Int
    public let endMs: Int
    public let enqueuedAtMs: Int
    public let samples: [Float]

    public var durationMs: Int { max(0, endMs - startMs) }

    public init(track: Track, startMs: Int, endMs: Int, enqueuedAtMs: Int = 0, samples: [Float]) {
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.enqueuedAtMs = enqueuedAtMs
        self.samples = samples
    }
}

public struct TranscriptLine: Sendable, Equatable {
    public let track: Track
    public let startMs: Int
    public let endMs: Int
    public let text: String
    public let droppedByEcho: Bool
    public let echoSimilarity: Double?

    public init(
        track: Track,
        startMs: Int,
        endMs: Int,
        text: String,
        droppedByEcho: Bool = false,
        echoSimilarity: Double? = nil
    ) {
        self.track = track
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.droppedByEcho = droppedByEcho
        self.echoSimilarity = echoSimilarity
    }

    public func formattedTimestamp() -> String {
        TimestampFormatter.mmss(milliseconds: startMs)
    }

    public func formattedLine() -> String {
        "[\(formattedTimestamp())] \(track.displayName): \(text)"
    }

    public func formattedEchoDroppedComment() -> String {
        let sim = String(format: "%.2f", echoSimilarity ?? 0)
        let safeText = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "-->", with: "-- >")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "<!-- echo-dropped [\(formattedTimestamp())] (sim=\(sim)): \(safeText) -->"
    }

    public func formattedForMarkdown() -> String {
        droppedByEcho ? formattedEchoDroppedComment() : formattedLine()
    }
}

public enum TimestampFormatter {
    public static func mmss(milliseconds: Int) -> String {
        let totalSeconds = max(0, milliseconds / 1000)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
