import Foundation
import Testing
@testable import Voice2Text

struct DashboardStatsTests {
    @Test func aggregatesBySpeakingTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        let samples = [
            DictationSample(date: now.addingTimeInterval(-1 * day), words: 150, durationSec: 60, source: .mac),
            DictationSample(date: now.addingTimeInterval(-2 * day), words: 50, durationSec: 30, source: .watch),
            DictationSample(date: now.addingTimeInterval(-20 * day), words: 100, durationSec: 60, source: .mac),
            DictationSample(date: now.addingTimeInterval(-60 * day), words: 10, durationSec: 30, source: .watch),
        ]
        let stats = DashboardStats(samples: samples, now: now)
        #expect(stats.allTime.dictations == 4)
        #expect(stats.allTime.words == 310)
        #expect(stats.allTime.durationSec == 180)
        #expect(abs(stats.allTime.wpm - 310.0 / 3.0) < 1e-9)
        #expect(stats.last7Days.words == 200)
        #expect(abs(stats.last7Days.wpm - 200.0 / 1.5) < 1e-9)
        #expect(stats.last30Days.dictations == 3)
        #expect(stats.bySource[.mac]?.words == 250)
        #expect(stats.bySource[.watch]?.dictations == 2)
        #expect(stats.daily.count == 4)
        #expect(stats.daily.first!.day < stats.daily.last!.day)
        #expect(stats.dailyBySource.count == 4)
    }

    @Test func emptyIsZero() {
        let stats = DashboardStats(samples: [])
        #expect(stats.allTime.wpm == 0)
        #expect(stats.daily.isEmpty)
    }
}
