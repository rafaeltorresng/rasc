import Foundation

public struct MeetingShapeGuardResult: Equatable, Sendable {
    public let section: MeetingShapeSection
    public let droppedLineCount: Int

    public init(section: MeetingShapeSection, droppedLineCount: Int) {
        self.section = section
        self.droppedLineCount = droppedLineCount
    }
}

/// Deterministic post-generation guard for Shape Meeting.
/// Every candidate proper name, number, money amount, percentage, date, time,
/// and technical identifier in an output bullet must appear in the meeting's
/// notes or transcript, otherwise the entire bullet is dropped.
public enum MeetingShapeGuard {
    public static func sanitize(
        _ section: MeetingShapeSection,
        originalNotes: String,
        segments: [MeetingSegment]
    ) -> MeetingShapeGuardResult {
        let corpus = SourceCorpus(originalNotes: originalNotes, segments: segments)
        var dropped = 0

        func filterLines(_ lines: [String]) -> [String] {
            MeetingShapePlanner.normalizedItems(lines).filter { line in
                guard corpus.allows(line) else {
                    dropped += 1
                    return false
                }
                return true
            }
        }

        let summary = Array(filterLines(section.summary).prefix(MeetingShapePlanner.maxSummaryBullets))
        let decisions = filterLines(section.decisions)
        let actionItems = filterLines(section.actionItems)
        let openQuestions = filterLines(section.openQuestions)

        return MeetingShapeGuardResult(
            section: MeetingShapeSection(
                summary: summary,
                decisions: decisions,
                actionItems: actionItems,
                openQuestions: openQuestions
            ),
            droppedLineCount: dropped
        )
    }

    // MARK: - Source corpus index

    private struct SourceCorpus {
        /// Notes + raw segment text (excludes synthetic speaker labels and transcript timestamps).
        let rawText: String
        /// Notes + formatted lines including transcript `[mm:ss]` timestamps.
        let formattedText: String
        /// Lowercased, diacritic-folded word tokens from `rawText`.
        let foldedWords: Set<String>
        /// Space-joined folded word stream for contiguous multi-word phrase checks.
        let foldedWordStream: String
        /// Normalized literal sets extracted from `rawText` (and timestamps from `formattedText`).
        let moneyLiterals: [RefineMoneyLiteral]
        let percentageLiterals: [RefinePercentageLiteral]
        let timeLiterals: [RefineTimeLiteral]
        let transcriptTimestamps: Set<String>
        let numericDates: Set<String>
        let weekdays: Set<String>
        let months: Set<String>
        let relativeDeadlines: Set<String>
        let plainNumbers: Set<String>
        let parsedNumbers: Set<Decimal>
        let versions: Set<String>
        let technicalLiterals: Set<String>
        let sourceClauses: [String]

        init(originalNotes: String, segments: [MeetingSegment]) {
            let segmentTexts = segments.map(\.text)
            let formattedLines = segments.map(MeetingTranscriptFormatter.formatLine)

            let rawParts = ([originalNotes] + segmentTexts).filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let formattedParts = ([originalNotes] + formattedLines).filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }

            self.rawText = rawParts.joined(separator: "\n")
            self.formattedText = formattedParts.joined(separator: "\n")

            let words = MeetingShapeGuard.foldedWordTokens(in: rawText)
            self.foldedWords = Set(words)
            self.foldedWordStream = " " + words.joined(separator: " ") + " "

            self.moneyLiterals = RefineMoneyLiteralValidator.extract(from: rawText)
            self.percentageLiterals = RefinePercentageLiteralValidator.extract(from: rawText)
            self.timeLiterals = RefineTimeLiteralValidator.extract(from: rawText)
            self.transcriptTimestamps = MeetingShapeGuard.extractTimestamps(from: formattedText)
            self.numericDates = MeetingShapeGuard.extractNumericDates(from: rawText)
            self.weekdays = MeetingShapeGuard.extractWeekdays(from: rawText)
            self.months = MeetingShapeGuard.extractMonths(from: rawText)
            self.relativeDeadlines = MeetingShapeGuard.extractRelativeDeadlines(from: rawText)
            let numbers = MeetingShapeGuard.extractStandaloneNumbers(from: rawText)
            self.plainNumbers = numbers.raw
            self.parsedNumbers = numbers.parsed
            self.versions = MeetingShapeGuard.extractVersions(from: rawText)
            self.technicalLiterals = MeetingShapeGuard.extractTechnicalLiterals(from: rawText)
            self.sourceClauses = MeetingShapeGuard.splitClauses(rawText)
        }

