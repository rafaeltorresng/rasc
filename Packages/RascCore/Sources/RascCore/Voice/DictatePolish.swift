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

/// Spoken-command pass plus the optional guarded cleanup.
/// `spoken` is the transcript before pause marks are removed. History stays on the caller's cleaned transcript.
public enum DictatePolish {
    static public let modelTimeout: Duration = .milliseconds(1500)

    static public func commandText(
        transcript: String,
        destination: DictatePolishDestination,
        spoken: String? = nil
    ) -> String {
        switch destination {
        case .verbatim:
            transcript
        case .standard:
            DictateSpokenCommands.apply(transcript, spoken: spoken)
        case .paragraphs:
            DictatePolishParagraphs.format(DictateSpokenCommands.apply(transcript, spoken: spoken))
        }
    }

    /// Inserts `commandText` when the model is skipped, unavailable, failing, rejected, or slower than `timeout`.
    static public func insertionText(
        transcript: String,
        destination: DictatePolishDestination,
        client: DictatePolishClient?,
        timeout: Duration = modelTimeout,
        spoken: String? = nil
    ) async -> String {
        let commands = commandText(transcript: transcript, destination: destination, spoken: spoken)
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
    /// `spoken` is the transcript before cleanup removes "..." and "…".
    /// A line, paragraph, or scratch command counts only when those words are the whole phrase.
    static public func apply(_ transcript: String, spoken: String? = nil) -> String {
        let tokens = tokens(for: transcript, spoken: spoken)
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
            case pause
            case newline
        }

        var kind: Kind
        /// Whitespace preceded this token in the source text.
        var space = false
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
        case pause
        case newline
        case paragraph
        case list(Int)
        /// A separator between two kept neighbours, from source whitespace or a removed command.
        case space
    }

    private static let phrases: [(words: [String], kind: Command.Kind)] = [
        (["new", "paragraph"], .paragraph),
        (["novo", "paragrafo"], .paragraph),
        (["new", "line"], .line),
        (["nova", "linha"], .line),
        (["scratch", "that"], .scratch),
        (["apaga", "isso"], .scratch),
    ]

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

    private static func tokens(for transcript: String, spoken: String?) -> [Token] {
        let cleaned = tokenize(transcript)
        guard let spoken, spoken != transcript else { return cleaned }
        // Same removals as VoiceTranscriptSanitizer, in the same order, so a tag that
        // only matches after "<unk>" is gone is gone here too. Pauses outside the match stay.
        return mergingPauses(from: tokenize(removingRecognizedArtifacts(spoken)), into: cleaned)
    }

    /// Same sounds `VoiceTranscriptSanitizer` drops outright. Compared on the original
    /// spelling, so "há" and "oh" stay words and only "hã" / "öh" are fillers.
    private static let hesitationPattern =
        #"^(?:u+h+m*|u+m{2,}|e+r+m+|h+m{2,}|e+h+m+|ä+h+m*|ö+h+m+|e+u+h+|é{2,}|e{2,}h+|e+h{2,})$"#
    /// Removed only when set off: after a start or punctuation, and before a comma or a pause.
    private static let interjections: Set<String> = ["um", "hm", "eh", "hã", "ahn", "hum"]
    private static let artifactWords: Set<String> = ["unk", "silence", "blank_audio"]
    /// `<|` and `|>` with nothing between them. A space, as in `< |` or `<| a >`, is not a tag.
    private static let adjacentTagOpen: Character = "\u{E000}"
    private static let adjacentTagClose: Character = "\u{E001}"

    /// Matching a removed filler to a kept word is worse than deleting it.
    private static let matchDroppedCost = 8
    private static let substituteCost = 3
    private static let deleteLooseCost = 1
    private static let deleteContentCost = 3
    /// Deleting a real word that carries a pause throws that boundary away, so prefer a substitution.
    private static let deleteContentPauseCost = 5
    private static let insertCost = 3

    private enum SpokenKind {
        case content
        case filler
        case artifact
    }

    private struct SpokenCue {
        var folded: String
        var pauseBefore: Bool
        /// The pause sat before a mark that stays in the text ("/nova", "(note"), so it is not a command boundary.
        var glueBlocked: Bool
        var kind: SpokenKind
    }

