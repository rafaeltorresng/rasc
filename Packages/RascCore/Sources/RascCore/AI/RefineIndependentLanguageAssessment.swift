import Foundation
import NaturalLanguage

public enum RefineIndependentLanguageAssessmentConfidence: String, Codable, Sendable, Equatable {
    case high
    case medium
    case low
    case insufficient
    case requiresReview
}

public struct RefineIndependentLanguageAssessment: Equatable, Sendable {
    public var label: RefineLanguageLabel
    public var confidence: RefineIndependentLanguageAssessmentConfidence
    public var markerLabel: RefineLanguageLabel
    public var disagreesWithMarkers: Bool
}

public enum RefineIndependentLanguageAssessor {
    static public let minimumNaturalLanguageCharacterCount = 12

    static public func assess(text: String) -> RefineIndependentLanguageAssessment {
        let markerLabel = boundaryAwareMarkerLabel(in: text)

        if let naturalLanguage = assessWithNaturalLanguage(text) {
            return RefineIndependentLanguageAssessment(
                label: naturalLanguage.label,
                confidence: naturalLanguage.confidence,
                markerLabel: markerLabel,
                disagreesWithMarkers: markerLabel != naturalLanguage.label
                    && markerLabel != .mixed
                    && naturalLanguage.label != .mixed
            )
        }

        if text.count < minimumNaturalLanguageCharacterCount {
            return RefineIndependentLanguageAssessment(
                label: markerLabel,
                confidence: .requiresReview,
                markerLabel: markerLabel,
                disagreesWithMarkers: false
            )
        }

        return RefineIndependentLanguageAssessment(
            label: markerLabel,
            confidence: markerLabel == .ambiguous ? .low : .medium,
            markerLabel: markerLabel,
            disagreesWithMarkers: false
        )
    }

    private static func boundaryAwareMarkerLabel(in text: String) -> RefineLanguageLabel {
        if text.count <= 3 {
            return .ambiguous
        }
        let sorted = RefineLanguageDetection.markerScores(in: text, boundaryAware: true)
            .sorted { $0.score > $1.score }
        let top = sorted[0]
        let second = sorted[1]
        if top.score == 0 && second.score == 0 {
            return .ambiguous
        }
        if top.score > 0 && second.score > 0 && abs(top.score - second.score) <= 1 {
            return .mixed
        }
        return top.label
    }

    private static func assessWithNaturalLanguage(
        _ text: String
    ) -> (label: RefineLanguageLabel, confidence: RefineIndependentLanguageAssessmentConfidence)? {
        guard text.count >= minimumNaturalLanguageCharacterCount else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage else { return nil }

        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        let mapped = mapNaturalLanguage(dominant)
        let topScore = hypotheses[dominant] ?? 0
        let confidence: RefineIndependentLanguageAssessmentConfidence = if topScore >= 0.75 {
            .high
        } else if topScore >= 0.45 {
            .medium
        } else {
            .low
        }

        return (mapped, confidence)
    }

    private static func mapNaturalLanguage(_ language: NLLanguage) -> RefineLanguageLabel {
        switch language {
        case .portuguese: .portuguese
        case .english: .english
        case .spanish: .spanish
        default: .unknown
        }
    }
}
