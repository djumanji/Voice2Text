import Foundation
import Testing
@testable import Voice2Text

struct HistoryGroupsTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func rec(_ offset: TimeInterval, words: Int, sec: Double, app: String?, id: String?) -> RecordSummary {
        RecordSummary(date: t0.addingTimeInterval(offset), words: words, durationSec: sec, appName: app, bundleId: id)
    }

    @Test func emptyInput() {
        #expect(HistoryGroups.make(from: []).isEmpty)
        #expect(HistoryGroups.total(of: []).count == 0)
        #expect(HistoryGroups.total(of: []).averageWPM == 0)
    }

    @Test func nilTargetsGroupTogether() {
        let groups = HistoryGroups.make(from: [
            rec(0, words: 10, sec: 5, app: nil, id: nil),
            rec(10, words: 20, sec: 10, app: nil, id: nil),
        ])
        #expect(groups.count == 1)
        #expect(groups[0].isNoApp)
        #expect(groups[0].name == "No app (copied)")
        #expect(groups[0].count == 2)
    }

    @Test func sortedByMostRecentUse() {
        let groups = HistoryGroups.make(from: [
            rec(0, words: 1, sec: 1, app: "Notes", id: "com.apple.Notes"),
            rec(100, words: 1, sec: 1, app: "Mail", id: "com.apple.mail"),
            rec(200, words: 1, sec: 1, app: "Notes", id: "com.apple.Notes"),
            rec(50, words: 1, sec: 1, app: nil, id: nil),
        ])
        #expect(groups.map(\.name) == ["Notes", "Mail", "No app (copied)"])
        #expect(groups[0].count == 2)
        #expect(groups[0].lastDate == t0.addingTimeInterval(200))
    }

    @Test func averagesWeightByDuration() {
        let groups = HistoryGroups.make(from: [
            rec(0, words: 150, sec: 60, app: "A", id: "a"),
            rec(1, words: 50, sec: 60, app: "A", id: "a"),
        ])
        #expect(groups[0].words == 200)
        #expect(abs(groups[0].averageWPM - 100) < 1e-9)
        let total = HistoryGroups.total(of: [
            rec(0, words: 30, sec: 30, app: "A", id: "a"),
            rec(5, words: 0, sec: 0, app: nil, id: nil),
        ])
        #expect(total.count == 2)
        #expect(abs(total.averageWPM - 60) < 1e-9)
        #expect(HistoryGroups.wpm(words: 5, durationSec: 0) == 0)
    }

    @Test func keyFallsBackToNameThenNone() {
        #expect(HistoryGroups.key(appName: "X", bundleId: "b") == "b")
        #expect(HistoryGroups.key(appName: "X", bundleId: nil) == "X")
        #expect(HistoryGroups.key(appName: nil, bundleId: nil) == HistoryGroups.noAppKey)
    }
}
