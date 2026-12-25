import Foundation

/// Keeps numeric dates (`12/03`, `2026-12-25`) and plain decimals (`2.5`, `1.234,50`) as they were
/// written. Money, percentages and clock times have validators of their own.
///
/// Separators and leading zeros may change, never the numbers or their order: `12/03` is March in one
/// country and December in another, so writing the month out would be a guess. A translation or an
/// instruction may ask for exactly that, so there only the other numbers of the date are required.
public enum RefineDateAndDecimalValidator {
    private static let ignored = [
        #"https?://\S+"#,
        #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#,
        #"(?<![\p{L}\p{N}_])(?:R\$|US\$|BRL|USD|EUR|GBP|JPY|\$|€|£|¥)\s*[+-]?\d[\d.,]*"#,
        #"\d+(?:[.,]\d+)*\s?%"#,
    ]
    private static let date =
        #"(?<![\p{L}\p{N}_./-])(?:\d{4}-\d{1,2}-\d{1,2}|\d{1,2}([/.-])\d{1,2}\1\d{2,4}|\d{1,2}/\d{1,2})(?![\p{L}\p{N}_/-])(?![.,]\d)"#
    private static let number = #"(?<![\p{L}\p{N}_])(?<!\d[.,])\d+(?:[.,]\d+)*(?![\p{L}\p{N}_])"#

    static public func validate(
        source: String, proposal: String, allowsWrittenMonth: Bool = false
    ) -> RefineProtectedLiteralValidationOutcome {
        let required = literals(in: source)
        guard !required.dates.isEmpty || !required.decimals.isEmpty else { return .valid }
        let proposed = literals(in: proposal)
        let numbers = matches(number, in: proposal).map(parts)

        for value in required.dates where !proposed.dates.contains(where: { sameDate(value, $0) }) {
            let written = Set(numbers.flatMap { $0 }.map(trimmed))
            if allowsWrittenMonth, value.filter({ !written.contains(trimmed($0)) }).count <= 1 { continue }
            return invalid(proposed.dates.isEmpty ? .dropped : .mutated, .date)
        }
        for value in required.decimals where !numbers.contains(where: { sameNumber(value, $0) }) {
            return invalid(proposed.decimals.isEmpty ? .dropped : .mutated, .decimal)
        }
        return .valid
    }

    static public func finalize(_ result: RefinementResult, for request: RefinementRequest) -> RefinementResult {
        guard result.decision == .changed,
              case let .invalid(violation) = validate(
                  source: request.inputText, proposal: result.text,
                  allowsWrittenMonth: request.isTranslation || request.instruction != nil
              )
        else { return result }
        return RefinementResult(
            decision: .noChange,
            kind: .alreadyGood,
            text: request.inputText,
            languageTrace: result.languageTrace,
            protectedLiteralTrace: RefinementProtectedLiteralTrace(
                validatorEvaluated: true,
                validatorRejected: true,
                violationReason: violation.reason,
                literalClass: violation.literalClass
            )
        )
    }

    private static func literals(in text: String) -> (dates: [[String]], decimals: [[String]]) {
        var rest = text
        for pattern in ignored { rest = replacing(pattern, in: rest) }
        let dates = matches(date, in: rest).map(parts)
        rest = replacing(date, in: rest)
        return (dates, matches(number, in: rest).map(parts).filter { $0.count > 1 })
    }

    private static func sameDate(_ lhs: [String], _ rhs: [String]) -> Bool {
        func equal(_ lhs: [String], _ rhs: [String]) -> Bool {
            lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { left, right in
                trimmed(left) == trimmed(right)
                    || (left.count == 4 && right.count == 2 && left.hasSuffix(right))
                    || (right.count == 4 && left.count == 2 && right.hasSuffix(left))
            }
        }
        // A year in front says the order, so `2026-12-25` and `25/12/2026` are the same day.
        let yearFirst = (lhs.first?.count == 4) != (rhs.first?.count == 4)
        return equal(lhs, rhs) || (yearFirst && equal(lhs, rhs.reversed()))
    }

    private static func sameNumber(_ lhs: [String], _ rhs: [String]) -> Bool {
        if lhs == rhs { return true }
        // `1.000` and `1000`: only groups of three can be thousands.
        let isGrouped = lhs.dropFirst().allSatisfy { $0.count == 3 } && rhs.dropFirst().allSatisfy { $0.count == 3 }
        return isGrouped && lhs.joined() == rhs.joined()
    }

    private static func trimmed(_ value: String) -> String {
        let digits = value.drop { $0 == "0" }
        return digits.isEmpty ? "0" : String(digits)
    }

    private static func parts(_ value: String) -> [String] {
        value.split { !$0.isNumber }.map(String.init)
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func replacing(_ pattern: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " \u{2022} "
        )
    }

    private static func invalid(
        _ reason: RefineProtectedLiteralViolationReason, _ literalClass: RefineProtectedLiteralClass
    ) -> RefineProtectedLiteralValidationOutcome {
        .invalid(RefineProtectedLiteralViolation(reason: reason, literalClass: literalClass))
    }
}
