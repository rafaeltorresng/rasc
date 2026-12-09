// Short-clip blank probe against the pinned FluidAudio checkout. Standalone
// executable: put it in a SwiftPM package that depends only on FluidAudio, e.g.
//   .package(path: "<repo>/.derivedData/Rasc/SourcePackages/checkouts/FluidAudio")
// Build with `swift build -c release`, then:
//   ShortClipProbe <model-dir> base,lead200,lead1000,retry:lead200/lead1000 <16 kHz mono Int16 WAVs>
//   ShortClipProbe <model-dir> crops <WAVs>                 (0.5–2.5 s crops at gain 1 and 0.25)
//   ShortClipProbe <model-dir> base,lead200,lead1000 synth:gauss:50:1500 ...   (non-speech controls)
// Output is JSON lines; score with score_short_clips.py. Use a copied model folder, never personal data.
import FluidAudio
import Foundation

func readWav16(_ path: String) -> [Float] {
    let data = try! Data(contentsOf: URL(fileURLWithPath: path))
    var offset = 12
    while offset + 8 <= data.count {
        let id = String(data: data[offset..<offset + 4], encoding: .ascii)!
        let size = (0..<4).reduce(0) { $0 | Int(data[offset + 4 + $1]) << (8 * $1) }
        if id == "data" {
            let body = Data(data[(offset + 8)..<min(data.count, offset + 8 + size)])
            return body.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
        }
        offset += 8 + size + (size & 1)
    }
    fatalError("No data chunk in \(path)")
}

/// "base" mirrors VoiceModel (pad to 1 s); "leadN"/"trailN" add N ms of digital silence.
func variant(_ name: String, _ source: [Float]) -> [Float] {
    var samples = source
    for part in name.split(separator: "+") {
        if part.hasPrefix("lead") { samples = [Float](repeating: 0, count: Int(part.dropFirst(4))! * 16) + samples }
        if part.hasPrefix("trail") { samples += [Float](repeating: 0, count: Int(part.dropFirst(5))! * 16) }
    }
    if samples.count < 16_000 { samples += [Float](repeating: 0, count: 16_000 - samples.count) }
    return samples
}

func synth(_ kind: String) -> [Float] {
    var rng = SystemRandomNumberGenerator()
    let parts = kind.split(separator: ":")
    let amplitude = Float(Int(parts[1])!) / 10_000
    let count = Int(parts[2])! * 16
    func gauss() -> Float {
        let u1 = Float.random(in: 1e-7..<1, using: &rng), u2 = Float.random(in: 0..<1, using: &rng)
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
    switch parts[0] {
    case "gauss": return (0..<count).map { _ in amplitude * gauss() }
    case "brown": var x: Float = 0; return (0..<count).map { _ in x = 0.995 * x + 0.1 * gauss(); return amplitude * x }
    case "burst": return (0..<count).map { i in (i / 1600) % 3 == 0 ? amplitude * gauss() : 0.0002 * gauss() }
    case "hum": return (0..<count).map { i in amplitude * Float(sin(2 * .pi * 120 * Double(i) / 16_000)) + 0.0003 * gauss() }
    default: fatalError("Unknown control \(kind)")
    }
}

func signalFrames(_ samples: [Float]) -> Int {
    stride(from: 0, to: samples.count - 1279, by: 1280).filter { start in
        samples[start..<(start + 1280)].reduce(0) { $0 + $1 * $1 } > 1280 * 0.000_000_36
    }.count
}

func hasWords(_ text: String) -> Bool { text.contains { $0.isLetter || $0.isNumber } }

func emit(_ row: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)
}

let args = CommandLine.arguments
let model = try await AsrModels.loadLocalOnly(from: URL(fileURLWithPath: args[1]), version: .fluidParakeetPro)
let manager = AsrManager()
try await manager.initialize(models: model)
func decode(_ samples: [Float]) async throws -> String { try await manager.transcribe(samples, source: .microphone).text }

if args[2] == "crops" {
    for path in args[3...] {
        let full = readWav16(path)
        guard full.count <= 240_000, full.count > 40_000 else { continue }
        let whole = try await decode(full)
        for (k, seconds) in [0.5, 0.8, 1.2, 1.6, 2.0, 2.5].enumerated() {
            let length = Int(seconds * 16_000)
            let offset = Int(Double(full.count - length) * (Double((k * 37 + path.count) % 100) / 100))
            for gain in [Float(1), 0.25] {
                let crop = full[offset..<(offset + length)].map { $0 * gain }
                let base = try await decode(variant("base", crop))
                var row: [String: Any] = [
                    "id": (path as NSString).lastPathComponent, "sec": seconds, "off": offset, "gain": gain,
                    "whole": whole, "base": base, "active": signalFrames(crop),
                ]
                if !hasWords(base) {
                    for alt in ["lead200", "lead1000", "lead500", "trail1000"] { row[alt] = try await decode(variant(alt, crop)) }
                }
                try emit(row)
            }
        }
    }
    exit(0)
}

let variants = args[2].split(separator: ",").map(String.init)
for path in args[3...] {
    let source = path.hasPrefix("synth:") ? synth(String(path.dropFirst(6))) : readWav16(path)
    var row: [String: Any] = ["id": (path as NSString).lastPathComponent]
    for name in variants {
        if name.hasPrefix("retry:") {
            // First non-empty retry, in order (the rejected strategy).
            var text = try await decode(variant("base", source))
            for alt in name.dropFirst(6).split(separator: "/") where !hasWords(text) {
                text = try await decode(variant(String(alt), source))
            }
            row[name] = text
        } else {
            row[name] = try await decode(variant(name, source))
        }
    }
    try emit(row)
}
