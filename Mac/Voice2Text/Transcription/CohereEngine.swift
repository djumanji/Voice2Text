import FluidAudio
import Foundation

/// Cohere Transcribe 2.0 Nano (open weights, Apache-2.0) on Core ML via FluidAudio's CoherePipeline.
nonisolated final class CohereEngine: TranscriptionEngine {
    private let models: CoherePipeline.LoadedModels
    private let pipeline = CoherePipeline()

    init(models: CoherePipeline.LoadedModels) {
        self.models = models
    }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        // language: nil lets 2.0 detect the language; .clean drops fillers like "um".
        let result = try await pipeline.transcribeLong(
            audio: samples, models: models, language: nil, transcriptMode: .clean)
        return result.text
    }
}

nonisolated struct CohereBackend: ModelBackend {
    let model: CohereAsrConfig.Model = .transcribe2Nano

    private var downloadRoot: URL { ModelPaths.fluidAudio }
    private var repoRoot: URL {
        downloadRoot.appendingPathComponent(model.repo.folderName.components(separatedBy: "/")[0], isDirectory: true)
    }

    var canDelete: Bool { true }

    /// The folder that holds vocab.json and the encoder/decoder bundles.
    private func modelDirectory() -> URL? {
        guard let dir = ModelPaths.directory(containing: "vocab.json", under: repoRoot) else { return nil }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let hasEncoder = files.contains { $0.hasPrefix("cohere_encoder") && $0.hasSuffix(".mlmodelc") }
        let hasDecoder = files.contains { $0.hasPrefix("cohere_decoder") && $0.hasSuffix(".mlmodelc") }
        return hasEncoder && hasDecoder ? dir : nil
    }

    func isInstalled() async -> Bool {
        modelDirectory() != nil
    }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: downloadRoot, withIntermediateDirectories: true)
        try await ModelHub.download(model.repo, to: downloadRoot) { update in
            progress(update.fractionCompleted)
        }
    }

    func delete() async throws {
        if FileManager.default.fileExists(atPath: repoRoot.path) {
            try FileManager.default.removeItem(at: repoRoot)
        }
    }

    func loadEngine() async throws -> any TranscriptionEngine {
        guard let dir = modelDirectory() else { throw TranscriptionError.modelMissing("Cohere Transcribe") }
        let models = try await CoherePipeline.loadModels(
            encoderDir: dir, decoderDir: dir, vocabDir: dir, model: model, wordTimestamps: false)
        return CohereEngine(models: models)
    }
}
