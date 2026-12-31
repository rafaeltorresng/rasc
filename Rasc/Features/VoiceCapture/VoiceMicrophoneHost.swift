import Foundation

/// What `VoiceMicrophoneHost` needs from a microphone: `VoiceMicrophone` in the app, a fake in tests.
protocol VoiceRecordingDevice: AnyObject, Sendable {
    func start(id: UUID, onRouteChange: @escaping @Sendable () -> Void) async throws -> MicBuffer
    func stop(id: UUID) async
}

/// Owns the microphone Voice records with and never waits on it without a limit. macOS audio calls
/// can block forever, for example around a Bluetooth change, and a blocked `VoiceMicrophone` could
/// not serve the next recording either. One that runs out of time is replaced by a fresh one and
/// told to stop, which it does as soon as macOS lets go of it.
actor VoiceMicrophoneHost {
    /// Opening may retry for a second and wait for a Bluetooth headset; closing is immediate.
    static let startLimit: Duration = .seconds(8)
    static let stopLimit: Duration = .milliseconds(1500)
    /// Each hung microphone keeps a thread, and possibly the device, until macOS lets go.
    private static let maximumHung = 2

    private let startLimit: Duration
    private let stopLimit: Duration
    private let makeDevice: @Sendable () -> any VoiceRecordingDevice
    private var device: any VoiceRecordingDevice
    private var hung = 0

    init(
        startLimit: Duration = VoiceMicrophoneHost.startLimit,
        stopLimit: Duration = VoiceMicrophoneHost.stopLimit,
        makeDevice: @escaping @Sendable () -> any VoiceRecordingDevice
    ) {
        self.startLimit = startLimit
        self.stopLimit = stopLimit
        self.makeDevice = makeDevice
        device = makeDevice()
    }

    func start(id: UUID, onRouteChange: @escaping @Sendable () -> Void) async throws -> MicBuffer {
        guard hung < Self.maximumHung else { throw VoiceAudioIssue.noInput }
        let device = self.device
        let started = await BoundedWait.run(startLimit) { () -> Result<MicBuffer, any Error> in
            do { return .success(try await device.start(id: id, onRouteChange: onRouteChange)) }
            catch { return .failure(error) }
        }
        guard let started else {
            replace(device, stopping: id)
            throw VoiceAudioIssue.noInput
        }
        return try started.get()
    }

    /// Returns once the microphone is closed or the limit passes; the recording is readable either way.
    func stop(id: UUID) async {
        let device = self.device
        if await BoundedWait.run(stopLimit, { await device.stop(id: id) }) == nil {
            replace(device, stopping: id)
        }
    }

    private func replace(_ hungDevice: any VoiceRecordingDevice, stopping id: UUID) {
        // Start and stop can both run out of time on the same microphone.
        guard hungDevice === device else { return }
        device = makeDevice()
        hung += 1
        Task {
            await hungDevice.stop(id: id)
            hung -= 1
        }
    }
}

enum BoundedWait {
    /// The result of `work`, or nil once `limit` passes. Work that runs late is left to end by
    /// itself: a blocked system call cannot be cancelled. Cancelling the caller cancels `work` but
    /// still waits for it, up to the limit.
    static func run<Value: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let race = Race<Value>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                race.begin(continuation)
                race.adopt(
                    work: Task.detached(priority: .userInitiated) { race.end(with: await work()) },
                    timer: Task.detached(priority: .userInitiated) {
                        // Time asleep does not count.
                        do { try await Task.sleep(for: limit, clock: .suspending) } catch { return }
                        race.end(with: nil)
                    }
                )
            }
        } onCancel: {
            race.cancelWork()
        }
    }

    /// Resumes its continuation once, with whichever of the work and the timer ends first.
    private final class Race<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value?, Never>?
        private var work: Task<Void, Never>?
        private var timer: Task<Void, Never>?
        private var isCancelled = false

        func begin(_ continuation: CheckedContinuation<Value?, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        func adopt(work: Task<Void, Never>, timer: Task<Void, Never>) {
            let (hasEnded, isCancelled) = lock.withLock {
                self.work = work
                self.timer = timer
                return (continuation == nil, self.isCancelled)
            }
            if isCancelled { work.cancel() }
            if hasEnded { timer.cancel() }
        }

        func end(with value: Value?) {
            let (continuation, timer) = lock.withLock {
                defer { self.continuation = nil }
                return (self.continuation, self.timer)
            }
            timer?.cancel()
            continuation?.resume(returning: value)
        }

        func cancelWork() {
            let work = lock.withLock {
                isCancelled = true
                return self.work
            }
            work?.cancel()
        }
    }
}
