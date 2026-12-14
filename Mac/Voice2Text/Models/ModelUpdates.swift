import Foundation

/// Asks Hugging Face when a model's files last changed, to offer updates.
///
/// Uses `GET /api/models/<repo>/tree/main?expand=true`, which returns each top-level entry with its
/// last commit date. For repos that hold many models (WhisperKit), only the model's own folder counts;
/// otherwise the newest non-documentation entry does (so README edits don't look like updates).
nonisolated enum ModelUpdates {
    struct TreeEntry: Decodable {
        struct Commit: Decodable { let date: Date }
        let path: String
        let lastCommit: Commit?
    }

    static func lastModified(repo: String, path: String?) async throws -> Date? {
        guard let url = URL(string: "https://huggingface.co/api/models/\(repo)/tree/main?expand=true") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Voice2Text", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try latestDate(in: data, path: path)
    }

    static func latestDate(in data: Data, path: String?) throws -> Date? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: string) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: string) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(string)"))
        }
        let entries = try decoder.decode([TreeEntry].self, from: data)
        if let path {
            return entries.first { $0.path == path }?.lastCommit?.date
        }
        let ignored: Set<String> = [".gitattributes", "README.md", "LICENSE", "LICENSE.md", "NOTICE"]
        return entries
            .filter { !ignored.contains($0.path) && !$0.path.hasSuffix(".md") && !$0.path.hasSuffix(".png") }
            .compactMap(\.lastCommit?.date)
            .max()
    }
}
