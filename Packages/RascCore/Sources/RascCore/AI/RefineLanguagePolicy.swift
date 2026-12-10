import Foundation

public enum RefineLanguagePolicy: Equatable, Sendable {
    case matchNote
    case fixed(Locale)

    static public let productionDefault: RefineLanguagePolicy = .matchNote
}
