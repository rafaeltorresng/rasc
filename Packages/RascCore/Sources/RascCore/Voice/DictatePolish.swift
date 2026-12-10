import Foundation

/// Where a finished Dictate transcript goes once Polish is on.
/// Chosen from the app that is frontmost when the transcript is ready.
public enum DictatePolishDestination: Equatable, Sendable {
    /// Terminal and code editors: the transcript after filler removal and Custom Words, with no commands and no model.
    case verbatim
    /// Mail: spoken commands, then paragraph breaks.
    case paragraphs
    /// Every other app: spoken commands, then the guarded on-device cleanup on macOS 26.
    case standard
}

public enum DictatePolishTarget {
    static public func destination(bundleIdentifier: String?, appName: String?) -> DictatePolishDestination {
        if let bundle = bundleIdentifier?.lowercased() {
            if isVerbatim(bundle: bundle) { return .verbatim }
            if isMail(bundle: bundle) { return .paragraphs }
        }
        if let appName {
            if isVerbatim(name: appName) { return .verbatim }
            if isMail(name: appName) { return .paragraphs }
        }
        return .standard
    }

    private static let verbatimBundles: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.warp",
        "dev.warp.warp-stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "io.alacritty",
        "org.alacritty",
        "co.zeit.hyper",
        "org.tabby",
        "com.apple.dt.xcode",
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.vscodium",
        "com.visualstudio.code.oss",
        "com.panic.nova",
        "dev.zed.zed",
        "com.exafunction.windsurf",
        "com.google.android.studio",
        "com.barebones.bbedit",
        "com.macromates.textmate",
        "com.coteditor.coteditor",
        "com.github.atom",
        "com.neovide.neovide",
        "com.todesktop.230313mzl4w4u92",
        "com.jetbrains.intellij",
        "com.jetbrains.intellij.ce",
        "com.jetbrains.pycharm",
        "com.jetbrains.pycharm.ce",
        "com.jetbrains.webstorm",
        "com.jetbrains.phpstorm",
        "com.jetbrains.clion",
        "com.jetbrains.goland",
        "com.jetbrains.rider",
        "com.jetbrains.rubymine",
        "com.jetbrains.datagrip",
        "com.jetbrains.appcode",
        "com.jetbrains.rustrover",
    ]

    private static let verbatimPrefixes = [
        "dev.warp.",
        "com.apple.dt.",
        "com.microsoft.vscode",
        "com.sublimetext.",
        "com.exafunction.",
        "dev.zed.",
        "com.neovide.",
        "com.panic.nova",
    ]

    private static let mailBundles: Set<String> = [
        "com.apple.mail",
        "com.microsoft.outlook",
        "org.mozilla.thunderbird",
        "com.readdle.sparkdesktop",
        "com.mimestream.mimestream",
    ]

    private static let mailPrefixes = [
        "com.apple.mail",
        "com.microsoft.outlook",
        "com.readdle.smartemail",
        "com.readdle.spark",
        "it.bloop.airmail",
        "org.mozilla.thunderbird",
        "com.mimestream.",
        "com.postbox-inc.",
        "com.superhuman.",
    ]

    private static let verbatimNames: Set<String> = [
        "terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "wezterm", "alacritty", "hyper",
        "xcode", "code", "visual studio code", "cursor", "nova", "zed", "windsurf", "sublime text",
        "android studio", "textmate", "bbedit", "coteditor", "vim", "neovim", "emacs", "intellij idea",
    ]

    private static let verbatimNameFragments = [
        "visual studio code", "android studio", "intellij", "pycharm", "webstorm", "phpstorm",
        "rubymine", "goland", "clion", "rider",
    ]

    private static let mailNames: Set<String> = [
        "mail", "outlook", "thunderbird", "airmail", "mimestream", "spark",
    ]

    private static func isVerbatim(bundle: String) -> Bool {
        verbatimBundles.contains(bundle) || verbatimPrefixes.contains { bundle.hasPrefix($0) }
    }

    private static func isMail(bundle: String) -> Bool {
        mailBundles.contains(bundle) || mailPrefixes.contains { bundle.hasPrefix($0) }
    }

    private static func isVerbatim(name: String) -> Bool {
        let folded = fold(name)
        if verbatimNames.contains(folded) { return true }
        return verbatimNameFragments.contains { folded.contains($0) }
    }

    private static func isMail(name: String) -> Bool {
        let folded = fold(name)
        if mailNames.contains(folded) { return true }
        return folded.contains("outlook") || folded.contains("thunderbird")
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

public enum DictatePolishError: Error, Equatable {
    case timedOut
    case unavailable
}

public struct DictatePolishClient: Sendable {
    public var isAvailable: @Sendable () async -> Bool
    public var cleanup: @Sendable (String) async throws -> String
}

/// Spoken-command pass plus the optional guarded cleanup. History stays on the caller's raw transcript.
public enum DictatePolish {
    static public let modelTimeout: Duration = .milliseconds(1500)

    static public func commandText(transcript: String, destination: DictatePolishDestination) -> String {
        switch destination {
        case .verbatim:
            transcript
        case .standard:
            DictateSpokenCommands.apply(transcript)
        case .paragraphs:
            DictatePolishParagraphs.format(DictateSpokenCommands.apply(transcript))
        }
    }

    /// Inserts `commandText` when the model is skipped, unavailable, failing, rejected, or slower than `timeout`.
    static public func insertionText(
        transcript: String,
        destination: DictatePolishDestination,
        client: DictatePolishClient?,
        timeout: Duration = modelTimeout
    ) async -> String {
        let commands = commandText(transcript: transcript, destination: destination)
        guard destination == .standard, let client, !Task.isCancelled else { return commands }
        guard !commands.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return commands }
        guard await client.isAvailable() else { return commands }
        let cleaned: String
        do {
            cleaned = try await DictatePolishRace.first(
                timeout: timeout,
                operation: { try await client.cleanup(commands) }
            )
        } catch {
            return commands
        }
        guard !Task.isCancelled else { return commands }
        guard let accepted = DictatePolishGuards.acceptedText(source: commands, proposal: cleaned) else {
            return commands
        }
        return accepted
    }
}

