import Foundation

/// Eval-oriented trace of language resolution and validation. Fixture data only.
public struct RefinementLanguageTrace: Equatable, Sendable, Codable {
    public let resolvedLabel: String
    public let resolvedLocale: String
    public let resolverConfidence: String
    public let resolverReason: String
    public let rawDecision: RefinementDecision
    public let rawText: String
    public let validatorEvaluated: Bool
    public let validatorRejected: Bool
    public let decisionReason: String
    public let legacyResolvedLabel: String?
    public let legacyResolvedLocale: String?
    public let legacyResolverConfidence: String?
    public let legacyResolverReason: String?
    public let legacyUsedSystemFallback: Bool?
    public let markerAssessmentLabel: String?
    public let independentAssessmentLabel: String?
    public let independentAssessmentConfidence: String?
    public let validatorDecisionReason: String?
    public let unresolvedGuardEvaluated: Bool?
    public let unresolvedGuardRejected: Bool?
    public let sourceEvidenceLabel: String?
    public let sourceEvidenceStrong: Bool?
    public let unresolvedGuardDecisionReason: String?
    public let unresolvedGuardOutputAssessmentLabel: String?
    public let unresolvedGuardOutputAssessmentConfidence: String?

    public init(
        resolvedLabel: String,
        resolvedLocale: String,
        resolverConfidence: String,
        resolverReason: String,
        rawDecision: RefinementDecision,
        rawText: String,
        validatorEvaluated: Bool,
        validatorRejected: Bool,
        decisionReason: String,
        legacyResolvedLabel: String? = nil,
        legacyResolvedLocale: String? = nil,
        legacyResolverConfidence: String? = nil,
        legacyResolverReason: String? = nil,
        legacyUsedSystemFallback: Bool? = nil,
        markerAssessmentLabel: String? = nil,
        independentAssessmentLabel: String? = nil,
        independentAssessmentConfidence: String? = nil,
        validatorDecisionReason: String? = nil,
        unresolvedGuardEvaluated: Bool? = nil,
        unresolvedGuardRejected: Bool? = nil,
        sourceEvidenceLabel: String? = nil,
        sourceEvidenceStrong: Bool? = nil,
        unresolvedGuardDecisionReason: String? = nil,
        unresolvedGuardOutputAssessmentLabel: String? = nil,
        unresolvedGuardOutputAssessmentConfidence: String? = nil
    ) {
        self.resolvedLabel = resolvedLabel
        self.resolvedLocale = resolvedLocale
        self.resolverConfidence = resolverConfidence
        self.resolverReason = resolverReason
        self.rawDecision = rawDecision
        self.rawText = rawText
        self.validatorEvaluated = validatorEvaluated
        self.validatorRejected = validatorRejected
        self.decisionReason = decisionReason
        self.legacyResolvedLabel = legacyResolvedLabel
        self.legacyResolvedLocale = legacyResolvedLocale
        self.legacyResolverConfidence = legacyResolverConfidence
        self.legacyResolverReason = legacyResolverReason
        self.legacyUsedSystemFallback = legacyUsedSystemFallback
        self.markerAssessmentLabel = markerAssessmentLabel
        self.independentAssessmentLabel = independentAssessmentLabel
        self.independentAssessmentConfidence = independentAssessmentConfidence
        self.validatorDecisionReason = validatorDecisionReason
        self.unresolvedGuardEvaluated = unresolvedGuardEvaluated
        self.unresolvedGuardRejected = unresolvedGuardRejected
        self.sourceEvidenceLabel = sourceEvidenceLabel
        self.sourceEvidenceStrong = sourceEvidenceStrong
        self.unresolvedGuardDecisionReason = unresolvedGuardDecisionReason
        self.unresolvedGuardOutputAssessmentLabel = unresolvedGuardOutputAssessmentLabel
        self.unresolvedGuardOutputAssessmentConfidence = unresolvedGuardOutputAssessmentConfidence
    }
}