    private struct CueDraft {
        var folded: String
        var pauseBefore: Bool
        var key: String
        var quoted: Bool
        var boundaryBefore: Bool
        var followedBySeparator: Bool
        var glueBlocked: Bool
        var kind: SpokenKind
    }

    private enum PauseEdit {
        case match(Int, Int)
        case substitute(Int, Int)
        case delete(Int)
        case insert(Int)
    }

    /// Pause marks in `spoken` become boundaries beside the same words in the cleaned transcript.
    /// Alignment is global: a joined word ("new relic" → "NewRelic", "data dog" → "Datadog")
    /// cannot claim the later copy of its first word, and a pause stays on a word the
    /// sanitizer kept ("um", "há", "oh").
    private static func mergingPauses(from spoken: [Token], into cleaned: [Token]) -> [Token] {
        let spokenWords = spokenCues(from: spoken)
        var cleanedFolds: [String] = []
        cleanedFolds.reserveCapacity(cleaned.count)
        for token in cleaned {
            if case .word(_, let folded) = token.kind {
                cleanedFolds.append(folded)
            }
        }
        let pauses = pauseBeforeEachWord(cleaned: cleanedFolds, spoken: spokenWords)

        var result: [Token] = []
        var wordIndex = 0
        for token in cleaned {
            guard case .word = token.kind else {
                result.append(token)
                continue
            }
            // "hello (test) ... nova linha" keeps the pause after the ")".
            // "open ... /nova" does not: that pause is before the slash, so the flag stays false.
            if pauses[wordIndex], !isPause(result.last) {
                result.append(Token(kind: .pause))
            }
            result.append(token)
            wordIndex += 1
        }
        return result
    }