public enum DictateSpokenCommands {
    static public func apply(_ transcript: String) -> String {
        let tokens = tokenize(transcript)
        let commands = commands(in: tokens)
        guard !commands.isEmpty else { return transcript }
        return render(reduce(tokens, commands: commands))
    }

    private struct Token {
        enum Kind {
            case word(String, folded: String)
            case sentence(Character)
            case clause(Character)
            case glue(Character)
            case newline
        }

        var kind: Kind
    }

    private struct Command {
        enum Kind {
            case line
            case paragraph
            case scratch
            case list(Int)
        }

        var start: Int
        var length: Int
        var kind: Kind
    }

    private enum Atom {
        case word(String)
        case sentence(Character)
        case clause(Character)
        case glue(Character)
        case newline
        case paragraph
        case list(Int)
    }

    private static let phrases: [(words: [String], kind: Command.Kind)] = [
        (["new", "paragraph"], .paragraph),
        (["novo", "paragrafo"], .paragraph),
        (["new", "line"], .line),
        (["nova", "linha"], .line),
        (["scratch", "that"], .scratch),
        (["apaga", "isso"], .scratch),
    ]

    private static let lineContinuations: Set<String> = ["of", "de", "do", "da", "dos", "das"]

    private static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
        "um": 1, "uma": 1, "dois": 2, "duas": 2, "tres": 3, "quatro": 4, "cinco": 5,
        "seis": 6, "sete": 7, "oito": 8, "nove": 9, "dez": 10,
        "onze": 11, "doze": 12, "treze": 13, "catorze": 14, "quatorze": 14, "quinze": 15,
        "dezesseis": 16, "dezasseis": 16, "dezessete": 17, "dezassete": 17,
        "dezoito": 18, "dezenove": 19, "dezanove": 19, "vinte": 20,
    ]

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var index = text.startIndex

        func flush() {
            guard !word.isEmpty else { return }
            tokens.append(Token(kind: .word(word, folded: fold(word))))
            word = ""
        }

        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character.isLetter || character.isNumber || character == "'" || character == "’" || character == "_"
                || (character == "-" && !word.isEmpty) {
                word.append(character)
                index = next
                continue
            }
            if (character == "." || character == "/") && word.last?.isNumber == true && next < text.endIndex && text[next].isNumber {
                word.append(character)
                index = next
                continue
            }
            flush()
            if character == "\n" {
                tokens.append(Token(kind: .newline))
            } else if ".!?".contains(character) {
                tokens.append(Token(kind: .sentence(character)))
            } else if ",;:".contains(character) {
                tokens.append(Token(kind: .clause(character)))
            } else if !" \t\r".contains(character) && !character.isWhitespace {
                tokens.append(Token(kind: .glue(character)))
            }
            index = next
        }
        flush()
        return tokens
    }

    private static func commands(in tokens: [Token]) -> [Command] {
        var found: [Command] = []
        var index = 0
        while index < tokens.count {
            if let command = match(at: index, tokens: tokens) {
                found.append(command)
                index += command.length
            } else {
                index += 1
            }
        }
        return droppingLoneInteriorList(found, tokens: tokens)
    }

    private static func match(at index: Int, tokens: [Token]) -> Command? {
        for phrase in phrases {
            guard matches(phrase.words, at: index, tokens: tokens) else { continue }
            if isStructural(phrase.kind),
               let next = nextWord(after: index + phrase.words.count, tokens: tokens),
               lineContinuations.contains(next) {
                continue
            }
            return Command(
                start: index,
                length: lengthIncludingTrailingPunctuation(phrase.words.count, at: index, tokens: tokens),
                kind: phrase.kind
            )
        }
        guard let number = listNumber(at: index, tokens: tokens) else { return nil }
        return Command(
            start: index,
            length: lengthIncludingTrailingPunctuation(2, at: index, tokens: tokens),
            kind: .list(number)
        )
    }

    /// One spoken item becomes a list only when it starts the dictation. Two or more always do.
    private static func droppingLoneInteriorList(_ commands: [Command], tokens: [Token]) -> [Command] {
        let lists = commands.filter {
            if case .list = $0.kind { return true }
            return false
        }
        guard lists.count == 1, let only = lists.first, previousWord(before: only.start, tokens: tokens) != nil else {
            return commands
        }
        return commands.filter { $0.start != only.start }
    }

    private static func isStructural(_ kind: Command.Kind) -> Bool {
        switch kind {
        case .line, .paragraph: true
        case .scratch, .list: false
        }
    }

    private static func matches(_ words: [String], at index: Int, tokens: [Token]) -> Bool {
        guard index + words.count <= tokens.count else { return false }
        for (offset, word) in words.enumerated() {
            guard case .word(_, let folded) = tokens[index + offset].kind, folded == word else { return false }
        }
        return true
    }

    private static func listNumber(at index: Int, tokens: [Token]) -> Int? {
        guard index + 1 < tokens.count,
              case .word(_, let marker) = tokens[index].kind,
              marker == "number" || marker == "numero",
              case .word(_, let value) = tokens[index + 1].kind
        else { return nil }
        if let word = numberWords[value] { return word }
        guard value.count <= 2, value.allSatisfy(\.isNumber), let number = Int(value), (1...99).contains(number) else {
            return nil
        }
        return number
    }

    private static func lengthIncludingTrailingPunctuation(_ words: Int, at index: Int, tokens: [Token]) -> Int {
        let punctuation = index + words
        guard punctuation < tokens.count else { return words }
        switch tokens[punctuation].kind {
        case .sentence, .clause:
            return words + 1
        default:
            return words
        }
    }

    private static func nextWord(after index: Int, tokens: [Token]) -> String? {
        var cursor = index
        while cursor < tokens.count {
            if case .word(_, let folded) = tokens[cursor].kind { return folded }
            cursor += 1
        }
        return nil
    }

    private static func previousWord(before index: Int, tokens: [Token]) -> String? {
        var cursor = index - 1
        while cursor >= 0 {
            if case .word(_, let folded) = tokens[cursor].kind { return folded }
            cursor -= 1
        }
        return nil
    }

    private static func reduce(_ tokens: [Token], commands: [Command]) -> [Atom] {
        let byStart = Dictionary(uniqueKeysWithValues: commands.map { ($0.start, $0) })
        var atoms: [Atom] = []
        var index = 0
        while index < tokens.count {
            if let command = byStart[index] {
                apply(command, to: &atoms)
                index += command.length
                continue
            }
            switch tokens[index].kind {
            case .word(let original, _):
                atoms.append(.word(original))
            case .sentence(let mark):
                atoms.append(.sentence(mark))
            case .clause(let mark):
                atoms.append(.clause(mark))
            case .glue(let mark):
                atoms.append(.glue(mark))
            case .newline:
                atoms.append(.newline)
            }
            index += 1
        }
        return atoms
    }

    private static func apply(_ command: Command, to atoms: inout [Atom]) {
        switch command.kind {
        case .line:
            dropTrailingClause(&atoms)
            atoms.append(.newline)
        case .paragraph:
            dropTrailingClause(&atoms)
            atoms.append(.paragraph)
        case .list(let number):
            dropTrailingClause(&atoms)
            atoms.append(.list(number))
        case .scratch:
            scratch(&atoms)
        }
    }

    private static func dropTrailingClause(_ atoms: inout [Atom]) {
        if case .clause = atoms.last { atoms.removeLast() }
    }

    /// Deletes the previous phrase in this transcript: words since the last sentence, line, or list.
    private static func scratch(_ atoms: inout [Atom]) {
        var removedWord = false
        while let last = atoms.popLast() {
            switch last {
            case .word:
                removedWord = true
            case .clause, .glue:
                if removedWord { return }
            case .sentence, .newline, .paragraph:
                if removedWord {
                    atoms.append(last)
                    return
                }
            case .list:
                return
            }
        }
    }

    private static func render(_ atoms: [Atom]) -> String {
        var output = ""
        var pending: Break?
        enum Break { case line, paragraph }

        func writeBreak() {
            let breakKind = pending
            pending = nil
            guard let breakKind, !output.isEmpty else { return }
            while output.hasSuffix(" ") { output.removeLast() }
            switch breakKind {
            case .line:
                if !output.hasSuffix("\n") { output += "\n" }
            case .paragraph:
                while output.hasSuffix("\n") { output.removeLast() }
                output += "\n\n"
            }
        }

        for atom in atoms {
            switch atom {
            case .word(let word):
                writeBreak()
                appendWord(word, to: &output)
            case .sentence(let mark), .clause(let mark), .glue(let mark):
                writeBreak()
                output += String(mark)
            case .newline:
                pending = .line
            case .paragraph:
                pending = .paragraph
            case .list(let number):
                pending = output.isEmpty ? nil : .line
                writeBreak()
                if !output.isEmpty, !output.hasSuffix("\n") { output += "\n" }
                output += "\(number). "
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func appendWord(_ word: String, to output: inout String) {
        if let last = output.last,
           last.isLetter || last.isNumber || ".!?,;:)".contains(last) {
            output += " "
        }
        output += word
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

public enum DictatePolishParagraphs {
    static public func format(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }

        var chunks: [String] = []
        var listLines: [String] = []

        func flushList() {
            guard !listLines.isEmpty else { return }
            chunks.append(listLines.joined(separator: "\n"))
            listLines = []
        }

        for paragraph in trimmed.components(separatedBy: "\n") {
            let line = paragraph.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushList()
                continue
            }
            if isListLine(line) {
                listLines.append(line)
                continue
            }
            flushList()
            chunks.append(contentsOf: splitSentences(line))
        }
        flushList()
        guard !chunks.isEmpty else { return text }
        let formatted = chunks.joined(separator: "\n\n")
        if formatted == trimmed { return text }
        return formatted
    }

    private static let abbreviations: Set<String> = [
        "dr", "mr", "mrs", "ms", "sr", "sra", "srta", "dra", "prof", "st", "jr", "eng", "etc", "vs",
    ]

    private static func isListLine(_ line: String) -> Bool {
        guard let dot = line.firstIndex(of: ".") else { return false }
        let number = line[..<dot]
        guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return false }
        let after = line.index(after: dot)
        return after == line.endIndex || line[after] == " "
    }

    private static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            current.append(character)
            let next = text.index(after: index)
            if ".!?".contains(character), next < text.endIndex, text[next].isWhitespace {
                let word = wordBeforePunctuation(current)
                if !isAbbreviation(word) {
                    let sentence = current.trimmingCharacters(in: .whitespaces)
                    if !sentence.isEmpty { sentences.append(sentence) }
                    current = ""
                    index = next
                    while index < text.endIndex, text[index].isWhitespace {
                        index = text.index(after: index)
                    }
                    continue
                }
            }
            index = next
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { sentences.append(tail) }
        return sentences
    }

    private static func wordBeforePunctuation(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let previous = text.index(before: end)
            if text[previous].isLetter || text[previous].isNumber { break }
            end = previous
        }
        var start = end
        while start > text.startIndex {
            let previous = text.index(before: start)
            let character = text[previous]
            if character.isLetter || character.isNumber {
                start = previous
            } else {
                break
            }
        }
        return String(text[start..<end])
    }

    private static func isAbbreviation(_ word: String) -> Bool {
        if word.isEmpty || word.allSatisfy(\.isNumber) { return false }
        if word.count <= 1, word.allSatisfy(\.isLetter) { return true }
        let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return abbreviations.contains(folded)
    }
}

