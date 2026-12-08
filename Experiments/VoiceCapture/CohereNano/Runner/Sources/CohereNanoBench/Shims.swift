import Foundation
import OSLog

/// Minimal compatibility shims so upstream FluidAudio CoherePipeline runs standalone.
public struct AppLogger: Sendable {
    private let logger: Logger

    public init(category: String) {
        self.logger = Logger(subsystem: "app.rasc.CohereNanoBench", category: category)
    }

    public func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    public func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
    }

    public func warning(_ message: String) {
        logger.warning("\(message, privacy: .public)")
    }

    public func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }
}

public enum Repo: String, Sendable {
    case cohereTranscribeCoreml = "FluidInference/cohere-transcribe-03-2026-coreml"
    case cohereTranscribe2NanoCoreml = "FluidInference/cohere-transcribe-2.0-nano-coreml"
    case cohereTranscribe2Coreml = "FluidInference/cohere-transcribe-2.0-coreml"
}

public enum ModelNames {
    public enum CohereTranscribe {
        public static let encoderCompiledFile = "cohere_encoder.mlmodelc"
        public static let decoderCacheExternalCompiledFile = "cohere_decoder_cache_external.mlmodelc"
        public static let decoderCacheExternalV2CompiledFile = "cohere_decoder_cache_external_v2.mlmodelc"
        public static let decoderCacheExternalV3CompiledFile = "cohere_decoder_cache_external_v3.mlmodelc"
    }
}