    private static func spokenCues(from tokens: [Token]) -> [SpokenCue] {
        var drafts: [CueDraft] = []
        var pauseBefore = false
        var glueAfterPause = false
        var boundaryBefore = true
        var quoteStack: [Character] = []
        // A pause before "(note)" stops at the parenthesis. A pause before "(silence)" does not:
        // the sanitizer removes the artifact and the pause still bounds the next word.
        struct PauseFrame {
            var mark: Character
            var pauseAtOpen: Bool
            var sawRealWord: Bool
            var pauseInside: Bool
            var words: [Int]
            /// True only for a source-adjacent `<|`, which can become a removed tag.
            var tagOpen: Bool
            var tagBroken: Bool
            /// A comma, slash, quote, or nested wrapper the sanitizer does not remove first.
            var junk: Bool
            var nests: Int
        }
        var pauseFrames: [PauseFrame] = []

        for token in tokens {
            switch token.kind {
            case .word(let original, let folded):
                let key = original.lowercased().precomposedStringWithCanonicalMapping
                let quoted = !quoteStack.isEmpty
                var kind: SpokenKind = .content
                if !quoted, key.range(of: hesitationPattern, options: .regularExpression) != nil {
                    kind = .filler
                }
                // `<unk>`, `[silence]`, and `(silence)` are removed. `(unk)` and a bare `<|` are not.
                // A `<|tag|>` is marked only when its `>` arrives.
                if let opener = pauseFrames.last?.mark, !pauseFrames[pauseFrames.count - 1].tagOpen,
                   Self.removedWrapperWord(key, opener: opener) {
                    kind = .artifact
                }
                if kind == .content, let index = pauseFrames.indices.last, pauseFrames[index].pauseAtOpen {
                    pauseFrames[index].sawRealWord = true
                }
                let blocked = glueAfterPause || (kind == .content && pauseFrames.contains { $0.pauseAtOpen && $0.sawRealWord })
                drafts.append(CueDraft(
                    folded: folded,
                    pauseBefore: pauseBefore && !blocked,
                    key: key,
                    quoted: quoted,
                    boundaryBefore: boundaryBefore,
                    followedBySeparator: false,
                    glueBlocked: blocked,
                    kind: kind
                ))
                glueAfterPause = false
                if kind == .filler || kind == .artifact {
                    if blocked { pauseBefore = false }
                } else {
                    pauseBefore = false
                }
                if kind == .content { boundaryBefore = false }
                if let index = pauseFrames.indices.last {
                    pauseFrames[index].words.append(drafts.count - 1)
                }
            case .pause:
                pauseBefore = true
                glueAfterPause = false
                boundaryBefore = true
                // A new pause is not blocked by an earlier unclosed "<" or "(".
                for index in pauseFrames.indices {
                    pauseFrames[index].pauseAtOpen = false
                    pauseFrames[index].pauseInside = true
                    if !pauseFrames[index].tagOpen { pauseFrames[index].junk = true }
                }
                if let last = drafts.indices.last { drafts[last].followedBySeparator = true }
            case .newline:
                boundaryBefore = true
                quoteStack.removeAll()
            case .clause(let mark):
                boundaryBefore = true
                if mark == ",", let last = drafts.indices.last { drafts[last].followedBySeparator = true }
                if let index = pauseFrames.indices.last, !pauseFrames[index].tagOpen {
                    pauseFrames[index].junk = true
                }
            case .sentence:
                boundaryBefore = true
                if let index = pauseFrames.indices.last, !pauseFrames[index].tagOpen {
                    pauseFrames[index].junk = true
                }
            case .glue(let mark):
                let opensBracket = "([<".contains(mark)
                let closesBracket = ")]>".contains(mark)
                let tagOpen = mark == Self.adjacentTagOpen
                let tagClose = mark == Self.adjacentTagClose
                // "/" "(" and "%" stay in the text. A pause before them is not a command boundary.
                // "<unk>" and "(silence)" are removed, so a pause before them still bounds the next word.
                if let index = pauseFrames.indices.last, !pauseFrames[index].tagOpen,
                   !opensBracket, !closesBracket, !tagOpen, !tagClose {
                    pauseFrames[index].junk = true
                }
                if pauseBefore, !opensBracket, !closesBracket, !tagOpen, !tagClose {
                    glueAfterPause = true
                    pauseBefore = false
                }
                _ = noteQuote(mark, stack: &quoteStack)
                if tagOpen {
                    if let index = pauseFrames.indices.last { pauseFrames[index].nests += 1 }
                    pauseFrames.append(PauseFrame(
                        mark: "<",
                        pauseAtOpen: pauseBefore,
                        sawRealWord: false,
                        pauseInside: false,
                        words: [],
                        tagOpen: true,
                        tagBroken: false,
                        junk: false,
                        nests: 0
                    ))
                } else if tagClose {
                    // A tag still present survived the one regex pass, so the sanitizer kept it.
                    let frame = pauseFrames.last
                    if frame?.tagOpen == true {
                        pauseFrames.removeLast()
                        if let outer = pauseFrames.indices.last {
                            pauseFrames[outer].junk = true
                            pauseFrames[outer].nests = max(0, pauseFrames[outer].nests - 1)
                        }
                    }
                    if pauseBefore || frame?.pauseAtOpen == true {
                        pauseBefore = false
                        glueAfterPause = true
                    }
                } else if let top = pauseFrames.last, top.tagOpen, mark == "|" || mark == ">" {
                    pauseFrames[pauseFrames.count - 1].tagBroken = true
                    if pauseBefore {
                        glueAfterPause = true
                        pauseBefore = false
                    }
                } else if opensBracket {
                    if let index = pauseFrames.indices.last { pauseFrames[index].nests += 1 }
                    pauseFrames.append(PauseFrame(
                        mark: mark,
                        pauseAtOpen: pauseBefore,
                        sawRealWord: false,
                        pauseInside: false,
                        words: [],
                        tagOpen: false,
                        tagBroken: false,
                        junk: false,
                        nests: 0
                    ))
                } else if closesBracket {
                    let matches = pauseFrames.last.map { frame in
                        (frame.mark == "(" && mark == ")") || (frame.mark == "[" && mark == "]")
                            || (frame.mark == "<" && mark == ">" && !frame.tagOpen)
                    } ?? false
                    guard matches else {
                        if let index = pauseFrames.indices.last {
                            pauseFrames[index].junk = true
                        }
                        if pauseBefore {
                            glueAfterPause = true
                            pauseBefore = false
                        }
                        continue
                    }
                    let frame = pauseFrames.removeLast()
                    for index in frame.words where Self.removedWrapperWord(drafts[index].key, opener: frame.mark) {
                        drafts[index].kind = .artifact
                    }
                    if frame.sawRealWord, let outer = pauseFrames.indices.last {
                        pauseFrames[outer].sawRealWord = true
                    }
                    // Exact wrappers are removed before this walk. Anything still here was kept.
                    let transparent = false
                    let cleanWrapper = transparent && !frame.pauseInside
                    if let outer = pauseFrames.indices.last {
                        let earlier = cleanWrapper && Self.removalRank(
                            tag: false, mark: frame.mark, words: frame.words, drafts: drafts
                        ) < Self.removalCeiling(tagOpen: pauseFrames[outer].tagOpen, mark: pauseFrames[outer].mark)
                        if earlier {
                            pauseFrames[outer].nests -= 1
                        } else {
                            pauseFrames[outer].junk = true
                            pauseFrames[outer].nests = max(0, pauseFrames[outer].nests - 1)
                        }
                    }
                    if cleanWrapper, pauseBefore || frame.pauseAtOpen {
                        pauseBefore = true
                        glueAfterPause = false
                    } else if pauseBefore || frame.pauseAtOpen || frame.pauseInside {
                        pauseBefore = false
                        glueAfterPause = true
                    }
                }
            }
        }

        return drafts.map { draft in
            var kind = draft.kind
            if kind == .content, !draft.quoted,
               interjections.contains(draft.key), draft.boundaryBefore, draft.followedBySeparator {
                kind = .filler
            }
            // A pause before "/nova" or "(nova" belongs to the mark, not to the command.
            // A pause before `<unk>` still rides on the artifact so the next word can use it.
            let pause = switch kind {
            case .filler, .artifact:
                draft.pauseBefore
            case .content:
                draft.pauseBefore && !draft.glueBlocked
            }
            return SpokenCue(folded: draft.folded, pauseBefore: pause, glueBlocked: draft.glueBlocked, kind: kind)
        }
    }

