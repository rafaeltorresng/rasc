import CoreML
import FluidAudio
import Foundation
import MeetingProbeCore

/// Strictly offline wrapper around FluidAudio's Silero `VadManager`.
/// Only loads from a local `.mlmodelc` directory; NEVER calls `DownloadUtils`.
actor SileroVadEstimator: AsyncSpeechActivityEstimator {
    private let manager: VadManager
    private var state: VadStreamState

    static func loadLocal(from directoryPath: String) async throws -> SileroVadEstimator {
        let baseURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        let directURL = baseURL.appendingPathComponent(ModelNames.VAD.sileroVadFile)
        let nestedURL = baseURL.appendingPathComponent("Models").appendingPathComponent(ModelNames.VAD.sileroVadFile)
        let modelURL: URL
        if FileManager.default.fileExists(atPath: directURL.path) {
            modelURL = directURL
        } else if FileManager.default.fileExists(atPath: nestedURL.path) {
            modelURL = nestedURL
        } else if baseURL.lastPathComponent == ModelNames.VAD.sileroVadFile,
                  FileManager.default.fileExists(atPath: baseURL.path) {
            modelURL = baseURL
        } else {
            throw NSError(
                domain: "MeetingProbe.SileroVAD",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing local \(ModelNames.VAD.sileroVadFile) at \(directoryPath). Refusing to download."]
            )
        }

        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let model = try await MLModel.load(contentsOf: modelURL, configuration: config)
        let manager = VadManager(config: .default, vadModel: model)
        return await SileroVadEstimator(manager: manager)
    }

    private init(manager: VadManager) async {
        self.manager = manager
        self.state = await manager.makeStreamState()
    }

    func speechProbability(for chunk: [Float]) async -> Float {
        do {
            let result = try await manager.processStreamingChunk(chunk, state: state)
            state = result.state
            return result.probability
        } catch {
            return 0
        }
    }
}