        func allows(_ line: String) -> Bool {
            // 1. Money literals (currency + amount)
            for literal in RefineMoneyLiteralValidator.extract(from: line) {
                if !matchesMoney(literal) { return false }
            }

            // 2. Percentages
            for literal in RefinePercentageLiteralValidator.extract(from: line) {
                if !matchesPercentage(literal) { return false }
            }

            // 3. Clock times & transcript timestamps
            for literal in RefineTimeLiteralValidator.extract(from: line) {
                if !matchesTime(literal) { return false }
            }
            for stamp in MeetingShapeGuard.extractTimestamps(from: line) {
                if !transcriptTimestamps.contains(stamp) { return false }
            }

            // 4. Dates (numeric, weekday, month, explicit relative deadlines)
            for date in MeetingShapeGuard.extractNumericDates(from: line) {
                if !numericDates.contains(date) { return false }
            }
            for weekday in MeetingShapeGuard.extractWeekdays(from: line) {
                if !weekdays.contains(weekday) { return false }
            }
            for month in MeetingShapeGuard.extractMonths(from: line) {
                if !months.contains(month) { return false }
            }
            for marker in MeetingShapeGuard.extractRelativeDeadlines(from: line) {
                if !relativeDeadlines.contains(marker) { return false }
            }

            // 5. Version strings & standalone numbers
            for version in MeetingShapeGuard.extractVersions(from: line) {
                if !versions.contains(version) { return false }
            }
            let lineNumbers = MeetingShapeGuard.extractStandaloneNumbers(from: line)
            for rawNumber in lineNumbers.raw {
                if plainNumbers.contains(rawNumber) { continue }
                if case let .parsed(decimal) = RefineMoneyLiteralValidator.parseAmount(rawNumber),
                   parsedNumbers.contains(decimal)
                {
                    continue
                }
                return false
            }

            // 6. Technical identifiers (URLs, emails, handles, opaque IDs, code, PR/issue refs)
            for literal in MeetingShapeGuard.extractTechnicalLiterals(from: line) {
                if !technicalLiterals.contains(literal) { return false }
            }

            // 7. Proper names (single capitalized words & contiguous multi-word names)
            for namePhrase in MeetingShapeGuard.extractCandidateNames(from: line) {
                if !matchesNamePhrase(namePhrase) { return false }
            }

            // 8. Uncertainty hedge preservation against strongly matched source clause
            if dropsUncertaintyHedge(in: line) { return false }

            return true
        }

        private func matchesMoney(_ candidate: RefineMoneyLiteral) -> Bool {
            let foldedCandidate = MeetingShapeGuard.fold(candidate.rawValue)
            return moneyLiterals.contains { source in
                if MeetingShapeGuard.fold(source.rawValue) == foldedCandidate { return true }
                guard source.currency == candidate.currency,
                      case let .parsed(sourceAmount) = source.amount,
                      case let .parsed(candidateAmount) = candidate.amount
                else { return false }
                return sourceAmount == candidateAmount
            }
        }

        private func matchesPercentage(_ candidate: RefinePercentageLiteral) -> Bool {
            let foldedCandidate = MeetingShapeGuard.fold(candidate.rawValue)
            return percentageLiterals.contains { source in
                if MeetingShapeGuard.fold(source.rawValue) == foldedCandidate { return true }
                guard case let .parsed(sourceValue) = source.value,
                      case let .parsed(candidateValue) = candidate.value
                else { return false }
                return sourceValue == candidateValue
            }
        }

        private func matchesTime(_ candidate: RefineTimeLiteral) -> Bool {
            let normalizedCandidate = candidate.rawValue
                .replacingOccurrences(of: " ", with: "")
                .lowercased()
            if transcriptTimestamps.contains(normalizedCandidate) { return true }
            return timeLiterals.contains { source in
                if source.rawValue.replacingOccurrences(of: " ", with: "").lowercased() == normalizedCandidate {
                    return true
                }
                guard case let .parsed(sourceMinutes, sourceFamily) = source.value,
                      case let .parsed(candidateMinutes, candidateFamily) = candidate.value
                else { return false }
                return sourceMinutes == candidateMinutes && sourceFamily == candidateFamily
            }
        }

