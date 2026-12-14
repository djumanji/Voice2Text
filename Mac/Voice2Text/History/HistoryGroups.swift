import Foundation

/// Plain value copy of the fields of a `DictationRecord` that grouping needs.
nonisolated struct RecordSummary: Sendable, Equatable {
    var date: Date
    var words: Int
    var durationSec: Double
    var appName: String?
    var bundleId: String?
}

/// All dictations that went to one app (or to no app).
nonisolated struct AppGroup: Identifiable, Sendable, Equatable {
    /// Bundle id, else the app name, else `HistoryGroups.noAppKey`.
    let key: String
    var name: String
    var bundleId: String?
    var count: Int
    var words: Int
    var durationSec: Double
    var lastDate: Date

    var id: String { key }
    var isNoApp: Bool { key == HistoryGroups.noAppKey }

    /// Speaking pace: words per minute of speaking time (not a mean of per-record values).
    var averageWPM: Double { HistoryGroups.wpm(words: words, durationSec: durationSec) }
}

nonisolated enum HistoryGroups {
    static let noAppKey = "__none__"
    static let noAppName = "No app (copied)"

    static func key(appName: String?, bundleId: String?) -> String {
        if let bundleId, !bundleId.isEmpty { return bundleId }
        if let appName, !appName.isEmpty { return appName }
        return noAppKey
    }

    static func wpm(words: Int, durationSec: Double) -> Double {
        durationSec > 0 ? Double(words) / (durationSec / 60) : 0
    }

    /// One group per app, most recently used first.
    static func make(from records: [RecordSummary]) -> [AppGroup] {
        var groups: [String: AppGroup] = [:]
        var nameDate: [String: Date] = [:]
        for r in records {
            let k = key(appName: r.appName, bundleId: r.bundleId)
            var g = groups[k] ?? AppGroup(
                key: k, name: k == noAppKey ? noAppName : (r.appName ?? k), bundleId: r.bundleId,
                count: 0, words: 0, durationSec: 0, lastDate: r.date)
            g.count += 1
            g.words += r.words
            g.durationSec += r.durationSec
            if r.date >= g.lastDate { g.lastDate = r.date }
            // Name follows the newest record that has one.
            if k != noAppKey, let n = r.appName, !n.isEmpty, r.date >= (nameDate[k] ?? .distantPast) {
                g.name = n
                nameDate[k] = r.date
            }
            if g.bundleId == nil { g.bundleId = r.bundleId }
            groups[k] = g
        }
        return groups.values.sorted {
            $0.lastDate != $1.lastDate ? $0.lastDate > $1.lastDate : $0.name < $1.name
        }
    }

    /// Totals across every record, shown for "All apps".
    static func total(of records: [RecordSummary]) -> AppGroup {
        AppGroup(key: "__all__", name: "All apps", bundleId: nil,
                 count: records.count, words: records.reduce(0) { $0 + $1.words },
                 durationSec: records.reduce(0) { $0 + $1.durationSec },
                 lastDate: records.map(\.date).max() ?? .distantPast)
    }
}

extension DictationRecord {
    var summary: RecordSummary {
        RecordSummary(date: date, words: words, durationSec: durationSec,
                      appName: targetAppName, bundleId: targetBundleId)
    }
}
