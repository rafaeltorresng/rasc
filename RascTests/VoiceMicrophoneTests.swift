import AVFoundation
import Foundation
import Testing
@testable import Rasc

/// The microphone's owner: hung devices and devices that change during a recording.
@Suite(.serialized)
struct VoiceMicrophoneTests {
    @Test func aHungStopIsReplacedAndTheNextRecordingOpens() async throws {
        let factory = FakeDevices(hang: [.stop, nil])
        let host = VoiceMicrophoneHost(startLimit: .seconds(30), stopLimit: .milliseconds(50)) { factory.make() }
        let first = UUID()
        _ = try await host.start(id: first, onRouteChange: {})
        await host.stop(id: first)
        #expect(factory.devices.count == 2)

        let second = UUID()
        _ = try await host.start(id: second, onRouteChange: {})
        #expect(factory.devices[1].open == second)
        await host.stop(id: second)
        #expect(factory.devices[1].open == nil)
        #expect(factory.devices.count == 2)

        // macOS lets go of the first one at last: it closes too.
        factory.devices[0].letGo()
        try await wait { factory.devices[0].open == nil }
    }

    @Test func aHungStartFailsAndNeverLeavesTheMicrophoneOpen() async throws {
        let factory = FakeDevices(hang: [.start, nil])
        let host = VoiceMicrophoneHost(startLimit: .milliseconds(50), stopLimit: .milliseconds(50)) { factory.make() }
        await #expect(throws: VoiceAudioIssue.self) { try await host.start(id: UUID(), onRouteChange: {}) }
        #expect(factory.devices.count == 2)
        // The late start opens the microphone; the stop waiting behind it closes it.
        factory.devices[0].letGo()
        try await wait { factory.devices[0].stops > 0 && factory.devices[0].open == nil }
    }

    @Test func startingIsRefusedAtOnceWhileTwoMicrophonesHang() async throws {
        let factory = FakeDevices(hang: [.stop, .stop, nil])
        let host = VoiceMicrophoneHost(startLimit: .seconds(30), stopLimit: .milliseconds(50)) { factory.make() }
        for _ in 0..<2 {
            let id = UUID()
            _ = try await host.start(id: id, onRouteChange: {})
            await host.stop(id: id)
        }
        await #expect(throws: VoiceAudioIssue.self) { try await host.start(id: UUID(), onRouteChange: {}) }
        #expect(factory.devices[2].starts == 0)

        factory.devices[0].letGo()
        try await wait { factory.devices[0].open == nil }
        var opened = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !opened, ContinuousClock.now < deadline {
            opened = (try? await host.start(id: UUID(), onRouteChange: {})) != nil
            if !opened { try await Task.sleep(for: .milliseconds(8)) }
        }
        #expect(opened)
        factory.devices[1].letGo()
    }

    /// A headset at another rate connects while speaking: one recording holds both parts.
    @Test func aRecordingGoesOnWithTheMicrophoneThatReplacedIt() async throws {
        let engines = FakeEngines([.init(rate: 48_000, name: "Built-in"), .init(rate: 16_000, name: "Headset")])
        let microphone = VoiceMicrophone(makeEngine: { _, changed in engines.make(changed) })
        nonisolated(unsafe) var ended = false
        let id = UUID()
        let buffer = try await microphone.start(id: id, onRouteChange: { ended = true })
        #expect(buffer.microphoneName == "Built-in")
        engines.made[0].speak(seconds: 1, amplitude: 0.1)
        engines.made[0].change()
        try await wait { engines.made.count == 2 && engines.made[1].isRunning }
        #expect(!engines.made[0].isRunning)
        #expect(buffer.status().isSwitching)
        try await wait { buffer.microphoneName == "Headset" }
        engines.made[1].speak(seconds: 2, amplitude: 0.2)
        #expect(!buffer.status().isSwitching)
        await microphone.stop(id: id)
        #expect(!engines.made[1].isRunning)
        #expect(!ended)

        // 1 s, 200 ms standing for the gap, 2 s, all at 16 kHz, with each part where it belongs.
        let samples = try buffer.audio().mono16k()
        #expect(abs(samples.count - 51_200) < 400)
        func peak(_ range: Range<Int>) -> Float { samples[range].map(abs).max() ?? 0 }
        #expect(abs(peak(2_000..<14_000) - 0.1) < 0.02)
        #expect(peak(16_600..<18_600) < 0.01)
        #expect(abs(peak(21_000..<50_000) - 0.2) < 0.02)
    }

    @Test func aRecordingEndsWhenNoMicrophoneTakesOver() async throws {
        let engines = FakeEngines([.init(rate: 48_000, name: nil)], then: .init(rate: 48_000, name: nil, fails: true))
        let microphone = VoiceMicrophone(makeEngine: { _, changed in engines.make(changed) })
        nonisolated(unsafe) var ended = false
        let id = UUID()
        let buffer = try await microphone.start(id: id, onRouteChange: { ended = true })
        engines.made[0].speak(seconds: 1, amplitude: 0.1)
        engines.made[0].change()
        try await wait { ended }
        #expect(engines.made.allSatisfy { !$0.isRunning })
        await microphone.stop(id: id)
        #expect(try buffer.audio().mono16k().count >= 15_600)
    }

