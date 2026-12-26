import Foundation
import Network

/// Why the speech model is not ready, in the words every surface shows next to Retry.
enum VoiceModelProblem: Equatable, Sendable {
    /// The connection dropped during a download the person asked for. It resumes by itself.
    case connection
    case download
    case space(needed: Int64)
    /// The files are here, but Core ML did not load them.
    case load
    /// The folder chosen in Settings is not the pinned model.
    case folder

    init(downloadError error: Error) {
        let failure = error as NSError
        if let space = Self.spaceProblem(error) {
            self = space
        } else if failure.domain == NSURLErrorDomain, Self.connectionCodes.contains(failure.code) {
            self = .connection
        } else {
            self = .download
        }
    }

    init(prepareError error: Error) {
        self = Self.spaceProblem(error) ?? .load
    }

    init(importError error: Error) {
        self = Self.spaceProblem(error) ?? .folder
    }

    var setup: VoiceCapture.Setup {
        switch self {
        case .connection, .download: .downloadFailed
        case .space: .lowDiskSpace
        case .load, .folder: .failed
        }
    }

    var message: String {
        switch self {
        case .connection:
            String(localized: "The connection dropped. The download continues by itself when you’re back online.")
        case .download:
            String(localized: "The speech model didn’t finish downloading. Try again in a moment.")
        case .space(let needed):
            String(localized: "There isn’t enough space on this Mac. Free up \(VoiceModelSize.roundedUp(needed)), then try again.")
        case .load:
            String(localized: "The speech model is on this Mac but didn’t start. Try again.")
        case .folder:
            String(localized: "That folder doesn’t have the speech model Rasc uses. Choose another folder, or download it.")
        }
    }

    private static let connectionCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
        NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
        NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive,
    ]

    /// Core ML also writes a compiled copy the first time it loads the model.
    private static let spaceToPrepare: Int64 = 1_000_000_000

    private static func spaceProblem(_ error: Error) -> Self? {
        if let space = error as? VoiceModelFile.NotEnoughSpace { return .space(needed: space.needed) }
        let failure = error as NSError
        let ranOut = (failure.domain == NSCocoaErrorDomain && failure.code == NSFileWriteOutOfSpaceError)
            || (failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOSPC))
            || (error as? VoiceModel.PreparationError) == .lowDiskSpace
        return ranOut ? .space(needed: spaceToPrepare) : nil
    }
}

enum VoiceModelSize {
    /// "652 MB".
    static func text(_ bytes: Int64) -> String {
        "\(megabytes(bytes)) MB"
    }

    /// "274 of 652 MB".
    static func progress(_ downloaded: Int64, of total: Int64) -> String {
        String(localized: "\(megabytes(min(downloaded, total))) of \(text(total))", comment: "Downloaded size of the total, like 274 of 652 MB")
    }

    /// An amount to free up, never less than what is needed: "900 MB", "1.6 GB".
    static func roundedUp(_ bytes: Int64) -> String {
        let tenths = Int((Double(bytes) / 100_000_000).rounded(.up))
        guard tenths >= 10 else { return "\(tenths * 100) MB" }
        return "\((Double(tenths) / 10).formatted(.number.precision(.fractionLength(tenths % 10 == 0 ? 0 : 1)))) GB"
    }

    private static func megabytes(_ bytes: Int64) -> Int {
        Int((Double(bytes) / 1_000_000).rounded())
    }
}

/// Time left from the last few seconds of a download. Says nothing until it has something to go on.
struct VoiceDownloadPace {
    private static let window: Duration = .seconds(15)
    private static let minimumSpan: Duration = .seconds(4)
    private static let sampleInterval: Duration = .milliseconds(500)
    /// Bytes kept from an earlier attempt arrive at once. They say nothing about the connection.
    private static let jump: Int64 = 24_000_000

    private var samples: [(at: ContinuousClock.Instant, bytes: Int64)] = []
    private var latest: Int64 = 0

    mutating func record(_ bytes: Int64, at now: ContinuousClock.Instant = .now) {
        if abs(bytes - latest) > Self.jump { samples = [] }
        latest = bytes
        guard samples.last.map({ now - $0.at >= Self.sampleInterval && bytes > $0.bytes }) ?? true else { return }
        samples.append((now, bytes))
        samples.removeAll { now - $0.at > Self.window }
    }

    func secondsLeft(of total: Int64) -> Double? {
        guard let first = samples.first, let last = samples.last,
              last.at - first.at >= Self.minimumSpan, last.bytes > first.bytes else { return nil }
        let elapsed = (last.at - first.at) / .seconds(1)
        return Double(max(0, total - last.bytes)) * elapsed / Double(last.bytes - first.bytes)
    }

    static func text(seconds: Double) -> String {
        if seconds < 60 { return String(localized: "less than a minute left") }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes <= 90 { return String(localized: "about \(minutes) min left") }
        return String(localized: "about \(Int((seconds / 3600).rounded(.up))) hours left")
    }
}

/// Waits for the network before an approved download goes on.
enum VoiceModelNetwork {
    static let maximumAttempts = 6

    /// Looks only at whether this Mac is online; nothing is sent.
    static func waitUntilOnline(attempt: Int) async {
        for await path in NWPathMonitor() where path.status == .satisfied { break }
        // Online but still failing: give the server or the router some room.
        try? await Task.sleep(for: .seconds(min(60, 5 * (1 << max(0, attempt - 1)))))
    }
}