    /// Minimum-cost alignment of spoken words onto the cleaned words.
    /// A removed filler's pause moves to the next word that remains. A pause inside a
    /// joined custom word stays inside that word. A pause on a kept word stays there.
    private static func pauseBeforeEachWord(cleaned: [String], spoken: [SpokenCue]) -> [Bool] {
        let edits = pauseAlignment(cleaned: cleaned, spoken: spoken)
        var flags = Array(repeating: false, count: cleaned.count)
        var carry = false
        for edit in edits {
            switch edit {
            case .match(let spokenIndex, let cleanedIndex), .substitute(let spokenIndex, let cleanedIndex):
                if spoken[spokenIndex].glueBlocked {
                    carry = false
                } else {
                    flags[cleanedIndex] = spoken[spokenIndex].pauseBefore || carry
                    carry = false
                }
            case .delete(let spokenIndex):
                if spoken[spokenIndex].glueBlocked {
                    carry = false
                } else {
                    switch spoken[spokenIndex].kind {
                    case .content:
                        carry = false
                    case .filler, .artifact:
                        if spoken[spokenIndex].pauseBefore || carry { carry = true }
                    }
                }
            case .insert:
                break
            }
        }
        return flags
    }

    private static func pauseAlignment(cleaned: [String], spoken: [SpokenCue]) -> [PauseEdit] {
        let spokenCount = spoken.count
        let cleanedCount = cleaned.count
        if spokenCount == 0 && cleanedCount == 0 { return [] }
        let columns = cleanedCount + 1
        let huge = Int.max / 4
        var cost = Array(repeating: huge, count: (spokenCount + 1) * columns)
        var parent = Array(repeating: UInt8(0), count: cost.count)
        func at(_ spokenIndex: Int, _ cleanedIndex: Int) -> Int { spokenIndex * columns + cleanedIndex }

        cost[0] = 0
        if spokenCount > 0 {
            for spokenIndex in 1...spokenCount {
                cost[at(spokenIndex, 0)] = cost[at(spokenIndex - 1, 0)] + deleteCost(spoken[spokenIndex - 1])
                parent[at(spokenIndex, 0)] = 3
            }
        }
        if cleanedCount > 0 {
            for cleanedIndex in 1...cleanedCount {
                cost[at(0, cleanedIndex)] = cost[at(0, cleanedIndex - 1)] + insertCost
                parent[at(0, cleanedIndex)] = 4
            }
        }

        if spokenCount > 0 && cleanedCount > 0 {
            for spokenIndex in 1...spokenCount {
                for cleanedIndex in 1...cleanedCount {
                    let cell = at(spokenIndex, cleanedIndex)
                    let cue = spoken[spokenIndex - 1]
                    let diagonal = cost[at(spokenIndex - 1, cleanedIndex - 1)]
                    if cue.folded == cleaned[cleanedIndex - 1] {
                        let match = diagonal + (cue.kind == .content ? 0 : matchDroppedCost)
                        if match < cost[cell] {
                            cost[cell] = match
                            parent[cell] = 1
                        }
                    } else if cue.kind == .content {
                        // A filler or a recognizer artifact is deleted, not rewritten into the next word.
                        let substitute = diagonal + substituteCost
                        if substitute < cost[cell] {
                            cost[cell] = substitute
                            parent[cell] = 2
                        }
                    }
                    let deleted = cost[at(spokenIndex - 1, cleanedIndex)] + deleteCost(cue)
                    if deleted < cost[cell] {
                        cost[cell] = deleted
                        parent[cell] = 3
                    }
                    let inserted = cost[at(spokenIndex, cleanedIndex - 1)] + insertCost
                    if inserted < cost[cell] {
                        cost[cell] = inserted
                        parent[cell] = 4
                    }
                }
            }
        }

        var reversed: [PauseEdit] = []
        var spokenIndex = spokenCount
        var cleanedIndex = cleanedCount
        while spokenIndex > 0 || cleanedIndex > 0 {
            switch parent[at(spokenIndex, cleanedIndex)] {
            case 1:
                spokenIndex -= 1
                cleanedIndex -= 1
                reversed.append(.match(spokenIndex, cleanedIndex))
            case 2:
                spokenIndex -= 1
                cleanedIndex -= 1
                reversed.append(.substitute(spokenIndex, cleanedIndex))
            case 3:
                spokenIndex -= 1
                reversed.append(.delete(spokenIndex))
            case 4:
                cleanedIndex -= 1
                reversed.append(.insert(cleanedIndex))
            default:
                return []
            }
        }
        return reversed.reversed()
    }

