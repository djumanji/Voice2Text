import SwiftUI

/// Everything under the record button: timer + meter, progress, result or error.
struct StatusView: View {
    let dictation: DictationController
    let openSettings: () -> Void

    var body: some View {
        switch dictation.phase {
        case .idle:
            Text("Tap to dictate")
                .font(.footnote)
                .foregroundStyle(.secondary)

        case .recording:
            EmptyView() // MainView shows the live recording layout

        case .saved(let count, let reason):
            VStack(alignment: .leading, spacing: 4) {
                Label("Saved", systemImage: "tray.and.arrow.down.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text("Saved — will send when your Mac is reachable")
                    .font(.footnote)
                if let reason {
                    Text(reason).font(.caption2).foregroundStyle(.secondary)
                }
                Text("\(count) waiting").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .sending:
            progress("Sending…")

        case .transcribing:
            progress("Transcribing…")

        case .done(let result):
            VStack(alignment: .leading, spacing: 6) {
                Label(result.statusLine, systemImage: result.pasted ? "checkmark.circle.fill" : "doc.on.clipboard")
                    .font(.headline)
                    .foregroundStyle(result.pasted ? .green : .orange)
                if let line = result.routedByVoiceLine {
                    Text(line)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.blue)
                }
                Text(result.wpmLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(result.text)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .failed(let message, let canRetry, let needsSettings):
            VStack(spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if canRetry {
                    Button("Retry", systemImage: "arrow.clockwise") { dictation.retry() }
                        .tint(.blue)
                }
                if needsSettings {
                    Button("Settings", systemImage: "gearshape", action: openSettings)
                }
                if canRetry {
                    Button("Discard recording", role: .destructive) { dictation.discard() }
                        .font(.footnote)
                }
            }
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().frame(width: 20, height: 20)
            Text(text)
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}
