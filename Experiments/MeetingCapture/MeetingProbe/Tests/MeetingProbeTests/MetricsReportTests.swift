import Foundation
import MeetingProbeCore
import Testing

@Suite("MetricsReport")
struct MetricsReportTests {
    @Test("Encodes valid JSON with strictly no transcript text fields")
    func encodesWithoutTextFields() throws {
        let report = MetricsReport(
            startISO: "2026-12-21T15:00:00Z",
            endISO: "2026-12-21T15:10:00Z",
            durationSeconds: 600.0,
            aecEnabled: true,
            maxMinutes: 240,
            keepAudio: false,
            vadMode: "adaptive-energy",
            totalSegments: 2,
            segmentsByTrack: .init(you: 1, others: 1),
            perSegmentMetrics: [
                .init(track: .you, startMs: 1_000, endMs: 4_000, durationMs: 3_000, decodeMs: 180.5, rtf: 0.06, queueLagMs: 12.0, droppedByEcho: false),
                .init(track: .others, startMs: 5_000, endMs: 9_000, durationMs: 4_000, decodeMs: 220.0, rtf: 0.055, queueLagMs: 8.0, droppedByEcho: false),
            ],
            peakMemoryMB: 412.3,
            avgCpuPercent: 6.4,
            maxCpuPercent: 18.2,
            zeroFilledSystemBuffers: 5,
            ringBufferOverflows: .init(mic: 0, system: 0),
            echoDrops: 0,
            silentTapAlertTriggered: false,
            micDeviceChanges: 0
        )

        let data = try report.encodedJSON()
        let jsonObject = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(jsonObject != nil)

        // Verify no forbidden text keys exist anywhere in the encoded JSON.
        let forbiddenKeys: Set<String> = ["text", "transcript", "content", "audio", "samples", "line", "lines"]
        func assertNoForbiddenKeys(in value: Any) {
            if let dict = value as? [String: Any] {
                for (k, v) in dict {
                    #expect(!forbiddenKeys.contains(k.lowercased()), "Unexpected text-bearing key: \(k)")
                    assertNoForbiddenKeys(in: v)
                }
            } else if let array = value as? [Any] {
                for item in array { assertNoForbiddenKeys(in: item) }
            }
        }
        assertNoForbiddenKeys(in: jsonObject!)

        let decoded = try JSONDecoder().decode(MetricsReport.self, from: data)
        #expect(decoded == report)
    }

    @Test("Markdown formatter orders chronologically and audits echo-dropped lines as HTML comments")
    func markdownOrderingAndEchoComment() {
        let md = MarkdownTranscriptFormatter.format(
            startISO: "2026-12-21T15:00:00Z",
            durationSeconds: 125.0,
            aecEnabled: true,
            vadMode: "adaptive-energy",
            lines: [
                TranscriptLine(track: .you, startMs: 12_000, endMs: 14_000, text: "Second line"),
                TranscriptLine(track: .others, startMs: 5_000, endMs: 8_000, text: "First line"),
                TranscriptLine(
                    track: .you,
                    startMs: 5_100,
                    endMs: 8_100,
                    text: "First line --> safe",
                    droppedByEcho: true,
                    echoSimilarity: 0.94
                ),
            ]
        )
        #expect(md.contains("[00:05] Others: First line"))
        #expect(md.contains("<!-- echo-dropped [00:05] (sim=0.94): First line -- > safe -->"))
        #expect(md.contains("[00:12] You: Second line"))
        #expect(md.contains("2 kept, 1 dropped as echo"))
    }

    @Test("PartialTranscriptWriter flushes lines incrementally and removes file on clean close")
    func partialTranscriptWriterLifecycle() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meeting-probe-partial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let partialURL = tempDir.appendingPathComponent("test-meeting.md.partial")
        let writer = try PartialTranscriptWriter(
            url: partialURL,
            startISO: "2026-12-21T15:00:00Z",
            aecEnabled: true,
            vadMode: "adaptive-energy"
        )

        writer.append(TranscriptLine(track: .others, startMs: 2_000, endMs: 4_000, text: "Hello team"))
        writer.append(TranscriptLine(
            track: .you,
            startMs: 2_100,
            endMs: 4_100,
            text: "Hello team",
            droppedByEcho: true,
            echoSimilarity: 1.0
        ))

        let midContent = try String(contentsOf: partialURL, encoding: .utf8)
        #expect(midContent.contains("[00:02] Others: Hello team"))
        #expect(midContent.contains("<!-- echo-dropped [00:02] (sim=1.00): Hello team -->"))

        writer.closeAndRemove()
        #expect(!FileManager.default.fileExists(atPath: partialURL.path))
    }
}