    private static func deleteCost(_ cue: SpokenCue) -> Int {
        switch cue.kind {
        case .filler, .artifact:
            deleteLooseCost
        case .content:
            cue.pauseBefore ? deleteContentPauseCost : deleteContentCost
        }
    }

    /// Earlier patterns are removed before later ones. A nested `(silence)` does not
    /// make the outer `(silence ...)` match on the same pass.
    private static func removalRank(tag: Bool, mark: Character, words: [Int], drafts: [CueDraft]) -> Int {
        if tag { return 3 }
        let folded = words.count == 1 ? drafts[words[0]].folded : ""
        switch mark {
        case "<": return folded == "unk" ? 1 : 99
        case "[":
            if folded == "unk" { return 2 }
            if folded == "blank_audio" { return 4 }
            if folded == "silence" { return 5 }
            return 99
        case "(": return folded == "silence" ? 6 : 99
        default: return 99
        }
    }

    private static func removalCeiling(tagOpen: Bool, mark: Character) -> Int {
        if tagOpen { return 3 }
        switch mark {
        case "<": return 1
        case "[": return 5
        case "(": return 6
        default: return 0
        }
    }

    /// The same artifact patterns VoiceTranscriptSanitizer removes, in the same order.
    private static func removingRecognizedArtifacts(_ text: String) -> String {
        var stripped = text
        // One pass each, in sanitizer order. The frame walker does not remove a second match.
        let patterns = [
            #"<\s*unk\s*>"#,
            #"\[\s*unk\s*\]"#,
            #"<\|[^|<>]+\|>"#,
            #"\[\s*blank_audio\s*\]"#,
            #"\[\s*silence\s*\]"#,
            #"\(\s*silence\s*\)"#,
        ]
        for pattern in patterns {
            stripped = stripped.replacingOccurrences(
                of: pattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return stripped
    }

    /// The sanitizer deletes `<unk>`, `[unk]`, `[silence]`, `[blank_audio]`, and `(silence)`.
    /// `(unk)` stays.
    private static func removedWrapperWord(_ word: String, opener: Character) -> Bool {
        switch opener {
        case "<", "[":
            if word == "unk" { return true }
            return opener == "[" && (word == "silence" || word == "blank_audio")
        case "(":
            return word == "silence"
        default:
            return false
        }
    }

    private static func isPause(_ token: Token?) -> Bool {
        if case .pause = token?.kind { return true }
        return false
    }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var quoteStack: [Character] = []
        var index = text.startIndex
        var sawSpace = false
        var wordSpace = false

        func emit(_ kind: Token.Kind) {
            tokens.append(Token(kind: kind, space: sawSpace))
            sawSpace = false
        }

        func extend(_ character: Character) {
            if word.isEmpty {
                wordSpace = sawSpace
                sawSpace = false
            }
            word.append(character)
        }

        func flush() {
            guard !word.isEmpty else { return }
            tokens.append(Token(kind: .word(word, folded: fold(word)), space: wordSpace))
            word = ""
        }

        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character == "'" || character == "’" || character == "‘" {
                if isApostrophe(in: text, at: index, stack: quoteStack) {
                    extend(character)
                    index = next
                    continue
                }
                flush()
                _ = noteQuote(character, stack: &quoteStack)
                emit(.glue(character))
                index = next
                continue
            }
            if character.isLetter || character.isNumber || character == "_"
                || (character == "-" && !word.isEmpty) {
                extend(character)
                index = next
                continue
            }
            // The sanitizer keeps "uh/nova" and "uh@host" as one word, so a pause before
            // that word is not a boundary in front of "nova".
            if !word.isEmpty, "./@:".contains(character), next < text.endIndex,
               text[next].isLetter || text[next].isNumber {
                extend(character)
                index = next
                continue
            }
            // "1,000" is one number, not a clause break.
            if character == ",", word.last?.isNumber == true, next < text.endIndex, text[next].isNumber {
                extend(character)
                index = next
                continue
            }
            flush()
            if character == "<", next < text.endIndex, text[next] == "|" {
                emit(.glue(Self.adjacentTagOpen))
                index = text.index(after: next)
                continue
            }
            if character == "|", next < text.endIndex, text[next] == ">" {
                emit(.glue(Self.adjacentTagClose))
                index = text.index(after: next)
                continue
            }
            if let length = pauseMarkLength(in: text, at: index),
               !pauseMarkIsKept(in: text, at: index, length: length) {
                if quoteStack.isEmpty {
                    emit(.pause)
                } else if character == "…" {
                    emit(.glue("…"))
                } else {
                    for _ in 0..<length {
                        emit(.glue("."))
                    }
                }
                index = text.index(index, offsetBy: length)
                continue
            }
            if noteQuote(character, stack: &quoteStack) {
                emit(.glue(character))
            } else if character == "\n" {
                quoteStack.removeAll()
                emit(.newline)
            } else if ".!?".contains(character) {
                emit(.sentence(character))
            } else if ",;:".contains(character) {
                emit(.clause(character))
            } else if !" \t\r".contains(character) && !character.isWhitespace {
                emit(.glue(character))
            } else {
                sawSpace = true
            }
            index = next
        }
        flush()
        return tokens
    }

