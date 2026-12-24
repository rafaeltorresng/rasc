import Foundation

/// What the person typed about a meeting, and when each line of it was first written.
///
/// The text is the source of truth. The times sit beside it: they are worked out from how the text changes, and
/// losing them never loses a word. The rules:
/// - A line gets the meeting's time when its first character is typed. A line pasted alone counts as typed.
/// - Several lines pasted at once were written somewhere else: they get no time until something is typed in them.
/// - Editing keeps the first time. Emptying a line and writing in it again is a new note.
/// - Both halves of a split line keep its time, and joined lines keep the earlier one.
/// - A line that leaves and comes back unchanged (moved, or brought back by Undo) gets its own time back.
/// - Nothing gets a time outside the meeting. Meeting time stands still while paused.
public struct MeetingNotes: Equatable, Sendable {
    public private(set) var text: String
    /// One for each line of `text`, in milliseconds of meeting time.
    public private(set) var times: [Int64?]

    /// Lines as they were before they were cut, shortened or joined, newest last.
    private var remembered: [(text: String, time: Int64?)] = []
    /// Lines the last edit brought in whole. A move can arrive as a copy first and a deletion after.
    private var justInserted: Set<String> = []
    private static let mostRemembered = 400

    public init(text: String = "", times: [Int: Int64] = [:]) {
        self.text = text
        let lines = Self.lines(of: text)
        self.times = lines.indices.map { Self.isBlank(lines[$0].text) ? nil : times[$0] }
    }

    public static func == (left: Self, right: Self) -> Bool { left.text == right.text && left.times == right.times }

    /// The lines that have a time, for storing.
    public var timeByLine: [Int: Int64] {
        Dictionary(uniqueKeysWithValues: times.enumerated().compactMap { line, time in time.map { (line, $0) } })
    }

    public struct Line: Equatable, Sendable {
        public let text: String
        /// UTF-16 offsets in the whole text, without the line break.
        public let range: Range<Int>
    }

    public static func lines(of text: String) -> [Line] {
        var lines: [Line] = []
        var start = 0
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let end = start + line.utf16.count
            lines.append(Line(text: String(line), range: start..<end))
            let next = line.endIndex
            start = end + (next < text.endIndex ? text[next].utf16.count : 0)
        }
        return lines
    }

    /// Takes the whole new text, as an editor reports it. `now` is `nil` when no meeting is being heard.
    public mutating func edit(to newText: String, atMs now: Int64?) {
        guard newText != text else { return }
        let edit = Edit(from: Array(text.utf16), to: Array(newText.utf16))
        let old = Self.lines(of: text)
        let new = Self.lines(of: newText)
        let origins = new.map { edit.origins(of: $0, in: old) }
        let isUnchanged = zip(new, origins).map { line, origins in
            origins.count == 1 && old[origins[0]].text == line.text
        }

        // What this edit takes away or changes is remembered before anything asks for it.
        let survivors = Set(zip(origins, isUnchanged).filter(\.1).map { $0.0[0] })
        var altered: [(text: String, time: Int64?)] = []
        if !edit.removed.isEmpty {
            for (index, line) in old.enumerated() where !Self.isBlank(line.text) && !survivors.contains(index)
                && line.range.lowerBound <= edit.removed.upperBound && line.range.upperBound >= edit.removed.lowerBound {
                altered.append((line.text, times[index]))
            }
            remembered.append(contentsOf: altered)
            remembered.removeFirst(max(0, remembered.count - Self.mostRemembered))
        }

        let inserted = Self.lines(of: edit.insertedText)
        let isBlock = inserted.count { !Self.isBlank($0.text) } > 1
        let staysInOneLine = inserted.count == 1 && !edit.removedText.contains(where: \.isNewline)
        var newTimes: [Int64?] = []
        var arrived: Set<String> = []
        for (index, line) in new.enumerated() {
            guard !Self.isBlank(line.text) else { newTimes.append(nil); continue }
            let from = origins[index]
            if isUnchanged[index] { newTimes.append(times[from[0]]); continue }
            if inserted.count > 1 || (from.isEmpty && edit.inserted.count > 1), let known = recall(line.text) {
                newTimes.append(known)
                continue
            }
            var kept = from.compactMap { times[$0] }.min()
            var isEdit = !from.isEmpty
            if from.isEmpty, staysInOneLine, let same = old.firstIndex(where: { $0.range.contains(edit.removed.lowerBound) }) {
                // Every word of the line was typed over: autocorrection does this too.
                kept = times[same]
                isEdit = true
            }
            if kept == nil, !isBlock, edit.writes(in: line) { kept = now }
            if !isEdit { arrived.insert(line.text) }
            newTimes.append(kept)
        }
        for line in altered where justInserted.contains(line.text) {
            if let index = new.lastIndex(where: { $0.text == line.text }) { newTimes[index] = line.time }
        }
        text = newText
        times = newTimes
        justInserted = arrived
    }

    /// The time a line had before it left. The outer `nil` means it was never here.
    private mutating func recall(_ line: String) -> Int64?? {
        guard let index = remembered.lastIndex(where: { $0.text == line }) else { return nil }
        return .some(remembered.remove(at: index).time)
    }

    static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
}

