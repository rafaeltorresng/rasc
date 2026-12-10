import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device cleanup for Dictate Polish. One fresh session per transcript, no network, no cloud fallback.
public enum DictatePolishOnDevice {
    static public func client() -> DictatePolishClient {
        DictatePolishClient(
            isAvailable: {
                #if canImport(FoundationModels)
                if #available(macOS 26.0, iOS 26.0, *) {
                    return modelIsAvailable()
                }
                #endif
                return false
            },
            cleanup: { text in
                #if canImport(FoundationModels)
                if #available(macOS 26.0, iOS 26.0, *) {
                    return try await cleanup(text)
                }
                #endif
                throw DictatePolishError.unavailable
            }
        )
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, iOS 26.0, *)
    private static func modelIsAvailable() -> Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    @available(macOS 26.0, iOS 26.0, *)
    private static func cleanup(_ text: String) async throws -> String {
        guard modelIsAvailable() else { throw DictatePolishError.unavailable }
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: text)
        return response.content
    }

    private static let instructions = """
        You clean up a dictation transcript. Remove only immediate repetitions and self-corrections. \
        Format an obvious spoken list when the wording is already a list. \
        Keep every name, number, date, weekday, and technical identifier exactly. \
        Keep hedges such as maybe, talvez, and I think. \
        Do not add information, do not translate, and do not change meaning. \
        Reply with the transcript only.
        """
    #endif
}
