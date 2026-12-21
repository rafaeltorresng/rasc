import Darwin
import Dispatch
import Foundation
import MeetingProbeCore

/// Thread-safe counter bag for warnings, errors, and device-change events (counts/codes only, no text).
final class ProbeCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var warnings: [String: Int] = [:]
    private var errors: [String: Int] = [:]
    private var micDeviceChanges: Int = 0

    func warn(_ code: String) {
        lock.withLock { warnings[code, default: 0] += 1 }
    }

    func error(_ code: String) {
        lock.withLock { errors[code, default: 0] += 1 }
    }

    func recordMicDeviceChange() {
        lock.withLock { micDeviceChanges += 1 }
    }

    func snapshot() -> (warnings: [String: Int], errors: [String: Int], micDeviceChanges: Int) {
        lock.withLock { (warnings, errors, micDeviceChanges) }
    }
}

/// Async queue bridging capture/segmenter to the single serial `MeetingTranscriber`.
private actor SegmentQueue {
    private let transcriber: MeetingTranscriber
    private let counters: ProbeCounters
    private let sessionStart: ContinuousClock.Instant
    private var echoGuard = EchoGuard(similarityThreshold: 0.8, overlapToleranceMs: 500)
    private var lines: [TranscriptLine] = []
    private var segmentMetrics: [MetricsReport.SegmentMetric] = []
    private var recentOthers: [TranscriptLine] = []
    private var pending: [SpeechSegment] = []
    private var workerTask: Task<Void, Never>?

    init(transcriber: MeetingTranscriber, counters: ProbeCounters, sessionStart: ContinuousClock.Instant) {
        self.transcriber = transcriber
        self.counters = counters
        self.sessionStart = sessionStart
    }

    func enqueue(_ segments: [SpeechSegment]) {
        guard !segments.isEmpty else { return }
        pending.append(contentsOf: segments)
        if workerTask == nil {
            workerTask = Task { await self.drainLoop() }
        }
    }

    func finish() async -> (lines: [TranscriptLine], metrics: [MetricsReport.SegmentMetric], echoDrops: Int) {
        if let workerTask {
            await workerTask.value
        } else if !pending.isEmpty {
            await drainLoop()
        }
        return (lines, segmentMetrics, echoGuard.dropCount)
    }

    private func drainLoop() async {
        while !pending.isEmpty {
            let segment = pending.removeFirst()
            let nowMs = Self.elapsedMs(since: sessionStart)
            let queueLagMs = max(0, Double(nowMs - segment.enqueuedAtMs))

            do {
                let result = try await transcriber.transcribe(segment)
                let cleaned = result.text
                var droppedByEcho = false

                if !cleaned.isEmpty {
                    let candidate = TranscriptLine(
                        track: segment.track,
                        startMs: segment.startMs,
                        endMs: segment.endMs,
                        text: cleaned,
                        droppedByEcho: false
                    )
                    if segment.track == .you && echoGuard.shouldDrop(candidate: candidate, against: recentOthers) {
                        droppedByEcho = true
                        let dropped = TranscriptLine(
                            track: segment.track,
                            startMs: segment.startMs,
                            endMs: segment.endMs,
                            text: cleaned,
                            droppedByEcho: true
                        )
                        lines.append(dropped)
                    } else {
                        lines.append(candidate)
                        if segment.track == .others {
                            recentOthers.append(candidate)
                            // Keep only recent 2 minutes of Others lines for bounded EchoGuard checks.
                            let cutoff = segment.endMs - 120_000
                            recentOthers.removeAll { $0.endMs < cutoff }
                        }
                        let formatted = candidate.formattedLine()
                        print(formatted)
                        fflush(stdout)
                    }
                }

                segmentMetrics.append(
                    MetricsReport.SegmentMetric(
                        track: segment.track,
                        startMs: segment.startMs,
                        endMs: segment.endMs,
                        durationMs: segment.durationMs,
                        decodeMs: result.decodeMs,
                        rtf: result.rtf,
                        queueLagMs: queueLagMs,
                        droppedByEcho: droppedByEcho
                    )
                )
            } catch {
                counters.error("transcribe_failed")
                fputs("[MeetingProbe] Error transcribing \(segment.track.rawValue) segment.\n", stderr)
            }
        }
        workerTask = nil
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let d = start.duration(to: .now)
        return Int(Double(d.components.seconds) * 1_000.0 + Double(d.components.attoseconds) / 1e15)
    }
}

