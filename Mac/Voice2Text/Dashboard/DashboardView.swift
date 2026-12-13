import Charts
import SwiftData
import SwiftUI

/// Speaking speed, totals and a WPM trend.
struct DashboardView: View {
    @Query(sort: \DictationRecord.date) private var records: [DictationRecord]
    @State private var splitBySource = false

    private var stats: DashboardStats {
        DashboardStats(samples: records.map {
            DictationSample(date: $0.date, words: $0.words, durationSec: $0.durationSec,
                            source: DictationSource(rawValue: $0.source) ?? .mac)
        })
    }

    var body: some View {
        let stats = stats
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if records.isEmpty {
                    ContentUnavailableView("No data yet", systemImage: "chart.xyaxis.line",
                                           description: Text("Your speaking stats appear after your first dictation."))
                } else {
                    speedSection(stats)
                    totalsSection(stats)
                    trendSection(stats)
                    sourceSection(stats)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func speedSection(_ stats: DashboardStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Speaking speed").font(.headline)
            HStack(spacing: 12) {
                StatTile(title: "Average", value: wpm(stats.allTime), unit: "wpm")
                StatTile(title: "Last 7 days", value: wpm(stats.last7Days), unit: "wpm")
                StatTile(title: "Last 30 days", value: wpm(stats.last30Days), unit: "wpm")
            }
        }
    }

    private func totalsSection(_ stats: DashboardStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Totals").font(.headline)
            HStack(spacing: 12) {
                StatTile(title: "Words", value: stats.allTime.words.formatted(), unit: nil)
                StatTile(title: "Dictations", value: stats.allTime.dictations.formatted(), unit: nil)
                StatTile(title: "Speaking time", value: duration(stats.allTime.durationSec), unit: nil)
            }
        }
    }

    private func trendSection(_ stats: DashboardStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("WPM per day").font(.headline)
                Spacer()
                Toggle("Split by source", isOn: $splitBySource)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            Chart(splitBySource ? stats.dailyBySource : stats.daily) { point in
                LineMark(x: .value("Day", point.day, unit: .day), y: .value("WPM", point.wpm))
                    .foregroundStyle(by: .value("Source", point.source?.label ?? "All"))
                PointMark(x: .value("Day", point.day, unit: .day), y: .value("WPM", point.wpm))
                    .foregroundStyle(by: .value("Source", point.source?.label ?? "All"))
            }
            .chartYAxisLabel("words / min")
            .frame(height: 220)
        }
    }

    private func sourceSection(_ stats: DashboardStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("By source").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    Text("Source"); Text("Dictations"); Text("Words"); Text("Time"); Text("WPM")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                ForEach(DictationSource.allCases, id: \.self) { source in
                    let summary = stats.bySource[source] ?? .init()
                    GridRow {
                        Label(source.label, systemImage: source.symbol)
                        Text(summary.dictations.formatted())
                        Text(summary.words.formatted())
                        Text(duration(summary.durationSec))
                        Text(wpm(summary))
                    }
                }
            }
        }
    }

    private func wpm(_ summary: DashboardStats.Summary) -> String {
        summary.durationSec > 0 ? String(Int(summary.wpm.rounded())) : "–"
    }

    private func duration(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.title.weight(.semibold)).monospacedDigit()
                if let unit { Text(unit).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}
