import Foundation

/// A loaded speech-to-text model.
nonisolated protocol TranscriptionEngine: Sendable {
    /// `samples` are mono Float32 at `sampleRate` (always 16 kHz in this app).
    func transcribe(samples: [Float], sampleRate: Double) async throws -> String
}

/// Installs, removes and loads one catalog model with its library's own download mechanism.
nonisolated protocol ModelBackend: Sendable {
    /// False for system-managed models (Apple Speech).
    var canDelete: Bool { get }
    func isInstalled() async -> Bool
    func install(progress: @escaping @Sendable (Double) -> Void) async throws
    func delete() async throws
    func loadEngine() async throws -> any TranscriptionEngine
}

nonisolated enum TranscriptionError: LocalizedError {
    case modelMissing(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .modelMissing(let name): "\(name) is not installed."
        case .unsupported(let reason): reason
        }
    }
}

/// Where downloaded models live: ~/Library/Application Support/Voice2Text/Models.
nonisolated enum ModelPaths {
    static var root: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("Voice2Text", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    static var fluidAudio: URL { root.appendingPathComponent("FluidAudio", isDirectory: true) }
    static var whisperKit: URL { root.appendingPathComponent("WhisperKit", isDirectory: true) }

    /// Pads very short clips with silence; some models reject clips under ~1 s.
    static func padded(_ samples: [Float], minimumSeconds: Double, sampleRate: Double) -> [Float] {
        let minimum = Int(minimumSeconds * sampleRate)
        guard samples.count < minimum else { return samples }
        return samples + [Float](repeating: 0, count: minimum - samples.count)
    }

    /// Finds the first directory under `root` (inclusive) that contains `marker`.
    static func directory(containing marker: String, under root: URL) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent(marker).path) { return root }
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in enumerator {
            if url.pathExtension == "mlmodelc" { enumerator.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
               fm.fileExists(atPath: url.appendingPathComponent(marker).path) {
                return url
            }
        }
        return nil
    }
}
