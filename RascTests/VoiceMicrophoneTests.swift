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