        private func matchesNamePhrase(_ tokens: [String]) -> Bool {
            let foldedTokens = tokens.map(MeetingShapeGuard.fold)
            if foldedTokens.count == 1 {
                return foldedWords.contains(foldedTokens[0])
            }
            let needle = " " + foldedTokens.joined(separator: " ") + " "
            return foldedWordStream.contains(needle)
        }

        private func dropsUncertaintyHedge(in line: String) -> Bool {
            // Questions are already framed as unresolved rather than confirmed facts.
            if line.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
                return false
            }
            if MeetingShapeGuard.containsHedge(line) {
                return false
            }

            let lineTokens = Set(MeetingShapeGuard.foldedWordTokens(in: line))
                .subtracting(MeetingShapeGuard.overlapStopwords)
            guard lineTokens.count >= 2 else { return false }

            // Find source clauses that carry an explicit hedge and closely cover this line.
            for clause in sourceClauses {
                guard MeetingShapeGuard.containsHedge(clause) else { continue }
                let clauseTokens = Set(MeetingShapeGuard.foldedWordTokens(in: clause))
                    .subtracting(MeetingShapeGuard.overlapStopwords)
                guard !clauseTokens.isEmpty else { continue }
                let shared = lineTokens.intersection(clauseTokens)
                let coverage = Double(shared.count) / Double(lineTokens.count)
                guard shared.count >= 2, coverage >= 0.6 else { continue }
                // Reuse RefineUncertaintyLossGuard: drop when the claim loses its hedge
                // or when condensing stripped the hedge leaving an unhedged statement.
                let evaluation = RefineUncertaintyLossGuard.evaluate(claim: clause, suggestion: line)
                if evaluation != .allowed {
                    return true
                }
            }
            return false
        }
    }

    // MARK: - Extraction helpers

    private static let cachedRegexes: [String: NSRegularExpression] = {
        let patterns: [String: (String, NSRegularExpression.Options)] = [
            "timestamp": (#"(?<![\p{L}\p{N}_])(?:\d{1,2}:)?[0-5]\d:[0-5]\d(?![\p{L}\p{N}_])"#, []),
            "isoDate": (#"\b\d{4}-\d{2}-\d{2}\b"#, []),
            "slashDate": (#"\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#, []),
            "version": (#"(?<![\p{L}\p{N}_])v\d+(?:\.\d+)+(?![\p{L}\p{N}_])"#, [.caseInsensitive]),
            "standaloneNumber": (#"(?<![\p{L}\p{N}_])(?:\d{1,3}(?:[.,]\d{3})+|\d+(?:[.,]\d+)?)(?![\p{L}\p{N}_])"#, []),
            "moneySpan": (#"(?<![\p{L}\p{N}_])(?:R\$|US\$|BRL|USD|EUR|GBP|JPY|\$|€|£|¥)\s*[+-]?\d+(?:[.,]\d+)*(?![\p{L}\p{N}_])"#, [.caseInsensitive]),
            "percentSpan": (#"(?<![\p{L}\p{N}_])[+-]?\d+(?:[.,]\d+)?\s*%(?![\p{L}\p{N}_])"#, []),
            "timeSpan": (#"(?<![\p{L}\p{N}_])(?:1[0-2]|0?[1-9])(?::[0-5]\d)?\s*(?:AM|PM)(?![\p{L}\p{N}_])|(?<![\p{L}\p{N}_])(?:[01]?\d|2[0-3])h(?:[0-5]\d)?(?![\p{L}\p{N}_])|(?<![\p{L}\p{N}_])(?:[01]?\d|2[0-3]):[0-5]\d(?![\p{L}\p{N}_])"#, [.caseInsensitive]),
            "urlSpan": (#"https?://[^\s\)\]\"']+"#, [.caseInsensitive]),
            "opaqueSpan": (#"\b[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}\b|\b[A-Z]{2,}-\d+\b|(?<![\p{L}\p{N}_])#\d+\b"#, [.caseInsensitive]),
            "dayNumber": (#"\b\d{1,2}\b"#, []),
        ]
        var result: [String: NSRegularExpression] = [:]
        for (key, (pattern, options)) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
                result[key] = regex
            }
        }
        return result
    }()

    private static func ranges(for key: String, in text: String) -> [NSRange] {
        guard let regex = cachedRegexes[key] else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).map(\.range)
    }

    private static func strings(for key: String, in text: String) -> [String] {
        ranges(for: key, in: text).compactMap { range in
            Range(range, in: text).map { String(text[$0]) }
        }
    }

    private static func extractTimestamps(from text: String) -> Set<String> {
        Set(strings(for: "timestamp", in: text).map { $0.lowercased() })
    }

    private static func extractNumericDates(from text: String) -> Set<String> {
        let iso = strings(for: "isoDate", in: text)
        let slash = strings(for: "slashDate", in: text)
        return Set(iso + slash)
    }

    private static func extractVersions(from text: String) -> Set<String> {
        Set(strings(for: "version", in: text).map { $0.lowercased() })
    }

    private static func extractStandaloneNumbers(from text: String) -> (raw: Set<String>, parsed: Set<Decimal>) {
        // Mask spans owned by higher-level literal classes so e.g. `12` in `12:34`,
        // `PR-45`, `#42`, `v2.1.0`, `15%`, `12/05`, or URLs isn't double-checked as a bare integer.
        var excluded: [NSRange] = []
        for key in ["urlSpan", "opaqueSpan", "moneySpan", "percentSpan", "timeSpan", "timestamp", "isoDate", "slashDate", "version"] {
            excluded.append(contentsOf: ranges(for: key, in: text))
        }
        for literalRange in technicalLiteralRanges(in: text) {
            excluded.append(literalRange)
        }

        var raw = Set<String>()
        var parsed = Set<Decimal>()
        for matchRange in ranges(for: "standaloneNumber", in: text) {
            if excluded.contains(where: { NSIntersectionRange($0, matchRange).length > 0 }) {
                continue
            }
            guard let swiftRange = Range(matchRange, in: text) else { continue }
            let token = String(text[swiftRange])
            raw.insert(token)
            if case let .parsed(decimal) = RefineMoneyLiteralValidator.parseAmount(token) {
                parsed.insert(decimal)
            }
        }
        return (raw, parsed)
    }

    private static func extractTechnicalLiterals(from text: String) -> Set<String> {
        let trackedClasses: Set<RefineProtectedLiteralClass> = [
            .url, .email, .handle, .opaqueID, .codeLike, .identifier,
        ]
        var literals = Set<String>()
        for literal in RefineProtectedLiteralValidator.extract(from: text) {
            guard trackedClasses.contains(literal.literalClass) else { continue }
            // Skip plain capitalized PascalCase words handled by name check? Keep them if they have
            // internal uppercase + lowercase transition like `MeetingSession` or `iPhone`.
            literals.insert(fold(literal.value))
        }
        // Also explicitly catch `#123` refs even when preceded by punctuation like `(#123)`.
        for opaque in strings(for: "opaqueSpan", in: text) {
            literals.insert(fold(opaque))
        }
        return literals
    }

    private static func technicalLiteralRanges(in text: String) -> [NSRange] {
        guard let regex = try? NSRegularExpression(
            pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|\b[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]+\b|\b[a-z]+[A-Z][A-Za-z0-9]*\b|\b(?=[A-Za-z0-9]*[A-Za-z])(?=[A-Za-z0-9]*\d)[A-Za-z0-9]{3,}\b"#,
            options: []
        ) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).map(\.range)
    }

    // MARK: - Dates (weekdays, months, explicit relative deadlines)

    private static let weekdayMap: [String: String] = [
        // EN
        "monday": "monday", "mon": "monday",
        "tuesday": "tuesday", "tue": "tuesday", "tues": "tuesday",
        "wednesday": "wednesday", "wed": "wednesday",
        "thursday": "thursday", "thu": "thursday", "thur": "thursday", "thurs": "thursday",
        "friday": "friday", "fri": "friday",
        "saturday": "saturday", "sat": "saturday",
        "sunday": "sunday", "sun": "sunday",
        // PT (diacritic-folded)
        "segunda": "segunda", "segunda-feira": "segunda",
        "terca": "terca", "terca-feira": "terca",
        "quarta": "quarta", "quarta-feira": "quarta",
        "quinta": "quinta", "quinta-feira": "quinta",
        "sexta": "sexta", "sexta-feira": "sexta",
        "sabado": "sabado",
        "domingo": "domingo",
    ]

    private static let unambiguousMonthMap: [String: String] = [
        // EN
        "january": "january", "jan": "january",
        "february": "february", "feb": "february",
        "april": "april", "apr": "april",
        "june": "june", "jun": "june",
        "july": "july", "jul": "july",
        "august": "august", "aug": "august",
        "september": "september", "sep": "september", "sept": "september",
        "october": "october", "oct": "october",
        "november": "november", "nov": "november",
        "december": "december", "dec": "december",
        // PT (diacritic-folded)
        "janeiro": "janeiro",
        "fevereiro": "fevereiro", "fev": "fevereiro",
        "marco": "marco",
        "abril": "abril", "abr": "abril",
        "maio": "maio", "mai": "maio",
        "junho": "junho",
        "julho": "julho",
        "agosto": "agosto", "ago": "agosto",
        "setembro": "setembro",
        "outubro": "outubro", "out": "outubro",
        "novembro": "novembro",
        "dezembro": "dezembro", "dez": "dezembro",
    ]

    /// Words that are months only when capitalized or adjacent to a day/year number.
    private static let ambiguousMonthMap: [String: String] = [
        "march": "march", "mar": "march",
        "may": "may",
        "set": "setembro",
    ]

    private static let relativeDeadlinePhrases: [(phrase: String, key: String)] = [
        ("tomorrow", "tomorrow"),
        ("next week", "next_week"),
        ("next month", "next_month"),
        ("end of week", "eow"),
        ("end of day", "eod"),
        ("eow", "eow"),
        ("eod", "eod"),
        ("amanha", "amanha"),
        ("depois de amanha", "depois_de_amanha"),
        ("proxima semana", "proxima_semana"),
        ("semana que vem", "proxima_semana"),
        ("proximo mes", "proximo_mes"),
        ("mes que vem", "proximo_mes"),
        ("fim da semana", "fim_da_semana"),
        ("final da semana", "fim_da_semana"),
    ]

    private static func extractWeekdays(from text: String) -> Set<String> {
        let tokens = hyphenAwareFoldedTokens(in: text)
        var result = Set<String>()
        for token in tokens {
            if let key = weekdayMap[token] {
                result.insert(key)
            }
        }
        return result
    }

    private static func extractMonths(from text: String) -> Set<String> {
        let rawTokens = rawWordTokens(in: text)
        var result = Set<String>()
        for (index, token) in rawTokens.enumerated() {
            let folded = fold(token)
            if let key = unambiguousMonthMap[folded] {
                result.insert(key)
                continue
            }
            if let key = ambiguousMonthMap[folded] {
                let isCapitalized = token.first?.isUppercase == true && index > 0
                let prevIsNumber = index > 0 && rawTokens[index - 1].allSatisfy(\.isNumber)
                let nextIsNumber = index + 1 < rawTokens.count && rawTokens[index + 1].allSatisfy(\.isNumber)
                if isCapitalized || prevIsNumber || nextIsNumber {
                    result.insert(key)
                }
            }
        }
        return result
    }

    private static func extractRelativeDeadlines(from text: String) -> Set<String> {
        let folded = fold(text)
        var result = Set<String>()
        for (phrase, key) in relativeDeadlinePhrases {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: phrase) + #"\b"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            if regex.firstMatch(in: folded, range: NSRange(folded.startIndex..<folded.endIndex, in: folded)) != nil {
                result.insert(key)
            }
        }
        return result
    }

    // MARK: - Candidate proper names

    private static let ignoredNameWords: Set<String> = [
        // Role & section labels
        "you", "others", "summary", "decisions", "decision", "action", "actions",
        "items", "item", "open", "questions", "question", "owner", "owners",
        "note", "notes", "context", "status", "risk", "risks", "next", "steps",
        "step", "deadline", "due", "meeting", "team", "project", "transcript",
        "resumo", "decisoes", "decisao", "acao", "acoes", "itens", "pendencia",
        "pendencias", "pergunta", "perguntas", "duvida", "duvidas", "responsavel",
        "nota", "notas", "contexto", "risco", "riscos", "proximo", "proximos",
        "passos", "passo", "prazo", "reuniao", "equipe", "projeto",
        // Common acronyms / tech words that are not people or org names
        "api", "apis", "pr", "prs", "ui", "ux", "db", "ci", "cd", "ok", "id",
        "ids", "url", "urls", "pdf", "json", "html", "css", "sql", "http",
        "https", "tbd", "eta", "eod", "eow", "mvp", "cli", "sdk",
        // EN common sentence starters & function words
        "the", "this", "that", "these", "those", "we", "they", "he", "she", "it",
        "our", "their", "your", "my", "no", "yes", "all", "some", "any", "each",
        "both", "if", "when", "where", "while", "after", "before", "until", "by",
        "for", "from", "with", "without", "on", "in", "at", "to", "of", "as",
        "keep", "kept", "use", "using", "move", "moved", "ship", "shipped",
        "add", "added", "fix", "fixed", "check", "update", "updated", "review",
        "send", "share", "confirm", "confirmed", "decide", "decided", "agree",
        "agreed", "wait", "waiting", "plan", "planned", "schedule", "scheduled",
        "create", "created", "build", "built", "test", "testing", "tested",
        "run", "running", "deploy", "deployed", "release", "released", "hold",
        "pause", "paused", "start", "started", "stop", "stopped", "drop", "dropped",
        "follow", "ask", "call", "meet", "verify", "investigate", "clarify",
        "prepare", "draft", "write", "open", "close", "closed", "remove", "removed",
        "switch", "migrate", "enable", "disable", "support", "document", "publish",
        "approve", "approved", "reject", "rejected", "postpone", "postponed",
        "pending", "blocked", "maybe", "perhaps", "possibly", "probably",
        "should", "could", "would", "will", "need", "needs", "must", "can",
        "whether", "why", "what", "how", "who", "which", "does", "do", "is",
        "are", "was", "were", "have", "has", "had", "not", "still", "only",
        "new", "old", "current", "final", "first", "second", "third", "last",
        "main", "full", "local", "remote", "public", "private", "default",
        "manual", "automatic", "initial", "possible", "unclear", "none",
        "target", "goal", "focus", "scope", "memory", "latency", "animation",
        "search", "backup", "cache", "issue", "issues", "ticket", "tickets",
        "bug", "bugs", "error", "errors", "outage", "incident", "migration",
        "release", "rollout", "rollback", "version", "plan", "budget", "cost",
        "pricing", "annual", "monthly", "churn", "summary", "outcome", "outcomes",
        "overview", "takeaway", "takeaways", "reminder", "followup", "customer",
        "customers", "client", "clients", "user", "users", "there", "here",
        "however", "instead", "overall", "currently", "finally", "otherwise",
        "agreed", "noted", "mentioned", "raised", "asked", "suggested",
        "recommended", "proposed", "flagged", "reported", "observed", "validated",
        "cancelled", "canceled", "delayed", "remaining", "missing", "needed",
        "required", "expected", "estimated", "likely", "unlikely", "uncertain",
        // PT common sentence starters & function words
        "os", "as", "um", "uma", "uns", "umas", "este", "esta", "esse", "essa",
        "isso", "isto", "aquele", "aquela", "nos", "eles", "elas", "ele", "ela",
        "seu", "sua", "nosso", "nossa", "meu", "minha", "nao", "sim", "todos",
        "todas", "alguns", "algumas", "cada", "ambos", "ambas", "se", "quando",
        "onde", "enquanto", "depois", "antes", "ate", "por", "para", "com", "sem",
        "em", "no", "na", "nos", "nas", "do", "da", "dos", "das", "de", "ao",
        "aos", "pelo", "pela", "manter", "mantido", "mantida", "usar", "usando",
        "mover", "movido", "entregar", "entrega", "adicionar", "adicionado",
        "corrigir", "corrigido", "verificar", "checar", "atualizar", "atualizado",
        "revisar", "enviar", "envio", "compartilhar", "confirmar", "confirmado",
        "decidir", "decidido", "acordar", "acordado", "aguardar", "aguardando",
        "esperar", "planejar", "agendar", "marcar", "criar", "criado", "construir",
        "testar", "testado", "rodar", "executar", "publicar", "lancar", "lancamento",
        "pausar", "iniciar", "parar", "fechar", "abrir", "remover", "trocar",
        "migrar", "ativar", "desativar", "suportar", "documentar", "aprovar",
        "aprovado", "rejeitar", "adiar", "adiado", "pendente", "bloqueado",
        "talvez", "possivelmente", "provavelmente", "acho", "pode", "deve",
        "precisa", "precisamos", "vamos", "vai", "foi", "ser", "sera", "estar",
        "esta", "estao", "tem", "ter", "qual", "quais", "como", "quem", "porque",
        "por que", "ainda", "somente", "apenas", "novo", "nova", "atual", "final",
        "primeiro", "primeira", "segundo", "ultimo", "ultima", "definir", "definido",
        "validar", "validado", "investigar", "esclarecer", "preparar", "redigir",
        "acompanhar", "perguntar", "ligar", "falar", "combinar", "combinado",
        "avaliar", "analisar", "resolver", "reduzir", "aumentar", "mudar", "mudanca",
        "seguir", "continuar", "evitar", "garantir", "incluir", "excluir", "nenhum",
        "nenhuma", "nada", "tudo", "mais", "menos", "sobre", "entre", "contra",
        "existe", "existem", "houve", "havera", "meta", "metas", "foco", "escopo",
        "teto", "valor", "custo", "plano", "aumento", "queda", "melhoria", "ajuste",
        "ajustar", "teste", "testes", "etapa", "etapas", "tema", "temas", "erro",
        "erros", "falha", "falhas", "uso", "versao", "tarefa", "tarefas", "cliente",
        "clientes", "usuario", "usuarios", "resultado", "resultados", "possivel",
        "possibilidade", "questao", "questoes", "data", "horario", "memoria",
        "latencia", "busca", "orcamento", "preco", "precos", "contrato", "guia",
    ]

    private static let hedgePhrases: [String] = [
        "maybe", "perhaps", "possibly", "might", "could", "i think", "it seems",
        "i guess", "not sure", "seems", "probably", "likely",
        "talvez", "acho que", "pode ser", "e possivel", "possivelmente",
        "quem sabe", "nao sei se", "sera que", "acredito que", "suponho que",
        "hipotese", "provavelmente",
        "quizas", "quiza", "tal vez", "a lo mejor", "creo que", "puede que",
        "no se si", "probablemente",
    ]

    private static func containsHedge(_ text: String) -> Bool {
        let folded = fold(text)
        return hedgePhrases.contains { phrase in
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: phrase) + #"\b"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return false }
            return regex.firstMatch(in: folded, range: NSRange(folded.startIndex..<folded.endIndex, in: folded)) != nil
        }
    }

    private static let overlapStopwords: Set<String> = [
        "o", "a", "os", "as", "de", "do", "da", "dos", "das", "que", "e", "em",
        "no", "na", "um", "uma", "para", "por", "com", "se", "ao", "aos",
        "the", "of", "to", "in", "on", "for", "and", "or", "is", "be", "it",
        "this", "that", "we", "you", "i", "my", "our", "should", "will", "would",
        "maybe", "perhaps", "possibly", "might", "could", "probably", "likely",
        "talvez", "acho", "pode", "ser", "possivel", "possivelmente", "provavelmente",
        "quem", "sabe", "parece", "seems", "think", "guess", "not", "sure",
    ]

    private static func extractCandidateNames(from line: String) -> [[String]] {
        // Strip Markdown emphasis markers so `**Carlos**:` is scanned identically to `Carlos:`.
        let cleaned = line
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")

        // Remove URLs/emails/handles/opaque IDs so they aren't misread as person names.
        var masked = cleaned
        for key in ["urlSpan", "opaqueSpan"] {
            guard let regex = cachedRegexes[key] else { continue }
            masked = regex.stringByReplacingMatches(
                in: masked,
                range: NSRange(masked.startIndex..<masked.endIndex, in: masked),
                withTemplate: " "
            )
        }

        let words = scanWordPositions(in: masked)
        var phrases: [[String]] = []
        var index = 0

        while index < words.count {
            let entry = words[index]
            guard isCandidateNameToken(entry.word, atSentenceStart: entry.atSentenceStart) else {
                index += 1
                continue
            }

            var phrase = [entry.word]
            var next = index + 1
            while next < words.count {
                let candidate = words[next]
                guard !candidate.precededByBoundary,
                      isCandidateNameContinuation(candidate.word)
                else { break }
                phrase.append(candidate.word)
                next += 1
            }

            phrases.append(phrase)
            index = next
        }

        return phrases
    }

    private struct PositionedWord {
        let word: String
        let atSentenceStart: Bool
        let precededByBoundary: Bool
    }

    private static func scanWordPositions(in text: String) -> [PositionedWord] {
        var result: [PositionedWord] = []
        var current = ""
        var atSentenceStart = true
        var pendingSentenceStart = true
        var precededByBoundary = true

        func flush() {
            guard !current.isEmpty else { return }
            result.append(PositionedWord(
                word: current,
                atSentenceStart: pendingSentenceStart,
                precededByBoundary: precededByBoundary
            ))
            current = ""
            atSentenceStart = false
            precededByBoundary = false
        }

        for char in text {
            if char.isLetter || char.isNumber || char == "_" {
                if current.isEmpty {
                    pendingSentenceStart = atSentenceStart
                }
                current.append(char)
                continue
            }
            if !current.isEmpty { flush() }
            if ".!?;\n".contains(char) {
                atSentenceStart = true
                precededByBoundary = true
            } else if ",:()[]{}—–-/".contains(char) {
                precededByBoundary = true
            }
        }
        if !current.isEmpty { flush() }
        return result
    }

    private static func isCandidateNameToken(_ word: String, atSentenceStart: Bool) -> Bool {
        guard word.count >= 2,
              let first = word.first,
              first.isUppercase,
              !word.contains("_"),
              !word.contains(where: \.isNumber)
        else { return false }

        let folded = fold(word)
        if weekdayMap[folded] != nil || unambiguousMonthMap[folded] != nil || ambiguousMonthMap[folded] != nil {
            return false
        }
        if ignoredNameWords.contains(folded) {
            return false
        }
        // Common Portuguese abstract nouns/adverbs at sentence start (e.g. "Validação", "Revisão", "Possivelmente").
        if atSentenceStart {
            let ptCommonSuffixes = ["cao", "sao", "coes", "soes", "mente"]
            if folded.count >= 6 && ptCommonSuffixes.contains(where: { folded.hasSuffix($0) }) {
                return false
            }
        }
        // Ignore pure camelCase/internal-uppercase technical tokens (checked by technical literal guard).
        if word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase) {
            return false
        }
        return true
    }

    private static func isCandidateNameContinuation(_ word: String) -> Bool {
        isCandidateNameToken(word, atSentenceStart: false)
    }

    // MARK: - Normalization helpers

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func rawWordTokens(in text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func foldedWordTokens(in text: String) -> [String] {
        rawWordTokens(in: text).map(fold)
    }

    private static func hyphenAwareFoldedTokens(in text: String) -> [String] {
        fold(text)
            .split { !$0.isLetter && !$0.isNumber && $0 != "-" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            .filter { !$0.isEmpty }
    }

    private static let clauseBoundaryRegex = try? NSRegularExpression(
        pattern: #"[!?;\n]|[.,](?!\d)|\b(?:mas|but|however|porém|porem)\b|\b(?:e|and)\s+(?=(?:maybe|perhaps|possibly|might|could|probably|likely|talvez|acho\s+que|pode\s+ser|provavelmente)\b)"#,
        options: [.caseInsensitive]
    )

    private static func splitClauses(_ text: String) -> [String] {
        guard let regex = clauseBoundaryRegex else {
            return text.split(whereSeparator: { ".!?\n".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        var clauses: [String] = []
        var cursor = text.startIndex
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let chunk = String(text[cursor..<matchRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { clauses.append(chunk) }
            cursor = matchRange.upperBound
        }
        let tail = String(text[cursor...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { clauses.append(tail) }
        return clauses
    }
}
