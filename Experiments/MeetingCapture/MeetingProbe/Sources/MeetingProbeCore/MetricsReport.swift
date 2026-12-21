import Foundation

/// Structured session metrics report. Strictly contains NO transcript text or audio content.
public struct MetricsReport: Codable, Sendable, Equatable {
    public struct SegmentMetric: Codable, Sendable, Equatable {
        public let track: Track
        public let startMs: Int
        public let endMs: Int
        public let durationMs: Int
        public let decodeMs: Double
        public let rtf: Double
        public let queueLagMs: Double
        public let droppedByEcho: Bool

        public init(
            track: Track,
            startMs: Int,
            endMs: Int,
            durationMs: Int,
            decodeMs: Double,
            rtf: Double,
            queueLagMs: Double,
            droppedByEcho: Bool
        ) {
            self.track = track
            self.startMs = startMs
            self.endMs = endMs
            self.durationMs = durationMs
            self.decodeMs = decodeMs
            self.rtf = rtf
            self.queueLagMs = queueLagMs
            self.droppedByEcho = droppedByEcho
        }
    }

    public struct TrackCounts: Codable, Sendable, Equatable {
        public let you: Int
        public let others: Int

        public init(you: Int, others: Int) {
            self.you = you
            self.others = others
        }
    }

    public struct RingBufferOverflows: Codable, Sendable, Equatable {
        public let mic: UInt64
        public let system: UInt64
        public var total: UInt64 { mic + system }

        public init(mic: UInt64, system: UInt64) {
            self.mic = mic
            self.system = system
        }
    }

    public let startISO: String
    public let endISO: String
    public let durationSeconds: Double
    public let aecEnabled: Bool
    public let maxMinutes: Int
    public let keepAudio: Bool
    public let vadMode: String
    public let totalSegments: Int
    public let segmentsByTrack: TrackCounts
    public let perSegmentMetrics: [SegmentMetric]
    public let peakMemoryMB: Double
    public let avgCpuPercent: Double
    public let maxCpuPercent: Double
    public let zeroFilledSystemBuffers: UInt64
    public let ringBufferOverflows: RingBufferOverflows
    public let echoDrops: Int
    public let silentTapAlertTriggered: Bool
    public let micDeviceChanges: Int
    public let energyNote: String
    public let warnings: [String: Int]
    public let errors: [String: Int]

    public init(
        startISO: String,
        endISO: String,
        durationSeconds: Double,
        aecEnabled: Bool,
        maxMinutes: Int,
        keepAudio: Bool,
        vadMode: String,
        totalSegments: Int,
        segmentsByTrack: TrackCounts,
        perSegmentMetrics: [SegmentMetric],
        peakMemoryMB: Double,
        avgCpuPercent: Double,
        maxCpuPercent: Double,
        zeroFilledSystemBuffers: UInt64,
        ringBufferOverflows: RingBufferOverflows,
        echoDrops: Int,
        silentTapAlertTriggered: Bool,
        micDeviceChanges: Int,
        energyNote: String = "skipped: powermetrics unavailable or requires root",
        warnings: [String: Int] = [:],
        errors: [String: Int] = [:]
    ) {
        self.startISO = startISO
        self.endISO = endISO
        self.durationSeconds = durationSeconds
        self.aecEnabled = aecEnabled
        self.maxMinutes = maxMinutes
        self.keepAudio = keepAudio
        self.vadMode = vadMode
        self.totalSegments = totalSegments
        self.segmentsByTrack = segmentsByTrack
        self.perSegmentMetrics = perSegmentMetrics
        self.peakMemoryMB = peakMemoryMB
        self.avgCpuPercent = avgCpuPercent
        self.maxCpuPercent = maxCpuPercent
        self.zeroFilledSystemBuffers = zeroFilledSystemBuffers
        self.ringBufferOverflows = ringBufferOverflows
        self.echoDrops = echoDrops
        self.silentTapAlertTriggered = silentTapAlertTriggered
        self.micDeviceChanges = micDeviceChanges
        self.energyNote = energyNote
        self.warnings = warnings
        self.errors = errors
    }

    public func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

public enum MarkdownTranscriptFormatter {
    public static func header(
        startISO: String,
        aecEnabled: Bool,
        vadMode: String
    ) -> String {
        [
            "# Meeting Probe Transcript (partial)",
            "",
            "- **Started:** \(startISO)",
            "- **AEC:** \(aecEnabled ? "on" : "off")",
            "- **VAD:** \(vadMode)",
            "",
            "## Transcript",
            "",
            ""
        ].joined(separator: "\n")
    }

    public static func format(
        startISO: String,
        durationSeconds: Double,
        aecEnabled: Bool,
        vadMode: String,
        lines: [TranscriptLine]
    ) -> String {
        let sorted = lines.sorted {
            if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
            return $0.track.rawValue < $1.track.rawValue
        }
        let keptCount = sorted.count { !$0.droppedByEcho }
        let droppedCount = sorted.count - keptCount
        let duration = TimestampFormatter.mmss(milliseconds: Int((durationSeconds * 1_000).rounded()))

        var out: [String] = []
        out.append("# Meeting Probe Transcript")
        out.append("")
        out.append("- **Started:** \(startISO)")
        out.append("- **Duration:** \(duration) (\(String(format: "%.1f", durationSeconds)) s)")
        out.append("- **AEC:** \(aecEnabled ? "on" : "off")")
        out.append("- **VAD:** \(vadMode)")
        out.append("- **Segments:** \(keptCount) kept, \(droppedCount) dropped as echo")
        out.append("")
        out.append("## Transcript")
        out.append("")
        if sorted.isEmpty {
            out.append("_No speech segments captured._")
        } else {
            for line in sorted {
                out.append(line.formattedForMarkdown())
            }
        }
        out.append("")
        return out.joined(separator: "\n")
    }
}

/// Incrementally writes each emitted transcript line (including `echo-dropped` HTML comments)
/// to `<stamp>-meeting.md.partial` and flushes immediately so a crash does not lose the call.
public final class PartialTranscriptWriter: @unchecked Sendable {
    public let url: URL
    private let fileHandle: FileHandle
    private let lock = NSLock()
    private var closed = false

    public init(url: URL, startISO: String, aecEnabled: Bool, vadMode: String) throws {
        self.url = url
        let header = MarkdownTranscriptFormatter.header(
            startISO: startISO,
            aecEnabled: aecEnabled,
            vadMode: vadMode
        )
        let data = Data(header.utf8)
        FileManager.default.createFile(atPath: url.path, contents: data)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try? handle.synchronize()
        self.fileHandle = handle
    }

    public func append(_ line: TranscriptLine) {
        let entry = line.formattedForMarkdown() + "\n"
        guard let data = entry.data(using: .utf8) else { return }
        lock.withLock {
            guard !closed else { return }
            try? fileHandle.write(contentsOf: data)
            try? fileHandle.synchronize()
        }
    }

    public func closeAndRemove() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            try? fileHandle.synchronize()
            try? fileHandle.close()
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func closeKeepingFile() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            try? fileHandle.synchronize()
            try? fileHandle.close()
        }
    }
}
