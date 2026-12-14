import Foundation

/// One model in the catalog (bundled models.json, refreshed from `ModelCatalog.remoteURL`).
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
    /// Full description of supported languages (shown on hover).
    var languages: String
    /// Short label for the table: "English" or "Multilingual".
    var languageLabel: String?
    var description: String
    /// Who made the model ("NVIDIA", "OpenAI", …), for the row icon.
    var vendor: String?
    /// 1–5, from published benchmarks (see `ratingsSource`).
    var accuracy: Double?
    var speed: Double?
    var ratingsSource: String?
    /// "Recommended", "Beta", …
    var badge: String?
    /// Hugging Face repo the files come from, and the sub-folder for repos holding several models.
    /// Used to check for updates.
    var hfRepo: String?
    var hfPath: String?
    var source: String?

    var sizeText: String {
        guard let sizeMB else { return "Built in" }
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

    /// The live catalog. The app falls back to its cached copy, then the bundled one, when this
    /// can't be fetched (offline, or the repo is private).
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/djumanji/Voice2Text/main/Mac/Voice2Text/Models/models.json")!

    private static var cacheURL: URL {
        URL.applicationSupportDirectory.appending(path: "Voice2Text/catalog-cache.json")
    }

    /// Cached remote catalog if there is one, else the copy bundled with the app.
    static func loadLocal(from bundle: Bundle = .main) -> [CatalogModel] {
        // A cache older than this build's own catalog is stale (the app was updated since).
        let bundled = bundle.url(forResource: "models", withExtension: "json")
        if let data = try? Data(contentsOf: cacheURL),
           modificationDate(cacheURL) ?? .distantPast > bundled.flatMap(modificationDate) ?? .distantPast {
            let cached = decode(data)
            if !cached.isEmpty { return cached }
        }
        return loadBundled(from: bundle)
    }

    private static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    static func loadBundled(from bundle: Bundle = .main) -> [CatalogModel] {
        guard let url = bundle.url(forResource: "models", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decode(data)
    }

    /// Downloads the live catalog and caches it. Returns nil if it can't be fetched or is empty.
    static func fetchRemote() async -> [CatalogModel]? {
        var request = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Voice2Text", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let models = decode(data)
        guard !models.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
        return models
    }

    /// Entries this version of the app can't run (unknown engine, missing fields) are skipped, not fatal.
    static func decode(_ data: Data) -> [CatalogModel] {
        let entries = (try? JSONDecoder().decode([Failable<CatalogModel>].self, from: data)) ?? []
        return entries.compactMap(\.value)
    }
}

nonisolated private struct Failable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}
