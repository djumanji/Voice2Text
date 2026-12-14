import Foundation

/// JSON bodies from docs/API.md. Optional fields are always written (as null when empty).

nonisolated struct StatusResponse: Codable, Sendable, Equatable {
    var name: String
    var apiVersion: Int = 2
    var model: String?
    var ready: Bool
    var features: [String] = ["streaming", "voiceRouting", "deliver", "replies"]

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(apiVersion, forKey: .apiVersion)
        try c.encode(model, forKey: .model)
        try c.encode(ready, forKey: .ready)
        try c.encode(features, forKey: .features)
    }
}

nonisolated struct AppInfo: Codable, Sendable, Equatable, Hashable {
    var bundleId: String
    var name: String
}

nonisolated struct AppsResponse: Codable, Sendable, Equatable {
    var apps: [AppInfo]
    var lastUsedBundleId: String?

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(apps, forKey: .apps)
        try c.encode(lastUsedBundleId, forKey: .lastUsedBundleId)
    }
}

nonisolated struct DictationResponse: Codable, Sendable, Equatable {
    var id: String
    var text: String
    var words: Int
    var durationSec: Double
    var wpm: Double
    var pasted: Bool
    var targetApp: String?
    /// "voice" | "target" | "frontmost" | "none"
    var routedBy: String = "none"

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(words, forKey: .words)
        try c.encode(durationSec, forKey: .durationSec)
        try c.encode(wpm, forKey: .wpm)
        try c.encode(pasted, forKey: .pasted)
        try c.encode(targetApp, forKey: .targetApp)
        try c.encode(routedBy, forKey: .routedBy)
    }
}

nonisolated enum DeliverMode: String, Sendable, Equatable { case paste, history }

nonisolated struct SessionCreateRequest: Codable, Sendable, Equatable {
    var target: String?
    var sampleRate: Int?
    var format: String?
}

nonisolated struct SessionCreatedResponse: Codable, Sendable, Equatable {
    var sessionId: String
}

nonisolated struct AudioAckResponse: Codable, Sendable, Equatable {
    var received: Int
    var partial: String
    var audioSec: Double
}

nonisolated struct SessionFinishRequest: Codable, Sendable, Equatable {
    var target: String?
    var deliver: String?
}

/// A dictation request received from the watch.
nonisolated struct DictationUpload: Sendable {
    var audio: Data
    var contentType: String?
    var durationSec: Double?
    var targetBundleId: String?
    var deliver: DeliverMode = .paste
    var recordedAt: Date?
}

/// `{}`
nonisolated struct EmptyBody: Codable, Sendable, Equatable {}
