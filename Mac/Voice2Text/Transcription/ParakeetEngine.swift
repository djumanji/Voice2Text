import FluidAudio
import Foundation

/// NVIDIA Parakeet TDT (v2 English / v3 multilingual) on Core ML via FluidAudio.
nonisolated final class ParakeetEngine: TranscriptionEngine {
    private let manager: AsrManager

    init(manager: AsrManager) {
        self.manager = manager
    }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        let audio = ModelPaths.padded(samples, minimumSeconds: 1.5, sampleRate: sampleRate)
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(audio, decoderState: &state).text
    }
}

nonisolated struct ParakeetBackend: ModelBackend {
    let version: AsrModelVersion
    let repo: Repo

    init(variant: String?) {
        if variant == "v2" {
            version = .v2
            repo = .parakeetV2
        } else {
            version = .v3
            repo = .parakeetV3
        }
    }

    /// AsrModels keeps the repo folder next to the directory it's given, so pass the repo folder itself.
    private var directory: URL { ModelPaths.fluidAudio.appendingPathComponent(repo.folderName, isDirectory: true) }

    var canDelete: Bool { true }

    func isInstalled() async -> Bool {
        AsrModels.modelsExist(at: directory, version: version)
    }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: ModelPaths.fluidAudio, withIntermediateDirectories: true)
        try await AsrModels.download(to: directory, version: version) { update in
            progress(update.fractionCompleted)
        }
    }

    func delete() async throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func loadEngine() async throws -> any TranscriptionEngine {
        let models = try await AsrModels.load(from: directory, version: version)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        return ParakeetEngine(manager: manager)
    }
}
