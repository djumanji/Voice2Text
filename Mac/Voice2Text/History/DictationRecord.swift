import Foundation
import SwiftData

/// One saved dictation.
@Model
final class DictationRecord {
    @Attribute(.unique) var id: UUID
    var date: Date
    var text: String
    var words: Int
    var durationSec: Double
    var wpm: Double
    /// "mac" or "watch".
    var source: String
    var targetAppName: String?
    var targetBundleId: String?
    var modelId: String
    /// What was said, when `text` is a rewritten version (Styles). Nil when not rewritten.
    var originalText: String?
    /// The style `text` was rewritten in (TextStyle raw value), or nil.
    var style: String?

    init(id: UUID = UUID(), date: Date = .now, text: String, words: Int, durationSec: Double, wpm: Double,
         source: DictationSource, targetAppName: String?, targetBundleId: String?, modelId: String) {
        self.id = id
        self.date = date
        self.text = text
        self.words = words
        self.durationSec = durationSec
        self.wpm = wpm
        self.source = source.rawValue
        self.targetAppName = targetAppName
        self.targetBundleId = targetBundleId
        self.modelId = modelId
    }
}

nonisolated enum DictationSource: String, Codable, Sendable, CaseIterable {
    case mac
    case watch

    var label: String {
        switch self {
        case .mac: "Mac"
        case .watch: "Watch"
        }
    }

    var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .watch: "applewatch"
        }
    }
}
