import Foundation

/// The numbers needed from a dictation; decoupled from SwiftData for testing.
nonisolated struct DictationSample: Sendable {
    var date: Date
    var words: Int
    var durationSec: Double
    var source: DictationSource
}

/// Speaking-speed statistics. WPM over a period = total words / total speaking minutes,
/// so long dictations weigh more than one-word ones.
nonisolated struct DashboardStats: Sendable {
    struct Summary: Sendable, Equatable {
        var dictations = 0
        var words = 0
        var durationSec: Double = 0
        var wpm: Double { TextStats.wpm(words: words, durationSec: durationSec) }
    }

    struct DayPoint: Identifiable, Sendable, Equatable {
        var day: Date
        var source: DictationSource?
        var wpm: Double
        var words: Int
        var id: String { "\(day.timeIntervalSince1970)-\(source?.rawValue ?? "all")" }
    }

    var allTime = Summary()
    var last7Days = Summary()
    var last30Days = Summary()
    var bySource: [DictationSource: Summary] = [:]
    /// One point per day with dictations (all sources).
    var daily: [DayPoint] = []
    /// One point per day and source.
    var dailyBySource: [DayPoint] = []

    init(samples: [DictationSample], now: Date = .now, calendar: Calendar = .current) {
        let start7 = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let start30 = calendar.date(byAdding: .day, value: -30, to: now) ?? now
        var perDay: [Date: Summary] = [:]
        var perDaySource: [DictationSource: [Date: Summary]] = [:]

        for sample in samples {
            Self.add(sample, to: &allTime)
            if sample.date >= start7 { Self.add(sample, to: &last7Days) }
            if sample.date >= start30 { Self.add(sample, to: &last30Days) }
            Self.add(sample, to: &bySource[sample.source, default: Summary()])
            let day = calendar.startOfDay(for: sample.date)
            Self.add(sample, to: &perDay[day, default: Summary()])
            Self.add(sample, to: &perDaySource[sample.source, default: [:]][day, default: Summary()])
        }

        daily = perDay.map { DayPoint(day: $0.key, source: nil, wpm: $0.value.wpm, words: $0.value.words) }
            .sorted { $0.day < $1.day }
        dailyBySource = perDaySource.flatMap { source, days in
            days.map { DayPoint(day: $0.key, source: source, wpm: $0.value.wpm, words: $0.value.words) }
        }
        .sorted { ($0.day, $0.source?.rawValue ?? "") < ($1.day, $1.source?.rawValue ?? "") }
    }

    private static func add(_ sample: DictationSample, to summary: inout Summary) {
        summary.dictations += 1
        summary.words += sample.words
        summary.durationSec += sample.durationSec
    }
}