/// One stretch of text replaced by another: what every edit of a text amounts to.
private struct Edit {
    let old: [UInt16]
    let new: [UInt16]
    let removed: Range<Int>
    let inserted: Range<Int>

    init(from old: [UInt16], to new: [UInt16]) {
        self.old = old
        self.new = new
        let shorter = min(old.count, new.count)
        var start = 0
        while start < shorter, old[start] == new[start] { start += 1 }
        var tail = 0
        while tail < shorter - start, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        var removed = start..<(old.count - tail)
        var inserted = start..<(new.count - tail)
        // "foo\n" put before "far" also reads as "oo\nf" put inside it. Whole lines are the likelier story.
        if removed.isEmpty != inserted.isEmpty {
            let longer = removed.isEmpty ? new : old
            let changed = removed.isEmpty ? inserted : removed
            let breaksHere = longer[changed.lowerBound] == Self.lineFeed
            let startsLine = { (at: Int) in at == 0 || longer[at - 1] == Self.lineFeed }
            if !breaksHere, !startsLine(changed.lowerBound), longer[changed].contains(Self.lineFeed) {
                var slide = 0
                while changed.lowerBound - slide > 0,
                      longer[changed.lowerBound - slide - 1] == longer[changed.upperBound - slide - 1] {
                    slide += 1
                    if startsLine(changed.lowerBound - slide) {
                        removed = (removed.lowerBound - slide)..<(removed.upperBound - slide)
                        inserted = (inserted.lowerBound - slide)..<(inserted.upperBound - slide)
                        break
                    }
                }
            }
        }
        self.removed = removed
        self.inserted = inserted
    }

    private static let lineFeed: UInt16 = 0x0A

    var insertedText: String { String(decoding: new[inserted], as: UTF16.self) }
    var removedText: String { String(decoding: old[removed], as: UTF16.self) }

    /// The old lines whose words are still in this one: at most the one before the edit and the one after it.
    func origins(of line: MeetingNotes.Line, in lines: [MeetingNotes.Line]) -> [Int] {
        let moved = old.count - new.count
        let before = line.range.lowerBound..<max(line.range.lowerBound, min(line.range.upperBound, inserted.lowerBound))
        let after = min(line.range.upperBound, max(line.range.lowerBound, inserted.upperBound))..<line.range.upperBound
        var found: [Int] = []
        for (part, offset) in [(before, 0), (after, moved)] where hasWords(part) {
            let at = part.lowerBound + offset
            if let index = lines.firstIndex(where: { $0.range.contains(at) }), !found.contains(index) { found.append(index) }
        }
        return found
    }

    func writes(in line: MeetingNotes.Line) -> Bool { hasWords(line.range.clamped(to: inserted)) }

    private func hasWords(_ range: Range<Int>) -> Bool {
        !MeetingNotes.isBlank(String(decoding: new[range], as: UTF16.self))
    }
}