    @Test func stoppingWhileTheMicrophoneChangesOpensNothing() async throws {
        let engines = FakeEngines([], then: .init(rate: 48_000, name: nil))
        let microphone = VoiceMicrophone(makeEngine: { _, changed in engines.make(changed) })
        let id = UUID()
        let buffer = try await microphone.start(id: id, onRouteChange: {})
        engines.made[0].speak(seconds: 1, amplitude: 0.1)
        engines.made[0].change()
        try await wait { buffer.status().isSwitching }
        await microphone.stop(id: id)
        try await Task.sleep(for: .milliseconds(400))
        #expect(engines.made.allSatisfy { !$0.isRunning })
    }

    @Test func aFlappingMicrophoneEndsTheRecording() async throws {
        let engines = FakeEngines([], then: .init(rate: 48_000, name: nil))
        let microphone = VoiceMicrophone(makeEngine: { _, changed in engines.make(changed) })
        nonisolated(unsafe) var ended = false
        let id = UUID()
        let buffer = try await microphone.start(id: id, onRouteChange: { ended = true })
        for change in 1...4 {
            try await wait { engines.made.count == change && engines.made[change - 1].isRunning }
            engines.made[change - 1].speak(seconds: 0.2, amplitude: 0.1)
            #expect(!ended)
            engines.made[change - 1].change()
        }
        try await wait { ended }
        #expect(engines.made.count == 4)
        await microphone.stop(id: id)
        #expect(buffer.audio().seconds > 0.8)
    }

    private func wait(
        until predicate: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(8)) }
        try #require(predicate(), "Timed out waiting for the state", sourceLocation: sourceLocation)
    }
}

/// Hands out fake microphones, each hanging in the call named for it.
final class FakeDevices: @unchecked Sendable {
    private let lock = NSLock()
    private let hang: [FakeDevice.Call?]
    private var made: [FakeDevice] = []
    var devices: [FakeDevice] { lock.withLock { made } }

    init(hang: [FakeDevice.Call?]) { self.hang = hang }

    func make() -> FakeDevice {
        lock.withLock {
            let device = FakeDevice(hang: made.count < hang.count ? hang[made.count] : nil)
            made.append(device)
            return device
        }
    }
}

/// Like `VoiceMicrophone`, serves one call at a time and holds the rest behind a hung one.
final class FakeDevice: VoiceRecordingDevice, @unchecked Sendable {
    enum Call { case start, stop }
    private let queue = DispatchQueue(label: "app.rasc.tests.device")
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var hang: Call?
    private var owner: UUID?
    private var started = 0
    private var stopped = 0
    var open: UUID? { lock.withLock { owner } }
    var starts: Int { lock.withLock { started } }
    var stops: Int { lock.withLock { stopped } }

    init(hang: Call?) { self.hang = hang }

    func letGo() { gate.signal() }

    private func hangIfAsked(_ call: Call) {
        let hangs = lock.withLock {
            defer { if hang == call { hang = nil } }
            return hang == call
        }
        if hangs { gate.wait() }
    }

    func start(id: UUID, onRouteChange: @escaping @Sendable () -> Void) async throws -> MicBuffer {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                hangIfAsked(.start)
                lock.withLock { owner = id; started += 1 }
                let buffer = MicBuffer(rate: 16_000)
                [Float](repeating: 0.05, count: 1_600).withUnsafeBufferPointer { buffer.append($0) }
                continuation.resume(returning: buffer)
            }
        }
    }

    func stop(id: UUID) async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                hangIfAsked(.stop)
                lock.withLock { if owner == id { owner = nil }; stopped += 1 }
                continuation.resume()
            }
        }
    }
}

private final class FakeEngines: @unchecked Sendable {
    struct Script {
        let rate: Double
        let name: String?
        var fails = false
    }

    private let lock = NSLock()
    private let scripts: [Script]
    private let last: Script?
    private var engines: [FakeEngine] = []
    var made: [FakeEngine] { lock.withLock { engines } }

    init(_ scripts: [Script], then last: Script? = nil) {
        self.scripts = scripts
        self.last = last
    }

    func make(_ changed: @escaping @Sendable () -> Void) -> FakeEngine {
        lock.withLock {
            let engine = FakeEngine(engines.count < scripts.count ? scripts[engines.count] : last ?? scripts[scripts.count - 1], changed)
            engines.append(engine)
            return engine
        }
    }
}

private final class FakeEngine: VoiceInputEngine, @unchecked Sendable {
    let format: AVAudioFormat
    let usesChosenDevice = true
    let microphoneName: String?
    private let fails: Bool
    private let changed: @Sendable () -> Void
    private let lock = NSLock()
    private var receive: (@Sendable (AVAudioPCMBuffer, Duration) -> Void)?
    var isRunning: Bool { lock.withLock { receive != nil } }

    init(_ script: FakeEngines.Script, _ changed: @escaping @Sendable () -> Void) {
        format = AVAudioFormat(standardFormatWithSampleRate: script.rate, channels: 1)!
        microphoneName = script.name
        fails = script.fails
        self.changed = changed
    }

    func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Duration) -> Void) throws {
        if fails { throw VoiceAudioIssue.noInput }
        lock.withLock { self.receive = receive }
    }

    func stop() { lock.withLock { receive = nil } }
    func change() { changed() }

    /// Sends a tone at once, in the blocks a real tap uses.
    func speak(seconds: Double, amplitude: Float) {
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        block.frameLength = 512
        for start in stride(from: 0, to: Int(format.sampleRate * seconds), by: 512) {
            for frame in 0..<512 {
                block.floatChannelData![0][frame] = amplitude * Float(sin(Double(start + frame) * 2 * .pi * 220 / format.sampleRate))
            }
            lock.withLock { receive }?(block, .zero)
        }
    }
}