    /// Three ASCII dots, or one ellipsis, when the mark is not glued into a token or a path.
    private static func pauseMarkLength(in text: String, at index: String.Index) -> Int? {
        let character = text[index]
        if character == "…" {
            if index > text.startIndex {
                let previous = text[text.index(before: index)]
                if previous == "." || previous == "…" { return nil }
            }
            let after = text.index(after: index)
            if after < text.endIndex {
                let following = text[after]
                if following == "." || following == "…" { return nil }
            }
            return 1
        }
        guard character == "." else { return nil }
        let second = text.index(after: index)
        guard second < text.endIndex, text[second] == "." else { return nil }
        let third = text.index(after: second)
        guard third < text.endIndex, text[third] == "." else { return nil }
        if index > text.startIndex, text[text.index(before: index)] == "." { return nil }
        let fourth = text.index(after: third)
        if fourth < text.endIndex, text[fourth] == "." { return nil }
        return 3
    }

    private static func pauseMarkIsKept(in text: String, at index: String.Index, length: Int) -> Bool {
        let end = text.index(index, offsetBy: length)
        let before = index > text.startIndex ? text[text.index(before: index)] : nil
        let after = end < text.endIndex ? text[end] : nil
        if let before, let after, !before.isWhitespace, !after.isWhitespace { return true }
        if before == "/" || before == "\\" { return true }
        if after == "/" || after == "\\" { return true }
        return false
    }

