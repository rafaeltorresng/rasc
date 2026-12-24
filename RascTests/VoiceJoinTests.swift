import FluidAudio
import Foundation
import Testing
@testable import Rasc

/// Two model windows of one recording: the join must not invent the end of a sentence.
struct VoiceJoinTests {
    private actor Script {
        private var texts: [String]
        private(set) var lengths: [Int] = []

        init(_ texts: [String]) { self.texts = texts }

        func next(_ count: Int) -> String {
            lengths.append(count)
            return texts.isEmpty ? "" : texts.removeFirst()
        }
    }

    /// Silence: the decodes are scripted, and gap recovery has nothing to retry.
    private static let recording = [Float](repeating: 0, count: 16_000 * 24)

    private static func transcribe(_ texts: [String]) async throws -> (text: String, lengths: [Int]) {
        let script = Script(texts)
        let text = try await VoiceRecordingTranscription.transcribe(recording) {
            ASRResult(text: await script.next($0.count), confidence: 1, duration: 0, processingTime: 0, tokenTimings: [])
        }
        return (text.text, await script.lengths)
    }

    @Test(arguments: [
        // A lowercase next word proves the period false, with no further reading.
        (["tomar os medicamentos.", "para superar a dor."], "tomar os medicamentos para superar a dor."),
        // The reading across the cut runs the words together.
        (["and I do not.", "Want to promise.", "I do not want to promise."], "and I do not want to promise."),
        (["entender a fala", "Por causa disso.", "a fala por causa"], "entender a fala por causa disso."),
        // It keeps a capital it writes too: a name.
        (["we met in.", "Paris last year.", "met in Paris last"], "we met in Paris last year."),
    ])
    func removesAJoinTheSpeechDoesNotHave(script: [String], expected: String) async throws {
        #expect(try await Self.transcribe(script).text == expected)
    }

    @Test(arguments: [
        // Names written with a small first letter can open a sentence, so the audio is asked.
        (["Já enviei o build.", "iOS ainda falta.", "o build. iOS ainda"], "Já enviei o build. iOS ainda falta."),
        (["We sell pens, etc.", "and we ship."], "We sell pens, etc. and we ship."),
        // The reading across the cut ends the sentence there too.
        (["They did not survive.", "He left.", "not survive. He left"], "They did not survive. He left."),
        // It hears other words, or the same pair twice: nothing to go on.
        (["É um destino.", "Nos lagos.", "um destaque nos lagos"], "É um destino. Nos lagos."),
        (["and then we.", "Go home.", "we go and we go"], "and then we. Go home."),
        (["Espera...", "depois eu vejo."], "Espera... depois eu vejo."),
        (["Isso vale?", "Claro que sim."], "Isso vale? Claro que sim."),
    ])
    func keepsARealOne(script: [String], expected: String) async throws {
        #expect(try await Self.transcribe(script).text == expected)
    }

    @Test func theReadingAcrossTheCutFitsOneModelWindow() async throws {
        let lengths = try await Self.transcribe(["we do not.", "Want it.", "do not want it"]).lengths
        #expect(lengths.count == 3)
        #expect(lengths.last == 16_000 * 14)
    }

    /// The corrector needs to know which words the model doubted, whichever window they came from.
    @Test func theJoinedReadingKeepsEveryWordsConfidence() async throws {
        let script = Script(["we do not.", "Want it.", "do not want it"])
        let decode: VoiceRecordingTranscription.Decode = {
            let text = await script.next($0.count)
            let tokens = text.split(separator: " ").flatMap { word in
                [(" " + word.prefix(1), Float(0.9)), (String(word.dropFirst()), word == "Want" ? 0.3 : 0.95)]
            }.filter { !$0.0.isEmpty }.enumerated().map { index, token in
                TokenTiming(token: token.0, tokenId: index, startTime: Double(index) * 0.1, endTime: Double(index) * 0.1 + 0.1, confidence: token.1)
            }
            return ASRResult(text: text, confidence: 1, duration: 0, processingTime: 0, tokenTimings: tokens)
        }
        let reading = try await VoiceRecordingTranscription.transcribe(Self.recording, decode: decode)
        #expect(reading.text == "we do not want it.")
        #expect(reading.words.map { $0.text.trimmingCharacters(in: .whitespaces) } == ["we", "do", "not.", "Want", "it."])
        #expect(reading.words.map(\.confidence) == [0.9, 0.9, 0.9, 0.3, 0.9])
    }

    @Test func liveWindowsCommitTheSameText() async throws {
        let script = Script(["we do not.", "Want it.", "do not want it"])
        let decode: VoiceRecordingTranscription.Decode = {
            ASRResult(text: await script.next($0.count), confidence: 1, duration: 0, processingTime: 0, tokenTimings: [])
        }
        var live = VoiceIncrementalTranscription()
        try await live.append(Self.recording, decode: decode)
        #expect(try await live.finish(Self.recording, decode: decode)?.text == "we do not want it.")
    }
}