private enum DictatePolishRace {
    static func first(
        timeout: Duration,
        operation: @escaping @Sendable () async throws -> String
    ) async throws -> String {
        let race = Race()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                race.start(continuation: continuation, timeout: timeout, operation: operation)
            }
        } onCancel: {
            race.cancel()
        }
    }

    private final class Race: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String, Error>?
        private var resumed = false
        private var work: Task<Void, Never>?
        private var timeoutTask: Task<Void, Never>?

        func start(
            continuation: CheckedContinuation<String, Error>,
            timeout: Duration,
            operation: @escaping @Sendable () async throws -> String
        ) {
            lock.lock()
            self.continuation = continuation
            let alreadyResumed = resumed
            lock.unlock()
            if alreadyResumed {
                continuation.resume(throwing: CancellationError())
                return
            }
            work = Task {
                do {
                    let value = try await operation()
                    resume(.success(value))
                } catch {
                    resume(.failure(error))
                }
            }
            timeoutTask = Task {
                do {
                    try await Task.sleep(for: timeout)
                    resume(.failure(DictatePolishError.timedOut))
                } catch {
                    resume(.failure(CancellationError()))
                }
            }
        }

        func cancel() {
            resume(.failure(CancellationError()))
        }

        private func resume(_ result: Result<String, Error>) {
            lock.lock()
            let continuation = self.continuation
            let already = resumed
            if !already { resumed = true }
            lock.unlock()
            work?.cancel()
            timeoutTask?.cancel()
            guard !already, let continuation else { return }
            continuation.resume(with: result)
        }
    }
}