    /// `don't` and `boys'` stay one word. A paired `'` or `‘…’` is a quote, so the
    /// ellipsis inside it is not a command boundary.
    private static func isApostrophe(in text: String, at index: String.Index, stack: [Character]) -> Bool {
        let character = text[index]
        if character == "‘" { return false }
        let precededByLetter = index > text.startIndex && text[text.index(before: index)].isLetter
        let next = text.index(after: index)
        let followedByLetter = next < text.endIndex && text[next].isLetter
        if precededByLetter, followedByLetter { return true }
        if character == "'", stack.last == "'" { return false }
        if character == "’", stack.last == "‘" || stack.last == "’" { return false }
        return precededByLetter
    }

    private static func noteQuote(_ character: Character, stack: inout [Character]) -> Bool {
        switch character {
        case "\"", "`":
            if stack.last == character { stack.removeLast() } else { stack.append(character) }
        case "“":
            stack.append("“")
        case "”":
            if stack.last == "“" { stack.removeLast() }
        case "«":
            stack.append("«")
        case "»":
            if stack.last == "«" { stack.removeLast() }
        case "‘":
            stack.append("‘")
        case "’":
            if stack.last == "‘" || stack.last == "’" { stack.removeLast() } else { stack.append("’") }
        case "'":
            if stack.last == "'" { stack.removeLast() } else { stack.append("'") }
        default:
            return false
        }
        return true
    }

    private static func commands(in tokens: [Token]) -> [Command] {
        var found: [Command] = []
        var lastList: Int?
        var index = 0
        while index < tokens.count {
            if let command = match(at: index, tokens: tokens, lastList: lastList) {
                if case .list(let number) = command.kind { lastList = number }
                found.append(command)
                index += command.length
            } else {
                index += 1
            }
        }
        return droppingLoneInteriorList(found, tokens: tokens)
    }

    private static func match(at index: Int, tokens: [Token], lastList: Int?) -> Command? {
        for phrase in phrases {
            guard matches(phrase.words, at: index, tokens: tokens) else { continue }
            // The words after a list marker are the item. Line, paragraph, and scratch are the whole phrase.
            guard isWholePhrase(from: index, length: phrase.words.count, tokens: tokens) else { continue }
            // Recognizer punctuation alone is not enough to delete a sentence: "Apaga isso." is
            // ordinary speech. Scratch needs the start of the dictation or a real spoken pause.
            if case .scratch = phrase.kind, index > 0, !isPause(tokens[index - 1]) { continue }
            return Command(
                start: index,
                length: lengthIncludingTrailingPunctuation(phrase.words.count, at: index, tokens: tokens),
                kind: phrase.kind
            )
        }
        guard let number = listNumber(at: index, tokens: tokens),
              isListMarker(number, at: index, tokens: tokens, lastList: lastList)
        else { return nil }
        return Command(
            start: index,
            length: lengthIncludingTrailingPunctuation(2, at: index, tokens: tokens),
            kind: .list(number)
        )
    }

    /// Start, end, a pause, or punctuation. Nothing else may sit in the phrase with the command.
    private static func isWholePhrase(from index: Int, length: Int, tokens: [Token]) -> Bool {
        isBoundary(before: index, tokens: tokens) && isBoundary(at: index + length, tokens: tokens)
    }

