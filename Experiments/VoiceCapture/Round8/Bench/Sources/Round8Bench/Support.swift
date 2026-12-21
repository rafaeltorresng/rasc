import AVFoundation
import CoreML
import Darwin
import Foundation

// Round 8 bench support, shared by Round8Bench and NanoBench. Never reads Rasc user data: model folders
// are scratch copies, manifests point at public or synthetic corpora, transcripts go only to --out.

struct Clip: Decodable {
    let id: String
    let set: String
    let audio: String
    let language: String
    let category: String
    let reference: String
    let seconds: Double
}

let argv = Array(CommandLine.arguments.dropFirst())
let command = argv.first ?? "help"
let arguments: [String: String] = {
    var out: [String: String] = [:]
    var i = 1
    while i < argv.count {
        guard argv[i].hasPrefix("--") else { i += 1; continue }
        let key = String(argv[i].dropFirst(2))
        if i + 1 < argv.count, !argv[i + 1].hasPrefix("--") { out[key] = argv[i + 1]; i += 2 } else { out[key] = "1"; i += 1 }
    }
    return out
}()

func required(_ key: String) -> String {
    guard let value = arguments[key] else { FileHandle.standardError.write(Data("missing --\(key)\n".utf8)); exit(2) }
    return value
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

func footprint() -> (current: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    guard result == KERN_SUCCESS else { return (0, 0) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}

func loadSamples(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = file.processingFormat
    guard format.sampleRate == 16_000, format.channelCount == 1,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
    else { throw NSError(domain: "Round8", code: 1, userInfo: [NSLocalizedDescriptionKey: "need 16 kHz mono: \(path)"]) }
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

func clips() throws -> [Clip] {
    var all = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: required("manifest"))))
    if let sets = arguments["sets"]?.split(separator: ",").map(String.init) { all = all.filter { sets.contains($0.set) } }
    if let limit = arguments["limit"].flatMap(Int.init) { all = Array(all.prefix(limit)) }
    return all
}

final class JSONLines {
    private let handle: FileHandle
    init(_ path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)!
    }
    func write(_ object: [String: Any]) {
        var data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        data.append(0x0A)
        handle.write(data)
    }
}

/// Row keys match Round5/scripts/score_round5.py.
func row(_ clip: Clip, text: String, ms: Double, run: Int, first: Bool) -> [String: Any] {
    ["event": "clip", "id": clip.id, "set": clip.set, "language": clip.language, "category": clip.category,
     "reference": clip.reference, "transcript": text, "audioSeconds": clip.seconds, "run": run,
     "transcribeTotalMs": ms, "realTimeFactor": ms / 1000 / clip.seconds, "coldFirstClip": first]
}
