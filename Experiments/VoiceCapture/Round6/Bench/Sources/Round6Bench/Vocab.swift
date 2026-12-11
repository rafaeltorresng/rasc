import AppKit
import FluidAudio
import Foundation

// Round 7 `vocab`: raw / sanitized / corrected text for every clip with the REAL app VoiceGlossary and
// VoiceDeveloperVocabulary (copied verbatim by build_bench.py), vocabulary forced on.
//   --reuse PREV.jsonl   skip ASR; reuse `raw` from an earlier vocab run (to try other aliases fast)
//   --aliases FILE.json  [{"term": "...", "alias": "..."}] added as user words (same path as Custom Words)

func runVocab() async throws {
    let out = JSONLines(required("out"))
    var reuse: [String: String] = [:]
    if let path = arguments["reuse"] {
        for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
            if let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               obj["event"] as? String == "clip", let id = obj["id"] as? String, let raw = obj["raw"] as? String {
                reuse[id] = raw
            }
        }
    }
    var userWords: [VoiceCustomWord] = []
    if let path = arguments["aliases"] {
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [[String: String]] ?? []
        userWords = rows.map { VoiceCustomWord(id: UUID(), term: $0["term"]!, alias: $0["alias"], createdAt: Date(timeIntervalSince1970: 1)) }
    }
    let builtIn = VoiceDeveloperVocabulary.builtIn(excluding: userWords, enabled: true)
    let words = userWords + builtIn
    let glossary = VoiceGlossary(words: userWords, builtIn: builtIn)

    var models: AsrModels?
    var loadMs = 0.0
    if reuse.isEmpty { (models, loadMs) = try await loadModels() }
    let languages = await MainActor.run { NSSpellChecker.shared.availableLanguages }
    out.write(["event": "setup", "modelLoadMs": loadMs, "terms": words.count, "userWords": userWords.count,
               "spellLanguages": languages.filter { $0.hasPrefix("en") || $0.hasPrefix("pt") || $0.hasPrefix("es") }])

    for clip in try clips() {
        var raw = reuse[clip.id] ?? ""
        var asrMs = 0.0
        if let models {
            var samples = try loadSamples(clip.audio)
            if samples.count < 16_000 { samples.append(contentsOf: repeatElement(0, count: 16_000 - samples.count)) }
            let manager = AsrManager()
            try await manager.initialize(models: models)
            let start = ContinuousClock.now
            raw = try await VoiceRecordingTranscription.transcribe(samples, using: manager)
            asrMs = ms(start.duration(to: .now))
            await manager.cleanup()
        } else if reuse[clip.id] == nil {
            continue
        }
        let sanitized = VoiceTranscriptSanitizer.clean(raw)
        let isDictionaryWord = await MainActor.run { VoiceGlossary.dictionaryLookup(for: sanitized) }
        let start = ContinuousClock.now
        let corrected = glossary.correct(sanitized, isDictionaryWord: isDictionaryWord)
        out.write(["event": "clip", "id": clip.id, "set": clip.set, "group": clip.group, "raw": raw,
                   "sanitized": sanitized, "corrected": corrected, "asrMs": asrMs,
                   "correctMs": ms(start.duration(to: .now))])
    }
}