final class ShutdownFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false
    private var continuation: CheckedContinuation<String, Never>?

    var isTriggered: Bool {
        lock.withLock { requested }
    }

    func wait() async -> String {
        await withCheckedContinuation { cont in
            lock.withLock {
                if requested {
                    cont.resume(returning: "signal")
                } else {
                    continuation = cont
                }
            }
        }
    }

    func trigger(reason: String) {
        let cont: CheckedContinuation<String, Never>? = lock.withLock {
            guard !requested else { return nil }
            requested = true
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(returning: reason)
    }
}

enum MeetingProbeApp {
    static func run(options: CLIOptions) async -> Int32 {
        let fm = FileManager.default
        let outURL = URL(fileURLWithPath: options.outputDirectory, isDirectory: true)
        do {
            try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
        } catch {
            fputs("[MeetingProbe] Failed to create output directory \(outURL.path): \(error.localizedDescription)\n", stderr)
            return 1
        }

        // 1. Check microphone permission first.
        do {
            try await MicSource.ensureMicrophonePermission()
        } catch {
            fputs("[MeetingProbe] \(error.localizedDescription)\n", stderr)
            return 1
        }

        // 2. Load local ASR model (never downloads).
        let transcriber = MeetingTranscriber(modelPath: options.modelPath)
        fputs("[MeetingProbe] Loading local Fluid Speech Pro model...\n", stderr)
        let loadMs: Double
        do {
            loadMs = try await transcriber.load()
        } catch {
            fputs("[MeetingProbe] Failed to load model: \(error.localizedDescription)\n", stderr)
            return 1
        }
        fputs("[MeetingProbe] Model loaded in \(Int(loadMs.rounded())) ms.\n", stderr)

        // 3. Optional local-only Silero VAD (default: offline adaptive energy VAD).
        let micSilero: SileroVadEstimator?
        let sysSilero: SileroVadEstimator?
        let vadMode: String
        if let vadPath = options.vadModelPath {
            do {
                micSilero = try await SileroVadEstimator.loadLocal(from: vadPath)
                sysSilero = try await SileroVadEstimator.loadLocal(from: vadPath)
                vadMode = "silero-local"
                fputs("[MeetingProbe] Using local Silero VAD.\n", stderr)
            } catch {
                fputs("[MeetingProbe] Failed to load local VAD model: \(error.localizedDescription)\n", stderr)
                await transcriber.release()
                return 1
            }
        } else {
            micSilero = nil
            sysSilero = nil
            vadMode = "adaptive-energy"
            fputs("[MeetingProbe] Using offline adaptive energy VAD (no download).\n", stderr)
        }

        let sessionDate = Date()
        let startISO = ISO8601DateFormatter().string(from: sessionDate)
        let fileStamp = Self.fileTimestamp(for: sessionDate)
        let sessionStart = ContinuousClock.now
        let counters = ProbeCounters()
        let sampler = ProcessMetricsSampler()

        // Bounded 16 kHz mono ring buffers (~30 s each = ~1.9 MB each, strictly flat for 4 h).
        let micRing16k = AudioRingBuffer(capacity: 16_000 * 30, sampleRate: 16_000)
        let sysRing16k = AudioRingBuffer(capacity: 16_000 * 30, sampleRate: 16_000)

        let micWav: WavWriter?
        let sysWav: WavWriter?
        if options.keepAudio {
            micWav = try? WavWriter(url: outURL.appendingPathComponent("\(fileStamp)-you.wav"))
            sysWav = try? WavWriter(url: outURL.appendingPathComponent("\(fileStamp)-others.wav"))
            fputs("[MeetingProbe] --keep-audio enabled: writing debug WAV files to \(outURL.path)\n", stderr)
        } else {
            micWav = nil
            sysWav = nil
        }

        let micSource = MicSource(
            outputRing: micRing16k,
            aecEnabled: options.aecEnabled,
            onWarning: { counters.warn($0) },
            onDeviceChange: { counters.recordMicDeviceChange() }
        )
        let sysSource = SystemSource(
            outputRing: sysRing16k,
            onWarning: { counters.warn($0) }
        )

        do {
            try micSource.start()
        } catch {
            fputs("[MeetingProbe] \(error.localizedDescription)\n", stderr)
            await transcriber.release()
            return 1
        }
        do {
            try sysSource.start()
        } catch {
            micSource.stop()
            fputs("[MeetingProbe] \(error.localizedDescription)\n", stderr)
            await transcriber.release()
            return 1
        }

        let effectiveAEC = micSource.aecActive
        fputs(
            "[MeetingProbe] Recording started (AEC: \(effectiveAEC ? "on" : "off"), max: \(options.maxMinutes) min, keep-audio: \(options.keepAudio ? "on" : "off")). Press Ctrl-C to stop.\n",
            stderr
        )

        let shutdown = ShutdownFlag()
        let signalQueue = DispatchQueue(label: "app.rasc.meetingprobe.signals")
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: signalQueue)
        sigInt.setEventHandler {
            fputs("\n[MeetingProbe] Stopping (SIGINT)... flushing remaining segments.\n", stderr)
            shutdown.trigger(reason: "SIGINT")
        }
        sigInt.resume()

