import CoreGraphics
import Foundation
import IOKit.ps

/// Prepares the installed speech model once after a macOS update, before anyone is waiting for it.
///
/// Core ML keeps its prepared copy of a model in a folder named after the macOS build, so an
/// update leaves the next load to start over (11–20 s on an M3 Pro). This loads the model once,
/// with the Mac on power and nobody using it. It never opens the microphone.
@MainActor
final class VoiceModelUpkeep {
    static let preferenceKey = "voiceModelPreparedSystem"

    private let preferences: UserDefaults
    private let system: String
    private let isGoodMoment: @MainActor () -> Bool
    private let interval: Duration
    private var task: Task<Void, Never>?

    init(
        preferences: UserDefaults,
        system: String = ProcessInfo.processInfo.operatingSystemVersionString,
        isGoodMoment: @escaping @MainActor () -> Bool = VoiceModelUpkeep.macIsIdleOnPower,
        interval: Duration = .seconds(300)
    ) {
        self.preferences = preferences
        self.system = system
        self.isGoodMoment = isGoodMoment
        self.interval = interval
    }

    var isNeeded: Bool { preferences.string(forKey: Self.preferenceKey) != system }

    /// Every successful load counts, including the one a recording started.
    func modelLoaded() {
        guard isNeeded else { return }
        preferences.set(system, forKey: Self.preferenceKey)
    }

    /// Looks for a good moment every few minutes until the model has been loaded on this
    /// system, then stops. `prepare` returns false to be asked again later.
    func start(prepare: @escaping @MainActor () -> Bool) {
        guard task == nil, isNeeded else { return }
        task = Task { [weak self] in
            while let self, self.isNeeded {
                if self.isGoodMoment(), prepare() { break }
                do { try await Task.sleep(for: self.interval, tolerance: self.interval / 5) } catch { return }
            }
            self?.task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    static func macIsIdleOnPower() -> Bool {
        let process = ProcessInfo.processInfo
        guard !process.isLowPowerModeEnabled,
              process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
              let anyInput = CGEventType(rawValue: ~0),
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) >= 120
        else { return false }
        let source = IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())
        return source?.takeUnretainedValue() as String? == kIOPSACPowerValue
    }
}
