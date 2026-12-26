import AVFoundation
import FluidAudio
import Foundation

// Long recording bench. VoiceModel, MicBuffer, the live engine and the text passes are the app's own files
// (generated copies). This file replaces the microphone with 512-frame 48 kHz blocks read from a file and
// follows VoiceCapture's listening loop and Stop in logical time: a live read every 500 ms of audio, in
// order. One recording per process, so the peak memory is that recording's. No microphone, no UI, no Rasc
// user data; the transcript goes only to --out.
//
//   LongBench --models DIR --audio F.wav --out F.json [--limit SECONDS] [--batch]
//   --limit: the recorder's limit, when the version's own is shorter than the file.
//   --batch: no live session, the whole recording decoded after Stop.

enum VoiceModelAssets {
    static func availableFolder() throws -> URL { URL(fileURLWithPath: required("models")) }
}

let argv = Array(CommandLine.arguments.dropFirst())
func value(_ key: String) -> String? {
    argv.firstIndex(of: "--" + key).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
}
func required(_ key: String) -> String {
    guard let found = value(key) else { FileHandle.standardError.write(Data("missing --\(key)\n".utf8)); exit(2) }
    return found
}
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

func memory() -> (current: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}

@MainActor func run() async throws {
    let model = VoiceModel()
    try await model.prepare()
    // A first decode and spelling check, so neither load is counted as the recording's.
    let silence = VoiceAudio(samples: [Float](repeating: 0.001, count: 32_000), rate: 16_000, peak: 0.001, activitySeconds: 1)
    _ = try await model.transcribe(silence) {}
    _ = VoiceGlossary.dictionaryLookup(for: "warm up the Dictionaries")
    let idle = memory().current

    let buffer: MicBuffer = if let limit = value("limit").flatMap(Double.init) {
        MicBuffer(rate: 16_000, maxDurationSeconds: limit, compactTo16kDuringCapture: true)
    } else {
        MicBuffer(rate: 16_000, compactTo16kDuringCapture: true)
    }
    _ = buffer.resetRateIfEmpty(48_000)
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: required("audio")))
    precondition(file.processingFormat.sampleRate == 48_000 && file.processingFormat.channelCount == 1)
    let block = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 512)!

    let token = UUID()
    let live = !argv.contains("--batch")
    if live { guard await model.startLive(id: token) else { fatalError("live") } }
    var decodedEnd: Int?
    var sinceRead = 0
    var longestRead = 0.0
    while file.framePosition < file.length {
        try file.read(into: block, frameCount: 512)
        buffer.append(block)
        sinceRead += Int(block.frameLength)
        guard live else { continue }
        let state = buffer.pauseState()
        let start = now()
        if VoicePauseReuse.shouldDecode(state, decodedSpeechEnd: decodedEnd) {
            decodedEnd = state.speechEnd
            guard await model.decodeLive(id: token, from: buffer) != nil else { fatalError("pause read") }
        } else if sinceRead >= 24_000, decodedEnd == nil || decodedEnd != state.speechEnd {
            guard await model.previewLive(id: token, from: buffer) != nil else { fatalError("live read") }
        } else {
            continue
        }
        sinceRead = 0
        longestRead = max(longestRead, now() - start)
    }

    // Stop, at the end of the file.
    let stop = now()
    let plan = live ? VoicePauseReuse.plan(buffer.pauseState(), decodedSpeechEnd: decodedEnd, interrupted: false) : .ordinary
    if plan == .decodeDuringTail { _ = await model.decodeLive(id: token, from: buffer) }
    let audio = buffer.audio()
    var reading: VoiceReading
    if plan != .ordinary, let required = VoicePauseReuse.requiredCount(buffer.pauseState()),
       let kept = await model.commitLive(id: token, audio: audio, minimumCount: required) {
        reading = kept
    } else {
        reading = try await model.transcribe(audio) {}
    }
    let read = now()
    let cleaned = VoiceTranscriptSanitizer.clean(reading.text)
    let glossary = VoiceGlossary(words: [], builtIn: VoiceDeveloperVocabulary.builtIn(excluding: []))
    let lookup = VoiceGlossary.dictionaryLookup(for: cleaned)
    let text = VoiceAddresses.format(glossary.correct(cleaned, heard: reading.words, isDictionaryWord: lookup))
    let done = now()
    let result: [String: Any] = [
        "seconds": audio.seconds, "readMs": read - stop, "textPassesMs": done - read, "longestLiveReadMs": longestRead,
        "idleMB": idle, "peakMB": memory().peak, "afterMB": memory().current, "plan": "\(plan)", "text": text,
    ]
    try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write(to: URL(fileURLWithPath: required("out")))
}

try await run()
