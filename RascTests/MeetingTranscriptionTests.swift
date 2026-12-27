import FluidAudio
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

struct MeetingTranscriptionTests {
    private static let sampleRate = 16_000

    // MARK: - Deterministic Audio Generators

    /// Speech-like multi-harmonic waveform with amplitude modulation (non-periodic envelope)
    /// so cross-correlation peaks sharply at the true acoustic delay lag rather than aliasing.
    private static func speechLikeWave(
        durationMs: Int,
        amplitude: Float,
        seed: UInt64 = 1,
        baseFrequency: Float = 180
    ) -> [Float] {
        let count = sampleRate * durationMs / 1_000
        var samples = [Float](repeating: 0, count: count)
        var rng = SplitMix64(state: seed)
        var smoothNoise: Float = 0
        for i in 0..<count {
            let t = Float(i) / Float(sampleRate)
            // Irregular syllable-like amplitude envelope
            let env = 0.35 + 0.65 * max(0, sin(2 * .pi * 3.1 * t + 0.4) * sin(2 * .pi * 1.3 * t + 1.1))
            let harmonic =
                0.55 * sin(2 * .pi * baseFrequency * t)
                + 0.30 * sin(2 * .pi * (baseFrequency * 2.13) * t + 0.7)
                + 0.15 * sin(2 * .pi * (baseFrequency * 3.47) * t + 1.9)
            let white = rng.nextSignedFloat()
            smoothNoise = 0.85 * smoothNoise + 0.15 * white
            samples[i] = amplitude * env * (0.65 * harmonic + 0.7 * smoothNoise)
        }
        return samples
    }

    private static func noiseWave(durationMs: Int, amplitude: Float, seed: UInt64) -> [Float] {
        let count = sampleRate * durationMs / 1_000
        var rng = SplitMix64(state: seed)
        return (0..<count).map { _ in amplitude * rng.nextSignedFloat() }
    }

    private static func delayedAttenuatedEcho(
        from source: [Float],
        delayMs: Int,
        gain: Float,
        noiseAmplitude: Float,
        seed: UInt64,
        phaseFlip: Float = 1.0
    ) -> [Float] {
        let delaySamples = sampleRate * delayMs / 1_000
        var out = [Float](repeating: 0, count: source.count)
        var rng = SplitMix64(state: seed)
        for i in 0..<source.count {
            let srcIndex = i - delaySamples
            let echoed = (srcIndex >= 0 && srcIndex < source.count) ? source[srcIndex] * gain * phaseFlip : 0
            out[i] = echoed + noiseAmplitude * rng.nextSignedFloat()
        }
        return out
    }

