import Foundation

/// Pure filter that drops a `You` transcript segment when its time range overlaps
/// an `Others` segment and its normalized text is >= `similarityThreshold` similar.
///
/// Similarity formula:
///   1. Normalize both strings: Unicode compatibility lowercase, fold diacritics,
///      keep only letters, digits, and whitespace, collapse runs of whitespace to
///      a single space, trim ends.
///   2. Compute normalized Levenshtein similarity:
///        similarity(a, b) = 1.0 - (levenshteinDistance(a, b) / max(a.count, b.count))
///      Empty strings return 0.0.
///   3. Overlap check (with acoustic slack for speakers without headphones):
///        you.startMs - overlapToleranceMs < others.endMs &&
///        others.startMs - overlapToleranceMs < you.endMs
public struct EchoGuard: Sendable {
    public let similarityThreshold: Double
    public let overlapToleranceMs: Int
    public private(set) var dropCount: Int = 0

    public init(similarityThreshold: Double = 0.8, overlapToleranceMs: Int = 500) {
        self.similarityThreshold = similarityThreshold
        self.overlapToleranceMs = max(0, overlapToleranceMs)
    }

    /// Evaluates whether `candidate` (a `.you` segment) is acoustic echo of any segment in `othersSegments`.
    public func isEcho(candidate: TranscriptLine, against othersSegments: [TranscriptLine]) -> Bool {
        guard candidate.track == .you else { return false }
        let normYou = Self.normalize(candidate.text)
        guard !normYou.isEmpty else { return false }

        for other in othersSegments where other.track == .others && !other.droppedByEcho {
            let overlaps = (candidate.startMs - overlapToleranceMs) < other.endMs
                && (other.startMs - overlapToleranceMs) < candidate.endMs
            guard overlaps else { continue }

            let normOther = Self.normalize(other.text)
            guard !normOther.isEmpty else { continue }

            if Self.normalizedSimilarity(normYou, normOther) >= similarityThreshold {
                return true
            }
        }
        return false
    }

    /// Returns `true` and increments `dropCount` if `candidate` should be dropped as echo.
    public mutating func shouldDrop(candidate: TranscriptLine, against othersSegments: [TranscriptLine]) -> Bool {
        if isEcho(candidate: candidate, against: othersSegments) {
            dropCount += 1
            return true
        }
        return false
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
