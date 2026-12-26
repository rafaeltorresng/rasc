import RascCore
import AppKit
import Foundation

enum BetaFeedback {
    static let recipientEmail = "rafaeltorresng@gmail.com"

    /// The subject and the version lines stay English: the maintainer reads them.
    static let subject = "Rasc Feedback"

    @MainActor
    static func open() {
        guard let url = mailtoURL() else { return }
        if !NSWorkspace.shared.open(url) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(recipientEmail, forType: .string)
            let alert = NSAlert()
            alert.messageText = String(localized: "Mail app isn't available")
            alert.informativeText = String(localized: "Feedback email copied to your clipboard: \(recipientEmail)")
            alert.alertStyle = .informational
            alert.addButton(withTitle: String(localized: "OK"))
            alert.runModal()
        }
    }

    static func mailtoURL(
        recipientEmail: String = BetaFeedback.recipientEmail,
        appVersion: String? = AppVersion.marketingVersion,
        buildNumber: String? = AppVersion.buildNumber,
        macOSVersion: String? = AppVersion.macOSVersion,
        architecture: String? = AppVersion.architecture
    ) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        if !recipientEmail.isEmpty {
            components.path = recipientEmail
        }

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "subject", value: subject),
        ]

        var bodyLines = [
            "",
            "---",
            String(localized: "Please describe what happened above this line.", comment: "Line in the feedback email the person writes"),
            "",
        ]

        if let appVersion, let buildNumber {
            bodyLines.append("Rasc version: \(appVersion) (\(buildNumber))")
        } else if let appVersion {
            bodyLines.append("Rasc version: \(appVersion)")
        }

        if let macOSVersion {
            bodyLines.append("macOS version: \(macOSVersion)")
        }

        if let architecture {
            bodyLines.append("Mac architecture: \(architecture)")
        }

        queryItems.append(URLQueryItem(name: "body", value: bodyLines.joined(separator: "\n")))
        components.queryItems = queryItems
        return components.url
    }
}

enum AppVersion {
    static var marketingVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static var buildNumber: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    static var macOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }
}