    private static func silence(durationMs: Int) -> [Float] {
        [Float](repeating: 0, count: sampleRate * durationMs / 1_000)
    }

    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func nextSignedFloat() -> Float {
            let unit = Float(next() >> 40) / Float(1 << 24)
            return unit * 2.0 - 1.0
        }
    }

    // MARK: - Fake Decoder

    private actor FakeDecoder: MeetingTranscriptDecoding {
        private var acquireCalls = 0
        private var releaseCalls = 0
        private var decodeLog: [(track: MeetingSpeaker, sampleCount: Int)] = []
        private let responder: @Sendable (MeetingSpeaker, [Float], Int) -> String

        init(responder: @escaping @Sendable (MeetingSpeaker, [Float], Int) -> String) {
            self.responder = responder
        }

        func acquire() async throws {
            acquireCalls += 1
        }

        func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
            let index = decodeLog.count
            decodeLog.append((track, samples.count))
            return responder(track, samples, index)
        }

        func release() async {
            releaseCalls += 1
        }

        func snapshot() -> (acquires: Int, releases: Int, calls: [(track: MeetingSpeaker, sampleCount: Int)]) {
            (acquireCalls, releaseCalls, decodeLog)
        }
    }

    private static func fixedDictionary(_ knownWords: Set<String>) -> MeetingTranscriber.DictionaryLookupProvider {
        { _ in { knownWords.contains($0) } }
    }

    // MARK: - Bug 2: Acoustic Echo Guard

    @Test(arguments: [60, 150])
    func acousticCorrelationDropsGarbledSpeakerBleed(delayMs: Int) async {
        var guardState = MeetingEchoGuard()
        let othersWave = Self.speechLikeWave(durationMs: 2_500, amplitude: 0.45, seed: 42, baseFrequency: 175)
        let bleedWave = Self.delayedAttenuatedEcho(
            from: othersWave,
            delayMs: delayMs,
            gain: 0.25,
            noiseAmplitude: 0.008,
            seed: 99
        )

        guardState.recordOthersAudio(othersWave, startMs: 0)
        guardState.recordOthersTranscript(text: "We need to finish the migration plan today", startMs: 0, endMs: 2_500)

        let youSegment = MeetingSpeechSegment(
            track: .you,
            startMs: 0,
            endMs: 2_500,
            samples: bleedWave,
            enqueuedAtMs: 2_500
        )
        // Completely unrelated garbled ASR output on `You` that text similarity misses completely.
        let evaluation = guardState.evaluateAndRecord(segment: youSegment, text: "zzx kqpl brmm wot")
        #expect(evaluation.shouldDrop)
        #expect(evaluation.reason == .acousticCorrelation)
        #expect((evaluation.correlation ?? 0) >= guardState.config.correlationThreshold)
        #expect(guardState.metrics.droppedByCorrelation == 1)
        #expect(guardState.metrics.keptYou == 0)
    }

    @Test
    func acousticCorrelationDropsPhaseInvertedBleed() {
        var guardState = MeetingEchoGuard()
        let othersWave = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.4, seed: 7, baseFrequency: 210)
        let bleedWave = Self.delayedAttenuatedEcho(
            from: othersWave,
            delayMs: 95,
            gain: 0.25,
            noiseAmplitude: 0.005,
            seed: 13,
            phaseFlip: -1.0
        )
        guardState.recordOthersAudio(othersWave, startMs: 0)
        let youSegment = MeetingSpeechSegment(track: .you, startMs: 0, endMs: 2_000, samples: bleedWave)
        let evaluation = guardState.evaluateAndRecord(segment: youSegment, text: "flarb grnk")
        #expect(evaluation.shouldDrop)
        #expect(evaluation.reason == .acousticCorrelation)
    }

    @Test
    func talkingOverALoudEchoKeepsTheWordsOnceTheVoiceIsKnown() {
        var guardState = MeetingEchoGuard()
        let voice = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.35, seed: 10, baseFrequency: 140)
        let clean = MeetingSpeechSegment(track: .you, startMs: 0, endMs: 2_000, samples: voice)
        #expect(!guardState.evaluateAndRecord(segment: clean, text: "Sounds good to me").shouldDrop)

        let others = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.35, seed: 20, baseFrequency: 260)
        let echo = Self.delayedAttenuatedEcho(from: others, delayMs: 60, gain: 0.6, noiseAmplitude: 0, seed: 1)
        guardState.recordOthersAudio(others, startMs: 5_000)
        let both = zip(voice, echo).map { $0 + $1 }
        let talkingOver = guardState.evaluateAcoustic(
            segment: MeetingSpeechSegment(track: .you, startMs: 5_000, endMs: 7_000, samples: both)
        )
        #expect((talkingOver.correlation ?? 0) >= 0.35)
        #expect(!talkingOver.shouldDrop)
        let onlyEcho = guardState.evaluateAcoustic(
            segment: MeetingSpeechSegment(track: .you, startMs: 5_000, endMs: 7_000, samples: echo)
        )
        #expect(onlyEcho.shouldDrop)
    }

    @Test
    func aOneWordAnswerIsKeptAndAKeyPressIsNot() {
        func segments(_ sound: [Float]) -> Int {
            var segmenter = MeetingSegmenter(track: .you)
            var estimator = MeetingEnergyActivityEstimator.microphone
            return segmenter.push(
                Self.silence(durationMs: 1_024) + sound + Self.silence(durationMs: 1_500), estimator: &estimator
            ).count
        }
        #expect(segments(Self.speechLikeWave(durationMs: 250, amplitude: 0.3, seed: 6)) == 1)
        #expect(segments(Self.noiseWave(durationMs: 30, amplitude: 0.5, seed: 6)) == 0)
    }

    @Test
    func wordsGoToTheUtteranceTheyStartIn() async throws {
        @Sendable func token(_ text: String, _ start: Double) -> TokenTiming {
            TokenTiming(token: text, tokenId: 1, startTime: start, endTime: start + 0.1, confidence: 1)
        }
        let tokens = [
            token(" Pode", 0.2), token(" ser", 0.9), token(".", 1.1), token(" amanhã", 1.4), token(" ce", 1.9), token("do", 2.05),
        ]
        #expect(VoiceRecordingTranscription.split(tokens, into: [16_000, 16_000]).map { $0?.text } == ["Pode ser.", "amanhã cedo", nil])

        // Nothing heard for the new words in context: they are read again on their own.
        let decoded = try await VoiceRecordingTranscription.transcribe(
            Self.silence(durationMs: 1_000), after: [Self.silence(durationMs: 1_000)],
            decode: { samples in
                ASRResult(
                    text: samples.count == 16_000 ? "Sim." : "Pode", confidence: 1, duration: 1, processingTime: 0,
                    tokenTimings: samples.count == 16_000 ? [] : [token(" Pode", 0.2)]
                )
            }
        )
        #expect(decoded == MeetingDecodedSegment(text: "Sim."))
    }

    @Test
    func eachUtteranceKeepsHowSureTheModelWasOfItsWords() {
        let tokens = [(" Fala", 0.1, 0.9), (" com", 0.5, 0.9), (" Shoa", 1.2, 0.9), ("kim", 1.4, 0.3), (".", 1.5, 0.1)].map {
            TokenTiming(token: $0.0, tokenId: 1, startTime: $0.1, endTime: $0.1 + 0.1, confidence: Float($0.2))
        }
        let parts = VoiceRecordingTranscription.split(tokens, into: [16_000])
        #expect(parts.map { $0?.words.map(\.confidence) } == [[0.9, 0.9], [0.3]])
    }

    @Test
    func meetingLinesUseTheSameCorrectionsAsVoice() async {
        let transcriber = MeetingTranscriber(
            decoder: FailingOnceDecoder(), customWords: [VoiceCustomWord(id: UUID(), term: "Joaquim", alias: nil, createdAt: Date())],
            dictionaryLookupProvider: Self.fixedDictionary(["fala", "com", "o"])
        )
        func reading(_ confidence: Float) -> VoiceReading {
            VoiceReading("Fala com o Shoakim.", words: ["Fala", "com", "o", "Shoakim."].map { .init(text: $0, confidence: confidence) })
        }
        #expect(await transcriber.cleanTranscript(reading(0.4)) == "Fala com o Joaquim.")
        #expect(await transcriber.cleanTranscript(reading(0.95)) == "Fala com o Shoakim.")
        #expect(await transcriber.cleanTranscript("A gente a gente usa ana.silva arroba empresa.com.") == "A gente usa ana.silva@empresa.com.")
    }

    @Test
    func energyRatioDropsWeakUncorrelatedBleedAfterEstablishingUserCleanRMS() {
        var guardState = MeetingEchoGuard()

        // Step 1: Establish strong clean `You` speaking RMS while `Others` is silent.
        let cleanYou = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.35, seed: 10, baseFrequency: 140)
        let cleanSeg = MeetingSpeechSegment(track: .you, startMs: 0, endMs: 2_000, samples: cleanYou)
        let cleanEval = guardState.evaluateAndRecord(segment: cleanSeg, text: "Sounds good to me")
        #expect(!cleanEval.shouldDrop)
        #expect(guardState.userCleanRMS != nil)

        // Step 2: Loud `Others` audio paired with weak uncorrelated bleed on `You` + garbled text.
        let loudOthers = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.5, seed: 20, baseFrequency: 260)
        let weakBleed = Self.noiseWave(durationMs: 2_000, amplitude: 0.02, seed: 30)
        guardState.recordOthersAudio(loudOthers, startMs: 5_000)
        guardState.recordOthersTranscript(text: "Let us double check the latency numbers", startMs: 5_000, endMs: 7_000)

        let bleedSeg = MeetingSpeechSegment(track: .you, startMs: 5_000, endMs: 7_000, samples: weakBleed)
        let bleedEval = guardState.evaluateAndRecord(segment: bleedSeg, text: "krrt mph")
        #expect(bleedEval.shouldDrop)
        #expect(bleedEval.reason == .energyRatio)
        #expect(guardState.metrics.droppedByEnergy == 1)

        // With headphones nothing bleeds, so it is this person speaking softly.
        guardState.expectsEcho = false
        #expect(!guardState.evaluateAcoustic(segment: bleedSeg).shouldDrop)
    }

    @Test
    func realBargeInWithStrongUncorrelatedSpeechIsKept() {
        var guardState = MeetingEchoGuard()

        let cleanYou = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.3, seed: 11, baseFrequency: 130)
        _ = guardState.evaluateAndRecord(
            segment: MeetingSpeechSegment(track: .you, startMs: 0, endMs: 2_000, samples: cleanYou),
            text: "Starting now"
        )

        let loudOthers = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.5, seed: 22, baseFrequency: 310)
        let bargeInYou = Self.noiseWave(durationMs: 2_000, amplitude: 0.28, seed: 33)
        guardState.recordOthersAudio(loudOthers, startMs: 4_000)
        guardState.recordOthersTranscript(text: "I think we should delay launch", startMs: 4_000, endMs: 6_000)

        let bargeSeg = MeetingSpeechSegment(track: .you, startMs: 4_000, endMs: 6_000, samples: bargeInYou)
        let eval = guardState.evaluateAndRecord(segment: bargeSeg, text: "Actually we are ready today")
        #expect(!eval.shouldDrop)
        #expect(eval.reason == nil)
        #expect(guardState.metrics.keptYou == 2)
        #expect(guardState.metrics.totalDropped == 0)
    }

    @Test
    func cleanYouSpeechWithSilentOthersIsKeptAndUpdatesBaseline() {
        var guardState = MeetingEchoGuard()
        guardState.recordOthersAudio(Self.silence(durationMs: 3_000), startMs: 0)

        let youWave = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.25, seed: 55, baseFrequency: 160)
        let segment = MeetingSpeechSegment(track: .you, startMs: 0, endMs: 2_000, samples: youWave)
        let eval = guardState.evaluateAndRecord(segment: segment, text: "Quick note before the demo")
        #expect(!eval.shouldDrop)
        #expect(guardState.userCleanRMS != nil)
        #expect((guardState.userCleanRMS ?? 0) > guardState.config.speechFloorRMS)
        #expect(guardState.metrics.keptYou == 1)
    }

    @Test
    func textSimilarityDropsDuplicateAcrossConcatenatedOverlappingOthers() {
        var guardState = MeetingEchoGuard()
        let others1 = Self.speechLikeWave(durationMs: 1_500, amplitude: 0.4, seed: 101, baseFrequency: 240)
        let others2 = Self.speechLikeWave(durationMs: 1_500, amplitude: 0.4, seed: 102, baseFrequency: 240)
        guardState.recordOthersAudio(others1, startMs: 0)
        guardState.recordOthersAudio(others2, startMs: 1_500)
        guardState.recordOthersTranscript(text: "Let's ship the release", startMs: 0, endMs: 1_500)
        guardState.recordOthersTranscript(text: "tomorrow morning.", startMs: 1_500, endMs: 3_000)

        // Uncorrelated strong waveform so Layer 1 lets it through, forcing Layer 2 to catch the duplicate.
        let youWave = Self.noiseWave(durationMs: 2_800, amplitude: 0.35, seed: 777)
        let youSeg = MeetingSpeechSegment(track: .you, startMs: 100, endMs: 2_900, samples: youWave)
        let eval = guardState.evaluateAndRecord(segment: youSeg, text: "Lets ship the release tomorrow morning")
        #expect(eval.shouldDrop)
        #expect(eval.reason == .textSimilarity)
        #expect((eval.textSimilarity ?? 0) >= guardState.config.similarityThreshold)
        #expect(guardState.metrics.droppedByText == 1)
    }

    /// The others' last words reach the microphone and, before 0.7 s of quiet, this person answers.
    private static func echoThenReply(others: [Float]) -> MeetingSpeechSegment {
        let echo = delayedAttenuatedEcho(from: others, delayMs: 80, gain: 0.4, noiseAmplitude: 0.002, seed: 8)
        let reply = noiseWave(durationMs: 1_000, amplitude: 0.3, seed: 9)
        let samples = echo + silence(durationMs: 500) + reply
        return MeetingSpeechSegment(track: .you, startMs: 10_000, endMs: 10_000 + samples.count / 16, samples: samples)
    }

    @Test(arguments: [true, false])
    func anAnswerRightAfterAnEchoIsKeptWithoutTheEcho(knowsUsualLevel: Bool) throws {
        var guardState = MeetingEchoGuard()
        if knowsUsualLevel {
            _ = guardState.evaluateAcoustic(segment: MeetingSpeechSegment(
                track: .you, startMs: 0, endMs: 2_000, samples: Self.noiseWave(durationMs: 2_000, amplitude: 0.3, seed: 3)
            ))
        }
        let others = Self.speechLikeWave(durationMs: 3_000, amplitude: 0.4, seed: 7, baseFrequency: 240)
        guardState.recordOthersAudio(others + Self.silence(durationMs: 3_000), startMs: 10_000)
        let segment = Self.echoThenReply(others: others)
        let result = guardState.evaluateAcoustic(segment: segment)
        #expect(!result.shouldDrop)
        let parts = try #require(result.ownParts)
        #expect(parts.count == 1)
        let own = parts[0]
        #expect((3_200...3_600).contains(own.lowerBound / 16))
        #expect(own.upperBound == segment.samples.count)

        // The echo alone still goes.
        let echo = MeetingSpeechSegment(track: .you, startMs: 10_000, endMs: 13_080, samples: Array(segment.samples[..<(3_080 * 16)]))
        #expect(guardState.evaluateAcoustic(segment: echo).shouldDrop)
    }

    /// Six seconds of the others on the speakers, with this person saying something short over them, twice.
    private static func interruption(echo gain: Float) -> (others: [Float], segment: MeetingSpeechSegment, spoken: [Range<Int>]) {
        let others = speechLikeWave(durationMs: 6_000, amplitude: 0.4, seed: 7, baseFrequency: 240)
        var samples = delayedAttenuatedEcho(from: others, delayMs: 80, gain: gain, noiseAmplitude: 0.001, seed: 8)
        let spoken = [1_000 * 16..<1_700 * 16, 4_000 * 16..<4_700 * 16]
        for (seed, range) in spoken.enumerated() {
            let words = noiseWave(durationMs: 700, amplitude: 0.3, seed: UInt64(30 + seed))
            for (index, word) in zip(range, words) { samples[index] += word }
        }
        return (others, MeetingSpeechSegment(track: .you, startMs: 10_000, endMs: 10_000 + samples.count / 16, samples: samples), spoken)
    }

    @Test(arguments: [0.05, 0.1, 0.2, 0.3] as [Float], [true, false])
    func aShortInterruptionIsKeptWithoutTheEchoAroundIt(echo gain: Float, knowsUsualLevel: Bool) throws {
        var guardState = MeetingEchoGuard()
        if knowsUsualLevel {
            _ = guardState.evaluateAcoustic(segment: MeetingSpeechSegment(
                track: .you, startMs: 0, endMs: 2_000, samples: Self.noiseWave(durationMs: 2_000, amplitude: 0.3, seed: 3)
            ))
        }
        let (others, segment, spoken) = Self.interruption(echo: gain)
        guardState.recordOthersAudio(others + Self.silence(durationMs: 2_000), startMs: 10_000)
        let result = guardState.evaluateAcoustic(segment: segment)
        #expect(!result.shouldDrop)
        let parts = try #require(result.ownParts)
        #expect(parts.count == 2)
        for (part, words) in zip(parts, spoken) {
            #expect(part.lowerBound <= words.lowerBound && part.upperBound >= words.upperBound)
            #expect(part.count <= words.count + 1_100 * 16)
        }

        // The same echo with nobody over it still goes.
        let echo = Self.delayedAttenuatedEcho(from: others, delayMs: 80, gain: gain, noiseAmplitude: 0.001, seed: 8)
        let alone = MeetingSpeechSegment(track: .you, startMs: 10_000, endMs: segment.endMs, samples: echo)
        #expect(guardState.evaluateAcoustic(segment: alone).shouldDrop)
    }

    /// Loading the model can take over a minute, and what was heard meanwhile is judged only then.
    @Test(arguments: [true, false])
    func anEchoIsStillRecognizedAfterALongWait(isKnownToWait: Bool) {
        var guardState = MeetingEchoGuard()
        let others = Self.speechLikeWave(durationMs: 3_000, amplitude: 0.4, seed: 7, baseFrequency: 240)
        let echo = MeetingSpeechSegment(track: .you, startMs: 1_000, endMs: 4_000, samples: Self.delayedAttenuatedEcho(
            from: others, delayMs: 80, gain: 0.4, noiseAmplitude: 0.002, seed: 8
        ))
        guardState.recordOthersAudio(others, startMs: 1_000)
        if isKnownToWait { guardState.oldestWaitingMs = echo.startMs }
        for second in 4..<124 {
            guardState.recordOthersAudio(Self.noiseWave(durationMs: 1_000, amplitude: 0.05, seed: UInt64(second)), startMs: second * 1_000)
        }
        #expect(guardState.evaluateAcoustic(segment: echo).shouldDrop == isKnownToWait)

        // Judged or not, its loudness is not taken for the person's: the same echo again still goes.
        guardState.oldestWaitingMs = nil
        guardState.recordOthersAudio(others, startMs: 130_000)
        #expect(guardState.referenceCapacity == guardState.config.maxReferenceSamples)
        let again = MeetingSpeechSegment(track: .you, startMs: 130_000, endMs: 133_000, samples: echo.samples)
        #expect(guardState.evaluateAcoustic(segment: again).shouldDrop)
    }

    /// The margins around a short answer are full of a loud echo, which must not make the answer one.
    @Test
    func anAnswerInAShortPauseOfALoudEchoIsKept() throws {
        var guardState = MeetingEchoGuard()
        let first = Self.speechLikeWave(durationMs: 3_000, amplitude: 0.4, seed: 7, baseFrequency: 240)
        let second = Self.speechLikeWave(durationMs: 3_000, amplitude: 0.4, seed: 12, baseFrequency: 210)
        let others = first + Self.silence(durationMs: 700) + second
        var samples = Self.delayedAttenuatedEcho(from: others, delayMs: 80, gain: 0.8, noiseAmplitude: 0.001, seed: 8)
        for (index, word) in Self.noiseWave(durationMs: 500, amplitude: 0.3, seed: 31).enumerated() { samples[3_150 * 16 + index] += word }
        guardState.recordOthersAudio(others + Self.silence(durationMs: 2_000), startMs: 10_000)
        let result = guardState.evaluateAcoustic(segment: MeetingSpeechSegment(
            track: .you, startMs: 10_000, endMs: 10_000 + samples.count / 16, samples: samples
        ))
        #expect(!result.shouldDrop)
        let parts = try #require(result.ownParts)
        #expect(parts.count == 1)
        #expect(parts[0].lowerBound <= 3_150 * 16 && parts[0].upperBound >= 3_650 * 16)
    }

    @Test
    func theEchoBetweenTwoInterruptionsIsReadAsSilence() {
        let samples = [Float](repeating: 1, count: 16_000)
        let segment = MeetingSpeechSegment(track: .you, startMs: 5_000, endMs: 6_000, samples: samples, enqueuedAtMs: 7)
        let kept = segment.keeping([1_600..<3_200, 8_000..<9_600], sampleRate: 16_000)
        #expect(kept.startMs == 5_100)
        #expect(kept.endMs == 5_600)
        #expect(kept.enqueuedAtMs == 7)
        #expect(kept.samples == [Float](repeating: 1, count: 1_600) + [Float](repeating: 0, count: 4_800) + [Float](repeating: 1, count: 1_600))
    }

    @Test
    func anAnswerCanStartBeforeTheOthersOrOutlastThem() {
        // Nothing of the others is known before their first sound nor after their last.
        let others = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.4, seed: 7, baseFrequency: 240)
        for offset in [0, 1_500] {
            var guardState = MeetingEchoGuard()
            guardState.recordOthersAudio(others, startMs: offset)
            let echo = Self.delayedAttenuatedEcho(from: others, delayMs: 80, gain: 0.4, noiseAmplitude: 0.002, seed: 8)
            let samples = Self.silence(durationMs: offset) + echo + Self.silence(durationMs: 2_500)
            let segment = MeetingSpeechSegment(track: .you, startMs: 0, endMs: samples.count / 16, samples: samples)
            #expect(guardState.evaluateAcoustic(segment: segment).ownParts == nil)
        }
    }

    @Test
    func answeringWithTheSameWordsIsNotAnEcho() {
        var guardState = MeetingEchoGuard()
        let voice = Self.noiseWave(durationMs: 1_200, amplitude: 0.3, seed: 21)
        _ = guardState.evaluateAcoustic(segment: MeetingSpeechSegment(track: .you, startMs: 0, endMs: 1_200, samples: voice))
        guardState.recordOthersAudio(
            Self.speechLikeWave(durationMs: 900, amplitude: 0.4, seed: 22, baseFrequency: 260) + Self.silence(durationMs: 3_000),
            startMs: 5_000
        )
        guardState.recordOthersTranscript(text: "Tudo bem?", startMs: 5_000, endMs: 6_600)
        let answer = MeetingSpeechSegment(track: .you, startMs: 6_100, endMs: 7_300, samples: voice)
        #expect(!guardState.evaluateAndRecord(segment: answer, text: "Tudo bem.").shouldDrop)
    }

    /// "Bom dia", "Bom dia": the first thing said in most calls, before the usual level is known.
    @Test(arguments: [true, false], [Float(0.3), 0.06])
    func theFirstWordsAreKeptAlsoWhenTheyRepeatTheOthers(onSpeakers: Bool, amplitude: Float) {
        var guardState = MeetingEchoGuard()
        guardState.expectsEcho = onSpeakers
        guardState.recordOthersAudio(
            Self.speechLikeWave(durationMs: 900, amplitude: 0.4, seed: 22, baseFrequency: 260) + Self.silence(durationMs: 3_000), startMs: 1_000
        )
        guardState.recordOthersTranscript(text: "Bom dia!", startMs: 1_000, endMs: 2_000)
        let answer = MeetingSpeechSegment(
            track: .you, startMs: 2_300, endMs: 3_300, samples: Self.noiseWave(durationMs: 1_000, amplitude: amplitude, seed: 23)
        )
        #expect(!guardState.evaluateAndRecord(segment: answer, text: "Bom dia.").shouldDrop)
    }

    @Test
    func aShortWordOfTheOthersOnTheSpeakersIsNotTakenForAnAnswer() {
        var guardState = MeetingEchoGuard()
        let word = Self.speechLikeWave(durationMs: 200, amplitude: 0.4, seed: 22, baseFrequency: 260)
        guardState.recordOthersAudio(word + Self.silence(durationMs: 2_000), startMs: 1_000)
        guardState.recordOthersTranscript(text: "Ok.", startMs: 1_000, endMs: 1_200)
        let echo = Self.delayedAttenuatedEcho(from: word, delayMs: 60, gain: 0.2, noiseAmplitude: 0.002, seed: 25)
        let heard = MeetingSpeechSegment(
            track: .you, startMs: 700, endMs: 1_800, samples: Self.silence(durationMs: 300) + echo + Self.silence(durationMs: 800 - echo.count / 16)
        )
        #expect(guardState.evaluateAndRecord(segment: heard, text: "Ok").shouldDrop)
    }

    @Test
    func sayingTheSameAtTheSameTimeIsAnEchoOnlyOnSpeakers() {
        for onSpeakers in [true, false] {
            var guardState = MeetingEchoGuard()
            guardState.expectsEcho = onSpeakers
            guardState.recordOthersAudio(Self.speechLikeWave(durationMs: 2_000, amplitude: 0.4, seed: 22, baseFrequency: 260), startMs: 1_000)
            guardState.recordOthersTranscript(text: "Bom dia, pessoal", startMs: 1_000, endMs: 3_000)
            let both = MeetingSpeechSegment(track: .you, startMs: 1_100, endMs: 3_100, samples: Self.noiseWave(durationMs: 2_000, amplitude: 0.1, seed: 24))
            #expect(guardState.evaluateAndRecord(segment: both, text: "Bom dia pessoal").shouldDrop == onSpeakers)
        }
    }

    @Test
    func anotherMicrophoneStartsWithoutAUsualLevel() {
        var guardState = MeetingEchoGuard()
        _ = guardState.evaluateAcoustic(segment: MeetingSpeechSegment(
            track: .you, startMs: 0, endMs: 2_000, samples: Self.noiseWave(durationMs: 2_000, amplitude: 0.35, seed: 31)
        ))
        guardState.recordOthersAudio(Self.speechLikeWave(durationMs: 2_000, amplitude: 0.5, seed: 32, baseFrequency: 250), startMs: 5_000)
        let quiet = MeetingSpeechSegment(track: .you, startMs: 5_000, endMs: 7_000, samples: Self.noiseWave(durationMs: 2_000, amplitude: 0.05, seed: 33))
        #expect(guardState.evaluateAcoustic(segment: quiet).shouldDrop)
        guardState.forgetUsualLevel()
        #expect(!guardState.evaluateAcoustic(segment: quiet).shouldDrop)
    }

    // MARK: - Readings

    @Test
    func theReadingTheOthersAgreeWithWins() {
        // One misheard, however late, loses to two that agree; punctuation and case do not count.
        #expect(MeetingTranscriber.consensus(of: ["Fechamos na quinta.", "fechamos na quinta", "Fechamos a pinta."]) == "fechamos na quinta")
        #expect(MeetingTranscriber.consensus(of: ["Fechamos a pinta.", "Fechamos na quinta."]) == "Fechamos na quinta.")
        #expect(MeetingTranscriber.consensus(of: ["Sim."]) == "Sim.")
        #expect(MeetingTranscriber.consensus(of: []) == nil)
    }

    @Test
    func aSecondReadingNeverDropsANegation() {
        for (first, second) in [
            ("we should not ship it on friday", "we should ship it friday"),
            ("a gente não vai lançar isso na sexta", "a gente vai lançar isso sexta"),
            ("We can't do that.", "We can do that."),
        ] {
            #expect(!MeetingTranscriber.keepsTheWords(of: first, in: second))
        }
        #expect(MeetingTranscriber.keepsTheWords(of: "we do not know", in: "we don't know"))
        #expect(MeetingTranscriber.keepsTheWords(of: "Fechamos a pinta.", in: "Fechamos na quinta."))
        // A tie keeps the reading that did not lose a phrase; one word fewer can be the correction.
        #expect(MeetingTranscriber.consensus(of: ["Vamos fechar isso na quinta.", "Vamos na quinta."]) == "Vamos fechar isso na quinta.")
        #expect(MeetingTranscriber.consensus(of: ["Come on", "Como"]) == "Como")
    }

    @Test
    func wordsAreReadBeforeTheSentenceEndsAndThenBecomeTheLine() async throws {
        let decoder = FakeDecoder { _, samples, _ in samples.count < 16_000 * 4 ? "Fechamos na." : "Fechamos na quinta." }
        let transcriber = MeetingTranscriber(decoder: decoder, dictionaryLookupProvider: Self.fixedDictionary([]))
        try await transcriber.start()
        let speech = Self.speechLikeWave(durationMs: 4_096, amplitude: 0.3, seed: 1)
        await transcriber.pushAudio(Array(speech.prefix(16_000 * 3)), track: .others, enqueuedAtMs: 3_000)
        #expect(await transcriber.processReady(nowMs: 3_000).isEmpty)
        #expect(await transcriber.speechInProgress.isEmpty)

        await transcriber.previewSpeech()
        #expect(await transcriber.speechInProgress.map(\.text) == ["Fechamos na"])
        // Nothing new was said, so nothing is read again.
        await transcriber.previewSpeech()
        #expect(await decoder.snapshot().calls.count == 1)

        await transcriber.pushAudio(Array(speech.dropFirst(16_000 * 3)) + Self.silence(durationMs: 1_500), track: .others, enqueuedAtMs: 5_600)
        // Until the line is ready the words stay, so they never blink.
        #expect(await transcriber.speechInProgress.map(\.text) == ["Fechamos na"])
        let lines = await transcriber.processReady(nowMs: 5_600)
        #expect(lines.map(\.text) == ["Fechamos na quinta."])
        #expect(await transcriber.speechInProgress.isEmpty)
        #expect(await transcriber.metrics.totalSegments == 1)
    }

    @Test
    func aSentenceAlreadyWaitingIsReadAtPauseNotAtResume() async throws {
        let decoder = FakeDecoder { _, _, _ in "Até já." }
        let transcriber = MeetingTranscriber(decoder: decoder, dictionaryLookupProvider: Self.fixedDictionary([]))
        try await transcriber.start()
        let speech = Self.speechLikeWave(durationMs: 2_048, amplitude: 0.3, seed: 1)
        await transcriber.pushAudio(speech + Self.silence(durationMs: 1_500), track: .you, enqueuedAtMs: 3_500)
        // Still inside the wait for the others, and the clock then stops.
        #expect(await transcriber.processReady(nowMs: 3_600).isEmpty)
        #expect(await transcriber.pendingSegmentCount == 1)
        await transcriber.interrupt(nowMs: 3_600)
        #expect(await transcriber.processReady(nowMs: 3_600).map(\.text) == ["Até já."])
    }

    @Test
    func theOthersOnTheSpeakersAreNotShownAsYou() async throws {
        let decoder = FakeDecoder { track, _, _ in track == .you ? "garbled" : "Bom dia" }
        let transcriber = MeetingTranscriber(decoder: decoder, dictionaryLookupProvider: Self.fixedDictionary([]))
        try await transcriber.start()
        let others = Self.speechLikeWave(durationMs: 3_072, amplitude: 0.45, seed: 42, baseFrequency: 175)
        await transcriber.pushAudio(others, track: .others, enqueuedAtMs: 3_000)
        await transcriber.pushAudio(
            Self.delayedAttenuatedEcho(from: others, delayMs: 60, gain: 0.25, noiseAmplitude: 0.004, seed: 9), track: .you, enqueuedAtMs: 3_000
        )
        await transcriber.previewSpeech()
        #expect(await transcriber.speechInProgress.map(\.track) == [.others])
    }

    private actor FailingOnceDecoder: MeetingTranscriptDecoding {
        private var failures = 1
        func acquire() async throws {}
        func release() async {}
        func transcribe(_ samples: [Float], track: MeetingSpeaker) async throws -> String {
            if failures > 0 {
                failures -= 1
                throw CocoaError(.fileReadUnknown)
            }
            return "Still here."
        }
    }

    @Test
    func aDecodeThatFailsOnceLosesNothing() async throws {
        let transcriber = MeetingTranscriber(decoder: FailingOnceDecoder(), dictionaryLookupProvider: Self.fixedDictionary([]))
        try await transcriber.start()
        await transcriber.enqueue(MeetingSpeechSegment(
            track: .others, startMs: 0, endMs: 2_000, samples: Self.speechLikeWave(durationMs: 2_000, amplitude: 0.3, seed: 1)
        ))
        #expect(await transcriber.processReady(nowMs: 2_000).map(\.text) == ["Still here."])
        #expect(await transcriber.metrics.failedSegments == 0)
    }

    @Test
    func anUtteranceALittleLongerThanOneModelWindowIsStillRead() async throws {
        let transcriber = MeetingTranscriber(decoder: FailingOnceDecoder(), dictionaryLookupProvider: Self.fixedDictionary([]))
        try await transcriber.start()
        // A forced cut can end a frame past 15 s.
        await transcriber.enqueue(MeetingSpeechSegment(
            track: .others, startMs: 0, endMs: 15_104, samples: Self.speechLikeWave(durationMs: 15_104, amplitude: 0.3, seed: 1)
        ))
        #expect(await transcriber.processReady(nowMs: 15_104).map(\.text) == ["Still here."])
    }

    // MARK: - Segmenter

    @Test
    func segmenterDropsClicksAndEmitsSpeechAboveOneSecond() {
        var segmenter = MeetingSegmenter(track: .you)
        var estimator = MeetingEnergyActivityEstimator()

        // A 60 ms knock is over before a word could be.
        let blip = Self.speechLikeWave(durationMs: 60, amplitude: 0.3, seed: 1) + Self.silence(durationMs: 196)
        let pause = Self.silence(durationMs: 1_200)
        let shortOut = segmenter.push(blip + pause, enqueuedAtMs: 1_000, estimator: &estimator)
        #expect(shortOut.isEmpty)

        // 1.5 s speech followed by 1.2 s silence should emit exactly one segment >= 1 s.
        let speech = Self.speechLikeWave(durationMs: 1_500, amplitude: 0.3, seed: 2)
        let emitted = segmenter.push(speech + pause, enqueuedAtMs: 4_000, estimator: &estimator)
        #expect(emitted.count == 1)
        if let first = emitted.first {
            #expect(first.durationMs >= 1_000)
            #expect(first.rms > 0.01)
            #expect(first.enqueuedAtMs == 4_000)
        }
    }

    @Test
    func anUninterruptedSpeakerIsCutAtTheQuietestMomentWithinFifteenSeconds() throws {
        var segmenter = MeetingSegmenter(track: .others)
        var estimator = MeetingEnergyActivityEstimator()

        // 17 s without a pause; a dip too short to be a breath sits around 13 s.
        var stream = Self.speechLikeWave(durationMs: 17_000, amplitude: 0.3, seed: 5)
        let dip = (12_900 * Self.sampleRate / 1_000)..<(13_100 * Self.sampleRate / 1_000)
        for i in dip { stream[i] *= 0.02 }

        let first = try #require(segmenter.push(stream, enqueuedAtMs: 17_000, estimator: &estimator).first)
        #expect(abs(first.endMs - 13_000) <= 350)
        #expect(segmenter.flush(enqueuedAtMs: 17_500).count == 1)
        #expect(segmenter.bufferedSampleCount == 0)
    }

    @Test
    func aBreathEndsOnlyALongSegment() {
        func segments(speechMs: Int) -> Int {
            var segmenter = MeetingSegmenter(track: .others)
            var estimator = MeetingEnergyActivityEstimator()
            let speech = Self.speechLikeWave(durationMs: speechMs, amplitude: 0.3, seed: 7)
            return segmenter.push(
                speech + Self.silence(durationMs: 540) + Self.speechLikeWave(durationMs: 1_000, amplitude: 0.3, seed: 8),
                estimator: &estimator
            ).count
        }
        #expect(segments(speechMs: 9_000) == 1)
        #expect(segments(speechMs: 3_000) == 0)
    }

    @Test
    func aSoftVoiceIsSpeechAndASteadyRoomIsNot() {
        // About -52 dBFS: far below what used to be the fixed floor.
        var segmenter = MeetingSegmenter(track: .others)
        var estimator = MeetingEnergyActivityEstimator()
        let soft = Self.silence(durationMs: 512) + Self.speechLikeWave(durationMs: 2_000, amplitude: 0.01, seed: 3) + Self.silence(durationMs: 1_200)
        #expect(segmenter.push(soft, estimator: &estimator).count == 1)

        var room = MeetingSegmenter(track: .others)
        var roomEstimator = MeetingEnergyActivityEstimator()
        #expect(room.push(Self.noiseWave(durationMs: 20_000, amplitude: 0.006, seed: 4), estimator: &roomEstimator).isEmpty)
        #expect(room.flush().isEmpty)
    }

    /// About -52 dBFS, with quiet before and after.
    private static let softVoice = silence(durationMs: 512) + speechLikeWave(durationMs: 2_000, amplitude: 0.01, seed: 3)
        + silence(durationMs: 1_500)

    @Test(arguments: [true, false])
    func aSoftVoiceIsHeardWithHeadphones(reachesTheRoom: Bool) async throws {
        let transcriber = MeetingTranscriber(
            decoder: FakeDecoder { _, _, _ in "Softly" }, dictionaryLookupProvider: Self.fixedDictionary([])
        )
        try await transcriber.start()
        await transcriber.outputChanged(reachesTheRoom: reachesTheRoom)
        await transcriber.pushAudio(Self.softVoice, track: .you, enqueuedAtMs: 4_012)
        #expect(await transcriber.processReady(nowMs: 10_000).map(\.text) == (reachesTheRoom ? [] : ["Softly"]))
    }

    /// A Bluetooth speaker looks like headphones until the others come back through the microphone.
    @Test
    func anEchoShowsThatTheHeadphonesAreASpeaker() async throws {
        let transcriber = MeetingTranscriber(
            decoder: FakeDecoder { track, _, _ in track == .you ? "Softly" : "Bom dia" },
            dictionaryLookupProvider: Self.fixedDictionary([])
        )
        try await transcriber.start()
        await transcriber.outputChanged(reachesTheRoom: false)
        let others = Self.speechLikeWave(durationMs: 3_072, amplitude: 0.45, seed: 42, baseFrequency: 175)
        let echo = Self.delayedAttenuatedEcho(from: others, delayMs: 60, gain: 0.25, noiseAmplitude: 0, seed: 9)
        await transcriber.pushAudio(others + Self.silence(durationMs: 1_500), track: .others, enqueuedAtMs: 4_572)
        await transcriber.pushAudio(echo + Self.silence(durationMs: 1_500), track: .you, enqueuedAtMs: 4_632)
        #expect(await transcriber.processReady(nowMs: 20_000).filter { !$0.droppedByEcho }.map(\.text) == ["Bom dia"])
        await transcriber.pushAudio(Self.softVoice, track: .you, enqueuedAtMs: 24_012)
        #expect(await transcriber.processReady(nowMs: 40_000).isEmpty)

        // The next output is judged afresh.
        await transcriber.outputChanged(reachesTheRoom: false)
        await transcriber.pushAudio(Self.softVoice, track: .you, enqueuedAtMs: 44_012)
        #expect(await transcriber.processReady(nowMs: 60_000).map(\.text) == ["Softly"])
    }

    @Test
    func segmenterFlushPadsTrailingSpeechAndRetainsZeroAudio() {
        var segmenter = MeetingSegmenter(track: .you)
        var estimator = MeetingEnergyActivityEstimator()

        // 600 ms trailing speech without silence hangover.
        let tail = Self.speechLikeWave(durationMs: 600, amplitude: 0.3, seed: 9)
        let mid = segmenter.push(tail, enqueuedAtMs: 600, estimator: &estimator)
        #expect(mid.isEmpty)
        #expect(segmenter.bufferedSampleCount > 0)

        let flushed = segmenter.flush(enqueuedAtMs: 800)
        #expect(flushed.count == 1)
        #expect(flushed[0].durationMs >= 1_000)
        #expect(segmenter.bufferedSampleCount == 0)
    }

    // MARK: - Pipeline Ordering, Deferral & Layer 1 Decode Skip

    @Test
    func transcriberPrioritizesOthersDefersYouAndSkipsDecodeForAcousticEcho() async throws {
        let decoder = FakeDecoder { track, _, _ in
            switch track {
            case .others: "Let us finalize the Q4 roadmap."
            case .you: "grrbl nonsense bleed"
            }
        }
        let transcriber = MeetingTranscriber(
            decoder: decoder,
            config: .init(youDeferralMs: 2_000),
            dictionaryLookupProvider: Self.fixedDictionary(["let", "us", "finalize", "the", "roadmap"])
        )
        try await transcriber.start()

        let othersWave = Self.speechLikeWave(durationMs: 2_000, amplitude: 0.45, seed: 44)
        let bleedWave = Self.delayedAttenuatedEcho(
            from: othersWave,
            delayMs: 120,
            gain: 0.25,
            noiseAmplitude: 0.006,
            seed: 45
        )

        // Enqueue `You` BEFORE `Others` to verify priority ordering.
        await transcriber.enqueue(MeetingSpeechSegment(track: .you, startMs: 0, endMs: 2_000, samples: bleedWave, enqueuedAtMs: 2_000))
        await transcriber.enqueue(MeetingSpeechSegment(track: .others, startMs: 0, endMs: 2_000, samples: othersWave, enqueuedAtMs: 2_100))

        // At 3_000 ms (only 1 s waited), `Others` decodes immediately while `You` stays deferred.
        let pass1 = await transcriber.processReady(nowMs: 3_000)
        #expect(pass1.count == 1)
        #expect(pass1[0].track == .others)
        #expect(await transcriber.pendingSegmentCount == 1)

        // At 4_100 ms (>= 2 s waited), `You` evaluates and drops at Layer 1 WITHOUT calling the ASR decoder!
        let pass2 = await transcriber.processReady(nowMs: 4_100)
        #expect(pass2.count == 1)
        #expect(pass2[0].track == .you)
        #expect(pass2[0].droppedByEcho)
        #expect(pass2[0].echoReason == .acousticCorrelation)

        let snap = await decoder.snapshot()
        #expect(snap.acquires == 1)
        #expect(snap.calls.count == 1) // Only `Others` was decoded!
        #expect(snap.calls[0].track == .others)

        _ = await transcriber.stop(nowMs: 4_500)
        let afterStop = await decoder.snapshot()
        #expect(afterStop.releases == 1)
        #expect(await transcriber.echoReferenceSampleCount == 0)
    }

    @Test
    func memoryPressureKeepsAnActiveMeetingAndSleepReleasesIt() async throws {
        let decoder = FakeDecoder { _, _, _ in "hello" }
        let transcriber = MeetingTranscriber(
            decoder: decoder,
            dictionaryLookupProvider: Self.fixedDictionary(["hello"])
        )
        try await transcriber.start()
        await transcriber.pushAudio(
            Self.speechLikeWave(durationMs: 2_000, amplitude: 0.3, seed: 1),
            track: .others,
            enqueuedAtMs: 0
        )
        let references = await transcriber.echoReferenceSampleCount
        let buffered = await transcriber.bufferedSegmenterSampleCount
        let pending = await transcriber.pendingSegmentCount
        #expect(buffered + pending > 0)

        await transcriber.handleMemoryPressure()
        #expect(await transcriber.echoReferenceSampleCount == references)
        #expect(await transcriber.bufferedSegmenterSampleCount == buffered)
        #expect(await transcriber.pendingSegmentCount == pending)
        #expect(await decoder.snapshot().releases == 0)

        await transcriber.handleSystemSleep()
        #expect(await transcriber.echoReferenceSampleCount == 0)
        #expect(await decoder.snapshot().releases == 1)
    }

    // MARK: - Cleanup Pipeline (Sanitizer + Custom Words + Developer Vocabulary)

    @Test
    func transcriberAppliesFillerRemovalAndCustomWordsAndDeveloperVocabulary() async throws {
        let customWords = [
            VoiceCustomWord(id: UUID(), term: "Rasc", alias: "rask", createdAt: Date(timeIntervalSince1970: 0))
        ]
        let decoder = FakeDecoder { _, _, _ in
            "Uh, um, we need to deploy the the rask backend with supa base ... <unk>"
        }
        let transcriber = MeetingTranscriber(
            decoder: decoder,
            config: .init(youDeferralMs: 0, useDeveloperVocabulary: true),
            customWords: customWords,
            dictionaryLookupProvider: Self.fixedDictionary([
                "we", "need", "to", "deploy", "the", "backend", "with", "base"
            ])
        )
        try await transcriber.start()
        await transcriber.enqueue(MeetingSpeechSegment(
            track: .others,
            startMs: 0,
            endMs: 2_000,
            samples: Self.speechLikeWave(durationMs: 2_000, amplitude: 0.3, seed: 1),
            enqueuedAtMs: 2_000
        ))
        let emitted = await transcriber.stop(nowMs: 2_500)
        #expect(emitted.count == 1)
        let text = emitted[0].text
        #expect(!text.contains("<unk>"))
        #expect(!text.contains("..."))
        #expect(!text.contains("the the"))
        #expect(!text.lowercased().hasPrefix("uh"))
        #expect(text.contains("Rasc"))
        #expect(text.contains("Supabase"))
    }

    // MARK: - 60-Minute Synthetic Two-Track Bounded-Memory & Ordering Stress Test

    @Test
    func sixtyMinuteSyntheticTwoTrackMeetingStaysBoundedAndOrdered() async throws {
        let decoder = FakeDecoder { track, _, idx in
            track == .others ? "others line \(idx)" : "you unique line \(idx)"
        }
        let transcriber = MeetingTranscriber(
            decoder: decoder,
            config: .init(youDeferralMs: 2_000, useDeveloperVocabulary: false),
            dictionaryLookupProvider: Self.fixedDictionary([])
        )
        try await transcriber.start()

        let chunkDurationMs = 1_000
        let totalMinutes = 60
        let totalSeconds = totalMinutes * 60
        let expectedMaxRefSamples = 35 * Self.sampleRate

        // Precompute reusable 1 s speech & silence waveforms so the 60-minute simulation finishes fast.
        let youSpeech = Self.speechLikeWave(durationMs: chunkDurationMs, amplitude: 0.32, seed: 201, baseFrequency: 135)
        let othersSpeech = Self.speechLikeWave(durationMs: chunkDurationMs, amplitude: 0.36, seed: 202, baseFrequency: 245)
        let quiet = Self.silence(durationMs: chunkDurationMs)

        var lastYouStartMs = -1
        var lastOthersStartMs = -1
        var totalEmissions = 0
        var maxObservedRefSamples = 0

        for sec in 0..<totalSeconds {
            let nowMs = (sec + 1) * 1_000
            let phase = sec % 20
            // Alternate turns with silence gaps so both segmenters emit cleanly throughout the full hour.
            let othersChunk = (0...2).contains(phase) ? othersSpeech : quiet
            let youChunk = (10...12).contains(phase) ? youSpeech : quiet

            await transcriber.pushAudio(othersChunk, track: .others, enqueuedAtMs: nowMs)
            await transcriber.pushAudio(youChunk, track: .you, enqueuedAtMs: nowMs)

            let refCount = await transcriber.echoReferenceSampleCount
            if refCount > maxObservedRefSamples { maxObservedRefSamples = refCount }
            #expect(refCount <= expectedMaxRefSamples)

            if sec % 5 == 0 {
                let batch = await transcriber.processReady(nowMs: nowMs)
                for emission in batch where !emission.droppedByEcho {
                    totalEmissions += 1
                    switch emission.track {
                    case .others:
                        #expect(emission.startMs >= lastOthersStartMs)
                        lastOthersStartMs = emission.startMs
                    case .you:
                        #expect(emission.startMs >= lastYouStartMs)
                        lastYouStartMs = emission.startMs
                    }
                }
            }
        }

        let finalBatch = await transcriber.stop(nowMs: totalSeconds * 1_000 + 3_000)
        for emission in finalBatch where !emission.droppedByEcho {
            totalEmissions += 1
            switch emission.track {
            case .others:
                #expect(emission.startMs >= lastOthersStartMs)
                lastOthersStartMs = emission.startMs
            case .you:
                #expect(emission.startMs >= lastYouStartMs)
                lastYouStartMs = emission.startMs
            }
        }

        #expect(totalEmissions == 360) // 180 turns * 2 speakers across 60 minutes
        #expect(maxObservedRefSamples == expectedMaxRefSamples)
        #expect(await transcriber.echoReferenceSampleCount == 0)
        #expect(await transcriber.bufferedSegmenterSampleCount == 0)
        #expect(await transcriber.pendingSegmentCount == 0)

        let metrics = await transcriber.metrics
        #expect(metrics.emittedOthersSegments == 180)
        #expect(metrics.emittedYouSegments == 180)
        #expect(metrics.failedSegments == 0)
        let snap = await decoder.snapshot()
        #expect(snap.acquires == 1)
        #expect(snap.releases == 1)
    }
}
