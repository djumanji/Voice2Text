import AppKit
import SwiftData
import SwiftUI

/// Every saved dictation, newest first, grouped by the app it went to, with
/// search / copy / re-paste / delete.
struct HistoryView: View {
    @Environment(AppState.self) private var state
    @Query(sort: \DictationRecord.date, order: .reverse) private var records: [DictationRecord]
    @State private var search = ""
    /// Group key of the selected app; empty means "All apps".
    @AppStorage("historySelectedApp") private var selectedKey = ""

    private var groups: [AppGroup] { HistoryGroups.make(from: records.map(\.summary)) }

    var body: some View {
        if records.isEmpty {
            ContentUnavailableView(
                "No dictations yet", systemImage: "waveform",
                description: Text("Press the hotkey or use your Apple Watch to dictate."))
        } else {
            content(groups: groups)
        }
    }

    private func content(groups: [AppGroup]) -> some View {
        // A remembered app can vanish (its history deleted); fall back to everything.
        let selected = groups.first { $0.key == selectedKey }
        let scoped = selected == nil ? Array(records) : records.filter {
            HistoryGroups.key(appName: $0.targetAppName, bundleId: $0.targetBundleId) == selectedKey
        }
        let summary = selected ?? HistoryGroups.total(of: records.map(\.summary))
        let shown = filter(scoped)
        return HStack(spacing: 0) {
            AppSidebar(groups: groups, total: records.count, selectedKey: $selectedKey)
                .frame(width: 210)
            Divider()
            VStack(spacing: 0) {
                SummaryHeader(title: summary.name, icon: selected, group: summary)
                Divider()
                if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    List(shown) { record in
                        HistoryRow(record: record, showApp: selected == nil)
                            .contextMenu { actions(for: record) }
                    }
                }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search dictations")
    }

    private func filter(_ list: [DictationRecord]) -> [DictationRecord] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return list }
        return list.filter {
            $0.text.localizedCaseInsensitiveContains(query)
                || ($0.originalText?.localizedCaseInsensitiveContains(query) ?? false)
                || ($0.targetAppName?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    @ViewBuilder
    private func actions(for record: DictationRecord) -> some View {
        Button("Copy") { Clipboard.copy(record.text) }
        if let original = record.originalText {
            Button("Copy Original") { Clipboard.copy(original) }
        }
        Button("Paste into Previous App") { Task { _ = await state.dictation.repaste(record) } }
        Divider()
        Button("Delete", role: .destructive) { state.history.delete(record) }
    }
}

private enum Clipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - App icons

@MainActor
private enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(bundleId: String?) -> NSImage? {
        guard let bundleId else { return nil }
        if let hit = cache[bundleId] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleId] = image
        return image
    }
}

private struct HistoryAppIcon: View {
    let bundleId: String?
    var isNoApp = false
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let image = AppIcons.icon(bundleId: bundleId) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: isNoApp ? "doc.on.clipboard" : "app.dashed")
                    .resizable().scaledToFit().padding(2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Sidebar

private struct AppSidebar: View {
    let groups: [AppGroup]
    let total: Int
    @Binding var selectedKey: String

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                row(key: "", name: "All apps", count: total) {
                    Image(systemName: "square.grid.2x2").foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                ForEach(groups) { group in
                    row(key: group.key, name: group.name, count: group.count) {
                        HistoryAppIcon(bundleId: group.bundleId, isNoApp: group.isNoApp)
                    }
                }
            }
            .padding(8)
        }
        .background(.background.secondary)
    }

    private func row(key: String, name: String, count: Int, @ViewBuilder icon: () -> some View) -> some View {
        let isSelected = selectedKey == key
        return Button { selectedKey = key } label: {
            HStack(spacing: 8) {
                icon()
                Text(name).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.18) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Summary

private struct SummaryHeader: View {
    let title: String
    /// Non-nil when a single app is selected.
    let icon: AppGroup?
    let group: AppGroup

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                HistoryAppIcon(bundleId: icon.bundleId, isNoApp: icon.isNoApp, size: 32)
            }
            Text(title).font(.title3.weight(.semibold)).lineLimit(1)
            Spacer()
            stat("Dictations", "\(group.count)")
            stat("Words", group.words.formatted())
            stat("Avg pace", group.count > 0 ? "\(Int(group.averageWPM.rounded())) wpm" : "–")
            stat("Last used", group.count > 0
                 ? group.lastDate.formatted(.relative(presentation: .named)) : "–")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.background)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value).font(.callout.weight(.medium).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.leading, 10)
    }
}

// MARK: - Row

private struct HistoryRow: View {
    @Environment(AppState.self) private var state
    let record: DictationRecord
    let showApp: Bool
    @State private var showOriginal = false

    private var styleTitle: String? {
        guard record.originalText != nil else { return nil }
        return record.style.flatMap(TextStyle.init(rawValue:))?.title
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showApp {
                HistoryAppIcon(bundleId: record.targetBundleId, isNoApp: record.targetAppName == nil, size: 24)
            } else {
                Image(systemName: DictationSource(rawValue: record.source)?.symbol ?? "mic")
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(record.text)
                    .textSelection(.enabled)
                    .lineLimit(4)
                if record.originalText != nil { styledTag }
                if showOriginal, let original = record.originalText {
                    Text(original)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                }
                HStack(spacing: 8) {
                    Text(record.date, format: .dateTime.day().month().hour().minute())
                    if showApp {
                        if let app = record.targetAppName { Text(app) }
                        Image(systemName: DictationSource(rawValue: record.source)?.symbol ?? "mic")
                    }
                    Text("\(record.words) words")
                    Text(String(format: "%.1f s", record.durationSec))
                    Text("\(Int(record.wpm.rounded())) wpm")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 4) {
                Button { Clipboard.copy(record.text) } label: { Image(systemName: "doc.on.doc") }
                    .help("Copy")
                Button { Task { _ = await state.dictation.repaste(record) } } label: {
                    Image(systemName: "arrow.turn.down.left")
                }
                .help("Paste into the app you were using before")
                Button(role: .destructive) { state.history.delete(record) } label: { Image(systemName: "trash") }
                    .help("Delete")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private var styledTag: some View {
        HStack(spacing: 6) {
            Button { withAnimation(.snappy) { showOriginal.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                    Text(styleTitle.map { "Styled · \($0)" } ?? "Styled")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(showOriginal ? 90 : 0))
                }
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .help("Show what you said")
            if showOriginal, let original = record.originalText {
                Button("Copy original") { Clipboard.copy(original) }
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }
        }
    }
}
