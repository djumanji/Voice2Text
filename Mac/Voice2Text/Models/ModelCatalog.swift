import Foundation

/// One entry of the bundled models.json.
nonisolated struct CatalogModel: Codable, Identifiable, Sendable, Hashable {
    enum Engine: String, Codable, Sendable {
        case parakeet
        case cohere
        case whisperkit
        case apple

        var displayName: String {
            switch self {
            case .parakeet: "FluidAudio"
            case .cohere: "FluidAudio"
            case .whisperkit: "WhisperKit"
            case .apple: "Apple"
            }
        }
    }

    var id: String
    var name: String
    var engine: Engine
    var variant: String?
    var sizeMB: Int?
    var languages: String
    var description: String
    var source: String?

    var sizeText: String {
        guard let sizeMB else { return "Managed by macOS" }
        return sizeMB >= 1000 ? String(format: "%.1f GB", Double(sizeMB) / 1000) : "\(sizeMB) MB"
    }

    func makeBackend() -> any ModelBackend {
        switch engine {
        case .parakeet: ParakeetBackend(variant: variant)
        case .cohere: CohereBackend()
        case .whisperkit: WhisperKitBackend(variant: variant ?? "openai_whisper-base")
        case .apple: AppleSpeechBackend()
        }
    }
}

nonisolated enum ModelCatalog {
    static let defaultModelId = "parakeet-tdt-0.6b-v3"

    static func load(from bundle: Bundle = .main) -> [CatalogModel] {
        guard let url = bundle.url(forResource: "models", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decode(data)
    }

    static func decode(_ data: Data) -> [CatalogModel] {
        (try? JSONDecoder().decode([CatalogModel].self, from: data)) ?? []
    }
}
