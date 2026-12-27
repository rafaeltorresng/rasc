import Foundation

enum ClipboardKind: String, Sendable {
    case text, link, color, file, image
}

/// One copy as read from the clipboard, before it is filtered and stored.
struct ClipboardCapture: Equatable, Sendable {
    var kind: ClipboardKind
    /// The plain text, the address, `#RRGGBB`, or file paths one per line. Empty for an image.
    var text = ""
    var rtf: Data?
    var html: Data?
    var image: Data?
    var appBundleID: String?
    var appName: String?
}

/// A row of the history, without the data only a paste or a preview needs.
struct ClipboardEntry: Identifiable, Equatable, Sendable {
    let id: Int64
    let kind: ClipboardKind
    /// The start of the text.
    let excerpt: String
    let appBundleID: String?
    let appName: String?
    let copiedAt: Date
    let isPinned: Bool
    let width: Int
    let height: Int

    var title: String {
        switch kind {
        case .image:
            String(localized: "Image \(width) × \(height)")
        case .file:
            excerpt.split(separator: "\n").map { ($0 as Substring).split(separator: "/").last.map(String.init) ?? String($0) }
                .joined(separator: ", ")
        case .text, .link, .color:
            excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isNewline).first.map(String.init) ?? String(localized: "Blank text")
        }
    }
}

/// Everything needed to put an item back on the clipboard.
struct ClipboardContent: Equatable, Sendable {
    let kind: ClipboardKind
    let text: String
    var rtf: Data?
    var html: Data?
    /// PNG.
    var image: Data?

    var fileURLs: [URL] {
        kind == .file ? text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) } : []
    }
}

/// Text that is clearly a secret is never kept. Short and precise on purpose: a false positive
/// loses something the person copied, and most secrets are already marked by their password manager.
enum ClipboardSecrets {
    private static let patterns = [
        "-----BEGIN [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----",
        "(?<![A-Za-z0-9_-])(" + [
            "sk-(ant|proj|svcacct)-[A-Za-z0-9_-]{20,}",
            "sk-[A-Za-z0-9]{40,}",
            "gh[pousr]_[A-Za-z0-9]{36,}",
            "github_pat_[A-Za-z0-9_]{40,}",
            "glpat-[A-Za-z0-9_-]{20,}",
            "xox[abprs]-[A-Za-z0-9-]{20,}",
            "AKIA[0-9A-Z]{16}",
            "AIza[A-Za-z0-9_-]{35}",
            "[sr]k_live_[A-Za-z0-9]{16,}",
            "eyJ[A-Za-z0-9_-]{8,}\\.eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}",
        ].joined(separator: "|") + ")",
    ]

    static func contains(_ text: String) -> Bool {
        isCardNumber(text) || patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// The whole text is a card number: a known issuer's prefix and length, and the Luhn check.
    static func isCardNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 23, trimmed.range(
            of: "^(\\d{13,19}|\\d{4}([ -]\\d{4,6}){2,3}([ -]\\d{1,3})?)$", options: .regularExpression
        ) != nil else { return false }
        let digits = trimmed.filter(\.isNumber)
        let issuer = "^(4(\\d{12}|\\d{15}|\\d{18})|(5[1-5]|2[2-7])\\d{14}|3[47]\\d{13}|6(011|5\\d\\d)\\d{12}|3(0[0-5]|[68]\\d)\\d{11})$"
        guard digits.range(of: issuer, options: .regularExpression) != nil else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, pair in
            let value = pair.element.wholeNumberValue ?? 0
            let doubled = pair.offset.isMultiple(of: 2) ? value : value * 2
            return total + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum.isMultiple(of: 10)
    }
}