        let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: signalQueue)
        sigTerm.setEventHandler {
            fputs("\n[MeetingProbe] Stopping (SIGTERM)... flushing remaining segments.\n", stderr)
            shutdown.trigger(reason: "SIGTERM")
        }
        sigTerm.resume()

        let maxDurationTask = Task {
            do {
                try await Task.sleep(for: .seconds(options.maxMinutes * 60))
                fputs("\n[MeetingProbe] Reached --max-minutes (\(options.maxMinutes)). Stopping...\n", stderr)
                shutdown.trigger(reason: "max-minutes")
            } catch {}
        }

        let segmentQueue = SegmentQueue(transcriber: transcriber, counters: counters, sessionStart: sessionStart)
        let stopProcessing = ShutdownFlag()

        // Consumer loop: drains both ring buffers -> optional WAV -> segmenters -> serial transcriber.
        let consumerTask = Task {
            var micSeg = MeetingSegmenter(track: .you)
            var sysSeg = MeetingSegmenter(track: .others)
            var micEstimator = EnergyActivityEstimator(absoluteFloorRMS: 0.008, snrMultiplier: 3.0)
            var sysEstimator = EnergyActivityEstimator(absoluteFloorRMS: 0.006, snrMultiplier: 3.0)
            var lastSample = ContinuousClock.now
            let micWavWriter = micWav
            let sysWavWriter = sysWav
            let micSileroEst = micSilero
            let sysSileroEst = sysSilero

            func elapsedMs() -> Int {
                let d = sessionStart.duration(to: .now)
                return Int(Double(d.components.seconds) * 1_000.0 + Double(d.components.attoseconds) / 1e15)
            }

            func processTrack(
                ring: AudioRingBuffer,
                segmenter: inout MeetingSegmenter,
                energyEst: inout EnergyActivityEstimator,
                sileroEst: SileroVadEstimator?,
                wav: WavWriter?
            ) async {
                while let popped = ring.pop(maxCount: 16_000) {
                    wav?.append(popped.samples)
                    let enqueuedAt = elapsedMs()
                    if let sileroEst {
                        let frames = segmenter.popPendingFrames(popped.samples)
                        var emitted: [SpeechSegment] = []
                        for (startSample, chunk) in frames {
                            let prob = await sileroEst.speechProbability(for: chunk)
                            if let seg = segmenter.consumePreScoredFrame(
                                chunk,
                                frameStartSample: startSample,
                                probability: prob,
                                enqueuedAtMs: enqueuedAt
                            ) {
                                emitted.append(seg)
                            }
                        }
                        if !emitted.isEmpty { await segmentQueue.enqueue(emitted) }
                    } else {
                        let emitted = segmenter.push(popped.samples, enqueuedAtMs: enqueuedAt, estimator: &energyEst)
                        if !emitted.isEmpty { await segmentQueue.enqueue(emitted) }
                    }
                }
            }

            while !Task.isCancelled {
                micSource.drainToOutputRing(finish: false)
                sysSource.drainToOutputRing(finish: false)

                await processTrack(ring: micRing16k, segmenter: &micSeg, energyEst: &micEstimator, sileroEst: micSileroEst, wav: micWavWriter)
                await processTrack(ring: sysRing16k, segmenter: &sysSeg, energyEst: &sysEstimator, sileroEst: sysSileroEst, wav: sysWavWriter)

                if lastSample.duration(to: .now) >= .seconds(5) {
                    sampler.sample()
                    lastSample = .now
                }

                if stopProcessing.isTriggered {
                    micSource.drainToOutputRing(finish: true)
                    sysSource.drainToOutputRing(finish: true)
                    await processTrack(ring: micRing16k, segmenter: &micSeg, energyEst: &micEstimator, sileroEst: micSileroEst, wav: micWavWriter)
                    await processTrack(ring: sysRing16k, segmenter: &sysSeg, energyEst: &sysEstimator, sileroEst: sysSileroEst, wav: sysWavWriter)
                    let finalMs = elapsedMs()
                    await segmentQueue.enqueue(micSeg.flush(enqueuedAtMs: finalMs))
                    await segmentQueue.enqueue(sysSeg.flush(enqueuedAtMs: finalMs))
                    break
                }

                try? await Task.sleep(for: .milliseconds(100))
            }
        }

        _ = await shutdown.wait()
        maxDurationTask.cancel()
        sigInt.cancel()
        sigTerm.cancel()

        // Stop capture first, then flush segmenter & transcriber.
        micSource.stop()
        sysSource.stop()
        stopProcessing.trigger(reason: "stop")
        await consumerTask.value
        let (lines, perSegmentMetrics, echoDrops) = await segmentQueue.finish()
        await transcriber.release()

        micWav?.close()
        sysWav?.close()

        let endDate = Date()
        let endISO = ISO8601DateFormatter().string(from: endDate)
        let durationDur = sessionStart.duration(to: .now)
        let durationSeconds = Double(durationDur.components.seconds) + Double(durationDur.components.attoseconds) / 1e18

        let res = sampler.snapshot()
        let sysSnap = sysSource.metricsSnapshot()
        let micOverflows = micSource.overflowSamples()
        let counterSnap = counters.snapshot()

        let youCount = lines.count { $0.track == .you && !$0.droppedByEcho }
        let othersCount = lines.count { $0.track == .others && !$0.droppedByEcho }

        let report = MetricsReport(
            startISO: startISO,
            endISO: endISO,
            durationSeconds: durationSeconds,
            aecEnabled: effectiveAEC,
            maxMinutes: options.maxMinutes,
            keepAudio: options.keepAudio,
            vadMode: vadMode,
            totalSegments: lines.count,
            segmentsByTrack: .init(you: youCount, others: othersCount),
            perSegmentMetrics: perSegmentMetrics,
            peakMemoryMB: res.peakMemoryMB,
            avgCpuPercent: res.avgCpuPercent,
            maxCpuPercent: res.maxCpuPercent,
            zeroFilledSystemBuffers: sysSnap.zeroFilledBuffers,
            ringBufferOverflows: .init(mic: micOverflows, system: sysSnap.overflows),
            echoDrops: echoDrops,
            silentTapAlertTriggered: sysSnap.silentTapAlertTriggered,
            micDeviceChanges: counterSnap.micDeviceChanges,
            warnings: counterSnap.warnings,
            errors: counterSnap.errors
        )

        let markdown = MarkdownTranscriptFormatter.format(
            startISO: startISO,
            durationSeconds: durationSeconds,
            aecEnabled: effectiveAEC,
            vadMode: vadMode,
            lines: lines
        )

        let mdURL = outURL.appendingPathComponent("\(fileStamp)-meeting.md")
        let jsonURL = outURL.appendingPathComponent("\(fileStamp)-metrics.json")

        do {
            try markdown.write(to: mdURL, atomically: true, encoding: .utf8)
            try report.encodedJSON().write(to: jsonURL, options: .atomic)
        } catch {
            fputs("[MeetingProbe] Failed to write output files: \(error.localizedDescription)\n", stderr)
            return 1
        }

        fputs(
            """
            [MeetingProbe] Saved:
              Transcript: \(mdURL.path)
              Metrics:    \(jsonURL.path)
              Duration:   \(TimestampFormatter.mmss(milliseconds: Int((durationSeconds * 1_000).rounded())))
              Segments:   \(youCount) You, \(othersCount) Others (\(echoDrops) echo drops)
              Peak mem:   \(String(format: "%.1f", res.peakMemoryMB)) MB
              CPU avg/max: \(String(format: "%.1f", res.avgCpuPercent))% / \(String(format: "%.1f", res.maxCpuPercent))%
            """,
            stderr
        )
        fputs("\n", stderr)
        return 0
    }

    private static func fileTimestamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }
}