    private static func isBoundary(before index: Int, tokens: [Token]) -> Bool {
        index == 0 || isBoundaryToken(tokens[index - 1])
    }

    private static func isBoundary(at index: Int, tokens: [Token]) -> Bool {
        index >= tokens.count || isBoundaryToken(tokens[index])
    }

    private static func isBoundaryToken(_ token: Token) -> Bool {
        switch token.kind {
        case .sentence, .clause, .pause, .newline:
            true
        case .word, .glue:
            false
        }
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

    private static func matches(_ words: [String], at index: Int, tokens: [Token]) -> Bool {
        guard index + words.count <= tokens.count else { return false }
        for (offset, word) in words.enumerated() {
            guard case .word(_, let folded) = tokens[index + offset].kind, folded == word else { return false }
        }
        return true
    }

    private static let listConnectors: Set<String> = [
        "and", "or", "the", "of", "in", "to", "then", "e", "ou", "o", "a", "os", "as", "de", "da", "do", "no", "na",
    ]

    /// A marker opens a list after a boundary. Mid-sentence it only counts as "number one" or as the
    /// next number of a list already open, and never right after a connector ("issue number 12 and
    /// issue number 13", "number one in sales and number two in support").
    private static func isListMarker(_ number: Int, at index: Int, tokens: [Token], lastList: Int?) -> Bool {
        if isBoundary(before: index, tokens: tokens) { return true }
        if case .word(_, let previous) = tokens[index - 1].kind, listConnectors.contains(previous) { return false }
        if let lastList { return number == lastList + 1 }
        return number == 1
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
            if tokens[index].space { atoms.append(.space) }
            switch tokens[index].kind {
            case .word(let original, _):
                atoms.append(.word(original))
            case .sentence(let mark):
                atoms.append(.sentence(mark))
            case .clause(let mark):
                atoms.append(.clause(mark))
            case .glue(let mark):
                atoms.append(.glue(mark))
            case .pause:
                atoms.append(.pause)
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
            atoms.append(.space)
        }
    }

    private static func dropTrailingClause(_ atoms: inout [Atom]) {
        while case .pause = atoms.last { atoms.removeLast() }
        if case .clause = atoms.last { atoms.removeLast() }
    }

    /// Deletes the previous phrase in this transcript: words since the last sentence, line, or list.
    private static func scratch(_ atoms: inout [Atom]) {
        var removedWord = false
        while let last = atoms.popLast() {
            switch last {
            case .word:
                removedWord = true
            case .clause, .glue, .pause:
                if removedWord { return }
            case .sentence, .newline, .paragraph:
                if removedWord {
                    atoms.append(last)
                    return
                }
            case .list:
                return
            case .space:
                break
            }
        }
    }

    private static func render(_ atoms: [Atom]) -> String {
        var output = ""
        var pending: Break?
        var pendingSpace = false
        enum Break { case line, paragraph }

        func writeSpace() {
            if pendingSpace, let last = output.last, !last.isWhitespace { output += " " }
            pendingSpace = false
        }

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
                writeSpace()
                output += word
            case .sentence(let mark), .clause(let mark):
                writeBreak()
                pendingSpace = false
                output += String(mark)
            case .glue(let mark):
                writeBreak()
                writeSpace()
                if mark == Self.adjacentTagOpen {
                    output += "<|"
                } else if mark == Self.adjacentTagClose {
                    output += "|>"
                } else {
                    output += String(mark)
                }
            case .pause, .space:
                pendingSpace = true
            case .newline:
                pending = .line
            case .paragraph:
                pending = .paragraph
            case .list(let number):
                pending = output.isEmpty ? nil : .line
                writeBreak()
                if !output.isEmpty, !output.hasSuffix("\n") { output += "\n" }
                output += "\(number). "
                pendingSpace = false
            }
        }
        if output.isEmpty {
            switch pending {
            case .line: return "\n"
            case .paragraph: return "\n\n"
            case nil: return ""
            }
        }
        let trailing = pending
        writeBreak()
        var trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trailing {
        case .line:
            trimmed += "\n"
        case .paragraph:
            trimmed += "\n\n"
        case nil:
            break
        }
        return trimmed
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
