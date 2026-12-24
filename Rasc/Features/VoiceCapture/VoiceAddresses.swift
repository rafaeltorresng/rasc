import Foundation

/// Writes a dictated email or web address the way it is typed: "ana.silva arroba empresa.com" becomes
/// "ana.silva@empresa.com", and "fieldbook.app slash new" becomes "fieldbook.app/new".
///
/// The model already writes the dots of an address, so nothing starts without a complete domain.
/// "at" is an ordinary word, so it joins only when what comes before it can be nothing but a mailbox:
/// "look at github.com" and "Maria at booking.com" stay. Times, prices and phone numbers are never touched.
enum VoiceAddresses {
    private static let endings = "com|org|net|edu|gov|io|dev|app|co|ai|me|info|tech|online|store|site|shop|xyz|cloud|tv|cc|us|uk|br|pt|es|mx|ar|cl|pe|eu|de|fr|it|nl|ca|au"
    /// A complete domain as the model writes it.
    static let domain = #"(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]*[\p{L}\p{N}])?\.)+(?:"# + endings + #")(?![\p{L}\p{N}_-]|\.[\p{L}\p{N}])"#

    private static let mail = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}@/._-])([\p{L}\p{N}][\p{L}\p{N}._+-]*(?: (?:underscore|underline|dot|ponto|punto|dash|hyphen|hífen) [\p{L}\p{N}][\p{L}\p{N}._+-]*)*)(?: (at) | (arroba) ?| ?(@) )((?:[\p{L}\p{N}-]+ (?:dot|ponto|punto) (?:com|org|net|io|dev|app)(?![\p{L}\p{N}-]))|"# + domain + ")",
        options: .caseInsensitive
    )
    private static let path = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}@._-])(\(domain)(?:/[\\p{L}\\p{N}._-]*[\\p{L}\\p{N}])*) (?:slash|barra) ([\\p{L}\\p{N}](?:[\\p{L}\\p{N}._-]*[\\p{L}\\p{N}])?)(?![\\p{L}\\p{N}'’])",
        options: .caseInsensitive
    )
    private static let written = try! NSRegularExpression(
        pattern: "[\\p{L}\\p{N}._+-]+@[\\p{L}\\p{N}.-]+|(?<![\\p{L}\\p{N}._-])\(domain)(?:/[^\\s,;]*)?", options: .caseInsensitive
    )

    static func format(_ text: String) -> String {
        guard text.contains(".") || text.contains("@") || text.range(of: "arroba", options: .caseInsensitive) != nil else { return text }
        return joiningPaths(in: joiningMailboxes(in: text))
    }

    /// Addresses already written in `text`: nothing inside one is a word to correct.
    static func ranges(in text: String) -> [Range<String.Index>] {
        guard text.contains(".") else { return [] }
        return written.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    // MARK: - Email

    private static func joiningMailboxes(in text: String) -> String {
        var result = text
        for match in mail.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: text), let spoken = Range(match.range(at: 1), in: text),
                  let host = Range(match.range(at: 5), in: text)
            else { continue }
            // Already written as an address.
            guard text[whole].contains(" ") else { continue }
            let mailbox = joiningSeparators(in: String(text[spoken]))
            let hostname = joiningSeparators(in: String(text[host]))
            let saidAt = match.range(at: 2).location != NSNotFound
            guard isMailbox(mailbox, spelledOut: text[spoken].contains(" "), saidAt: saidAt, host: hostname, before: text[..<spoken.lowerBound])
            else { continue }
            // Mailboxes have no accents or capitals: "João.costa" is joao.costa.
            result.replaceSubrange(whole, with: (mailbox + "@" + hostname).folding(options: .diacriticInsensitive, locale: nil).lowercased())
        }
        return result
    }

    private static func joiningSeparators(in text: String) -> String {
        var result = text
        for (pattern, mark) in [(" (?:underscore|underline) ", "_"), (" (?:dot|ponto|punto) ", "."), (" (?:dash|hyphen|hífen) ", "-")] {
            result = result.replacingOccurrences(of: pattern, with: mark, options: [.regularExpression, .caseInsensitive])
        }
        return result
    }

    private static func isMailbox(_ mailbox: String, spelledOut: Bool, saidAt: Bool, host: String, before: Substring) -> Bool {
        let name = mailbox.lowercased()
        let parts = name.split(whereSeparator: { "._".contains($0) }).map(String.init)
        guard name.contains(where: \.isLetter), !name.contains(".."), let first = parts.first, let last = parts.last,
              !notMailboxes.contains(name), !notMailboxes.contains(first) || !spelledOut
        else { return false }
        // "arroba" and a written @ mean nothing else in front of a complete domain.
        guard saidAt else { return true }

        // The same sentence only.
        let sentence = [". ", "? ", "! ", "\n"].reduce(String(before)) { $0.components(separatedBy: $1).last ?? $0 }
        let words = sentence.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init)
        let isAboutMail = words.contains(where: cues.contains)
        if parts.count > 1 {
            // "ana.silva at", not "next.js at", "2.5 at" or "fieldbook.app at".
            return parts.allSatisfy { $0.contains(where: \.isLetter) } && !notNames.contains(last)
                && (isAboutMail || (!spelledOut && parts.contains { $0.count > 2 }))
        }
        guard let previous = words.last, before.last == " " else { return false }
        if name.contains(where: \.isNumber), name.count > 3, freeMail.contains(host.lowercased()) { return true }
        guard isAboutMail else { return false }
        let isKnown = roles.contains(name) || greetings.contains(name) || freeMail.contains(host.lowercased())
        switch previous {
        // "Email me at ops at northwind.io".
        case "at": return true
        // "My email is rafael at northwind.io" and "the username should be ops at northwind.io", not "the login
        // page is down at northwind.io" or "the login is slow at github.com".
        case "is", "be":
            guard words.suffix(4).contains(where: addressNouns.contains), !name.hasSuffix("ing"), !name.hasSuffix("ed") else { return false }
            let isSomeones = words.suffix(4).contains(where: owners.contains) && words.suffix(3).contains(where: mailNouns.contains)
            return isSomeones || isKnown
        case "address", "username": return isKnown
        // "Write to billing at northwind.io", not "to Maria at booking.com" or "to confirm at booking.com".
        case "to": return roles.contains(name)
        default: return false
        }
    }

    // MARK: - Web

    private static func joiningPaths(in text: String) -> String {
        var result = text
        // One step at a time: "github.com slash rasc slash app".
        while let match = path.matches(in: result, range: NSRange(result.startIndex..., in: result)).first(where: {
            Range($0.range(at: 2), in: result).map { !notPaths.contains(result[$0].lowercased()) } == true
        }), let whole = Range(match.range, in: result), let site = Range(match.range(at: 1), in: result),
              let step = Range(match.range(at: 2), in: result) {
            result.replaceSubrange(whole, with: result[site] + "/" + result[step])
        }
        return result
    }

    // MARK: - Words

    private static let addressNouns: Set<String> = ["email", "e-mail", "mail", "username", "login", "address"]
    private static let cues = addressNouns.union(["emails", "e-mails", "reach", "contact", "write", "cc"])
    private static let roles: Set<String> = [
        "ops", "support", "sales", "info", "billing", "admin", "careers", "jobs", "legal", "finance", "accounts", "office", "security", "privacy",
        "feedback", "orders", "newsletter",
    ]
    /// Mailboxes too, but "I wrote to help at the event" is a sentence.
    private static let greetings: Set<String> = ["hello", "hi", "hey", "contact", "help", "team", "press", "marketing"]
    private static let owners: Set<String> = ["my", "your", "his", "her", "our", "their"]
    private static let mailNouns: Set<String> = ["email", "e-mail", "mail", "address"]
    private static let freeMail: Set<String> = [
        "gmail.com", "hotmail.com", "outlook.com", "yahoo.com", "yahoo.com.br", "icloud.com", "live.com", "proton.me", "uol.com.br", "bol.com.br",
    ]
    /// Words that come before "at" or "arroba" without being a mailbox.
    private static let notMailboxes: Set<String> = [
        "me", "us", "you", "him", "her", "them", "it", "this", "that", "here", "there", "out", "in", "up", "down", "back", "everyone", "someone",
        "a", "an", "the", "one", "all", "not", "now", "today", "tomorrow", "available", "live", "hosted", "based", "found", "shown", "hidden",
        "work", "home", "noon", "midnight", "night", "lunch", "school", "once", "least", "first", "last", "a.m", "p.m",
        "broken", "wrong", "free", "valid", "invalid", "open", "public", "private", "right", "correct", "different", "new", "unique", "optional", "safe",
        "full", "empty", "late", "slow", "taken", "active", "inactive", "visible", "missing", "fine", "good", "bad", "ready", "gone", "stuck", "dead",
        "old", "same", "unavailable", "secure", "offline", "online", "still", "already", "always", "only", "also", "never", "probably", "currently",
        "o", "os", "as", "um", "uma", "el", "la", "los", "las", "uno", "una", "no", "na", "nos", "nas", "e", "y", "de", "do", "da", "que", "com", "con", "em", "en",
        "e-mail", "email", "e-mails", "emails", "address", "addresses", "endereço", "endereços", "domínio", "correo", "dirección", "direcciones",
        // A handle, not a mailbox: "segue arroba rasc.app", "no Instagram é arroba rasc.app".
        "é", "es", "segue", "siga", "sigam", "seguir", "marca", "marque", "marcar", "sigue", "sigan", "instagram", "insta", "twitter", "perfil", "conta", "cuenta", "follow",
    ]
    /// Endings that make "name.ending" a file, a product or a site.
    private static let notNames: Set<String> = Set(endings.split(separator: "|").map(String.init)).union([
        "js", "ts", "jsx", "tsx", "py", "rb", "go", "rs", "swift", "md", "txt", "html", "css", "json", "yaml", "yml", "xml", "csv", "sql", "sh",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "png", "jpg", "gif", "svg", "mp3", "mp4", "zip", "exe", "dmg", "m",
    ])
    /// "On example.com slash the budget", "no site.com barra de busca".
    private static let notPaths: Set<String> = [
        "the", "a", "an", "our", "your", "their", "my", "its", "this", "that", "these", "those", "all", "and", "or", "of", "in", "on", "by", "to",
        "de", "do", "da", "dos", "das", "del", "o", "os", "as", "um", "uma", "e", "ou", "el", "la", "los", "las", "lateral", "superior", "inferior", "slash", "barra",
    ]
}
