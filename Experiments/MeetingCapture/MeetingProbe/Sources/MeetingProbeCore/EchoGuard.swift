import Foundation

/// Pure filter that drops a `You` transcript segment when its time range overlaps
/// one or more `Others` segments and its normalized text is >= `similarityThreshold`
/// similar to the **concatenated** `Others` text across the overlapping window.
///
/// Similarity formula:
///   1. Normalize both strings: Unicode compatibility lowercase, fold diacritics,
///      keep only letters, digits, and whitespace, collapse runs of whitespace to
///      a single space, trim ends.
///   2. Collect all non-dropped `Others` segments overlapping the `You` segment
///      (with `overlapToleranceMs` slack on both ends), sorted chronologically,
///      and concatenate their normalized texts with a single space.
///   3. Compute normalized Levenshtein similarity:
///        similarity(a, b) = 1.0 - (levenshteinDistance(a, b) / max(a.count, b.count))
///      Empty strings return 0.0.
public struct EchoGuard: Sendable {
    public struct Evaluation: Sendable, Equatable {
        public let shouldDrop: Bool
        public let similarity: Double

        public init(shouldDrop: Bool, similarity: Double) {
            self.shouldDrop = shouldDrop
            self.similarity = similarity
        }
    }

    public let similarityThreshold: Double
    public let overlapToleranceMs: Int
    public private(set) var dropCount: Int = 0

    public init(similarityThreshold: Double = 0.8, overlapToleranceMs: Int = 500) {
        self.similarityThreshold = similarityThreshold
        self.overlapToleranceMs = max(0, overlapToleranceMs)
    }

    /// Evaluates a candidate segment against the concatenated overlapping `Others` text.
    public func evaluate(candidate: TranscriptLine, against othersSegments: [TranscriptLine]) -> Evaluation {
        guard candidate.track == .you else {
            return Evaluation(shouldDrop: false, similarity: 0)
        }
        let normYou = Self.normalize(candidate.text)
        guard !normYou.isEmpty else {
            return Evaluation(shouldDrop: false, similarity: 0)
        }

        let overlapping = othersSegments
            .filter { other in
                other.track == .others
                    && !other.droppedByEcho
                    && (candidate.startMs - overlapToleranceMs) < other.endMs
                    && (other.startMs - overlapToleranceMs) < candidate.endMs
            }
            .sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }

        guard !overlapping.isEmpty else {
            return Evaluation(shouldDrop: false, similarity: 0)
        }

        let concatenatedOthers = overlapping
            .map { Self.normalize($0.text) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard !concatenatedOthers.isEmpty else {
            return Evaluation(shouldDrop: false, similarity: 0)
        }

        let similarity = Self.normalizedSimilarity(normYou, concatenatedOthers)
        return Evaluation(shouldDrop: similarity >= similarityThreshold, similarity: similarity)
    }

    /// Convenience boolean wrapper around `evaluate`.
    public func isEcho(candidate: TranscriptLine, against othersSegments: [TranscriptLine]) -> Bool {
        evaluate(candidate: candidate, against: othersSegments).shouldDrop
    }

    /// Evaluates `candidate`, increments `dropCount` if dropped, and returns the evaluation result.
    public mutating func checkAndRecord(candidate: TranscriptLine, against othersSegments: [TranscriptLine]) -> Evaluation {
        let result = evaluate(candidate: candidate, against: othersSegments)
        if result.shouldDrop {
            dropCount += 1
        }
        return result
    }

    /// Convenience mutating wrapper returning `true` when `candidate` is dropped as echo.
    public mutating func shouldDrop(candidate: TranscriptLine, against othersSegments: [TranscriptLine]) -> Bool {
        checkAndRecord(candidate: candidate, against: othersSegments).shouldDrop
    }

    public static func normalize(_ text: String) -> String {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
        var out = ""
        out.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        if out.last == " " { out.removeLast() }
        return out
    }

    /// 1 - (Levenshtein edit distance / max length), in [0, 1].
    public static func normalizedSimilarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1 }
        let lhs = Array(a.unicodeScalars)
        let rhs = Array(b.unicodeScalars)
        let longest = max(lhs.count, rhs.count)
        var prev = Array(0...rhs.count)
        var curr = Array(repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            curr[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        return 1.0 - (Double(prev[rhs.count]) / Double(longest))
    }
}
