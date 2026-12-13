import Foundation
@preconcurrency import WhisperKit

/// OpenAI Whisper on Core ML via WhisperKit.
nonisolated final class WhisperKitEngine: TranscriptionEngine, @unchecked Sendable {
    // WhisperKit isn't Sendable; calls are serialized by the app (one dictation at a time).
    private let kit: WhisperKit

    init(kit: WhisperKit) {
        self.kit = kit
    }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        let options = DecodingOptions(task: .transcribe, skipSpecialTokens: true, withoutTimestamps: true, chunkingStrategy: .vad)
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        return results.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct WhisperKitBackend: ModelBackend {
    /// Folder name in argmaxinc/whisperkit-coreml, e.g. "openai_whisper-small_216MB".
    let variant: String

    private static let repo = "argmaxinc/whisperkit-coreml"

    var canDelete: Bool { true }

    /// WhisperKit downloads to <downloadBase>/models/argmaxinc/whisperkit-coreml/<variant>; search rather than guess.
    private func variantFolder() -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: ModelPaths.whisperKit, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        for case let url as URL in enumerator {
            if url.pathExtension == "mlmodelc" { enumerator.skipDescendants(); continue }
            if url.lastPathComponent == variant { return url }
        }
        return nil
    }

    private func modelFolder() -> URL? {
        guard let folder = variantFolder() else { return nil }
        let required = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
        let fm = FileManager.default
        return required.allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent($0).path) } ? folder : nil
    }

    func isInstalled() async -> Bool {
        modelFolder() != nil
    }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: ModelPaths.whisperKit, withIntermediateDirectories: true)
        _ = try await WhisperKit.download(variant: variant, downloadBase: ModelPaths.whisperKit, from: Self.repo) { update in
            progress(update.fractionCompleted)
        }
    }

    func delete() async throws {
        if let folder = variantFolder() {
            try FileManager.default.removeItem(at: folder)
        }
    }

    func loadEngine() async throws -> any TranscriptionEngine {
        guard let folder = modelFolder() else { throw TranscriptionError.modelMissing(variant) }
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            tokenizerFolder: ModelPaths.whisperKit,
            verbose: false,
            prewarm: true,
            load: true,
            download: false)
        let kit = try await WhisperKit(config)
        return WhisperKitEngine(kit: kit)
    }
}
