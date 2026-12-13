import Foundation

/// `GET /v1/status`
struct MacStatus: Codable, Equatable, Sendable {
    let name: String
    let apiVersion: Int
    let model: String?
    let ready: Bool
}

/// One entry of `GET /v1/apps`.
struct MacApp: Codable, Hashable, Identifiable, Sendable {
    let bundleId: String
    let name: String

    var id: String { bundleId }
}

/// `GET /v1/apps`
struct AppsResponse: Codable, Equatable, Sendable {
    let apps: [MacApp]
    let lastUsedBundleId: String?
}

/// 200 body of `POST /v1/dictations`.
struct DictationResult: Codable, Equatable, Sendable {
    let id: String
    let text: String
    let words: Int
    let durationSec: Double
    let wpm: Double
    let pasted: Bool
    let targetApp: String?

    /// "Pasted into Slack ✓" or "Copied to clipboard".
    var statusLine: String {
        guard pasted else { return "Copied to clipboard" }
        if let targetApp, !targetApp.isEmpty { return "Pasted into \(targetApp) ✓" }
        return "Pasted ✓"
    }

    /// "165 WPM"
    var wpmLine: String { "\(Int(wpm.rounded())) WPM" }
}

/// Body of every non-2xx response: `{"error": "<code>", "message": "<text>"}`.
struct APIErrorBody: Codable, Equatable, Sendable {
    let error: String
    let message: String?
}

/// Where the transcript should be pasted. `.frontmost` sends no `target`.
enum TargetChoice: Codable, Hashable, Sendable {
    case frontmost
    case app(MacApp)

    var bundleId: String? {
        if case .app(let app) = self { return app.bundleId }
        return nil
    }

    var displayName: String {
        switch self {
        case .frontmost: return "Frontmost app"
        case .app(let app): return app.name
        }
    }
}
