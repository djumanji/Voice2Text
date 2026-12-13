import SwiftData
import SwiftUI

/// Every saved dictation, newest first, with search / copy / re-paste / delete.
struct HistoryView: View {
    @Environment(AppState.self) private var state
    @Query(sort: \DictationRecord.date, order: .reverse) private var records: [DictationRecord]
    @State private var search = ""

    private var filtered: [DictationRecord] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return records }
        return records.filter {
            $0.text.localizedCaseInsensitiveContains(query)
                || ($0.targetAppName?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView(
                    "No dictations yet", systemImage: "waveform",
                    description: Text("Press the hotkey or use your Apple Watch to dictate."))
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                List(filtered) { record in
                    HistoryRow(record: record)
                        .contextMenu { actions(for: record) }
                }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search dictations")
    }

    @ViewBuilder
    private func actions(for record: DictationRecord) -> some View {
        Button("Copy") { copy(record) }
        Button("Paste into Previous App") { Task { _ = await state.dictation.repaste(record) } }
        Divider()
        Button("Delete", role: .destructive) { state.history.delete(record) }
    }

    private func copy(_ record: DictationRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.text, forType: .string)
    }
}

private struct HistoryRow: View {
    @Environment(AppState.self) private var state
    let record: DictationRecord

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: DictationSource(rawValue: record.source)?.symbol ?? "mic")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.text)
                    .textSelection(.enabled)
                    .lineLimit(4)
                HStack(spacing: 8) {
                    Text(record.date, format: .dateTime.day().month().hour().minute())
                    if let app = record.targetAppName { Text("→ \(app)") }
                    Text("\(record.words) words")
                    Text(String(format: "%.1f s", record.durationSec))
                    Text("\(Int(record.wpm.rounded())) wpm")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 4) {
                Button { copy() } label: { Image(systemName: "doc.on.doc") }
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

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.text, forType: .string)
    }
}
