import SwiftUI

/// Recordings waiting for the Mac: date, duration, target, Send now, Delete.
struct QueueListView: View {
    let queue: QueueModel
    let openSettings: () -> Void

    var body: some View {
        List {
            if queue.needsRepair {
                Button("Pairing code changed. Re-pair", systemImage: "exclamationmark.triangle.fill", action: openSettings)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            ForEach(queue.notices) { notice in
                VStack(alignment: .leading, spacing: 4) {
                    Label(notice.message, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Button("Dismiss") { queue.dismissNotice(notice) }
                        .font(.footnote)
                }
            }
            ForEach(queue.items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.recordedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.headline)
                    Text("\(RecordingMath.elapsedString(item.durationSec)) · → \(item.targetName ?? "Frontmost app")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if item.attempts > 0 {
                        Text("Tried \(item.attempts)×").font(.caption2).foregroundStyle(.secondary)
                    }
                    Button("Send now", systemImage: "paperplane.fill") {
                        Task { await queue.flush(only: item.id) }
                    }
                    .disabled(queue.isFlushing)
                    Button("Delete", systemImage: "trash", role: .destructive) { queue.delete(item) }
                }
                .padding(.vertical, 2)
            }
            if queue.items.isEmpty && queue.notices.isEmpty {
                Text("Nothing waiting.").foregroundStyle(.secondary)
            }
            if queue.isFlushing {
                HStack { ProgressView(); Text("Sending…") }.font(.footnote)
            }
        }
        .navigationTitle("Waiting")
        .onAppear { queue.reload() }
    }
}
