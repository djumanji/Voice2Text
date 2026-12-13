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
            VStack(spacing: 4) {
                Text(RecordingMath.elapsedString(dictation.recorder.elapsed))
                    .font(.title3.monospacedDigit())
                LevelMeter(level: dictation.recorder.level)
                    .padding(.horizontal, 24)
            }

        case .sending:
            progress("Sending…")

        case .transcribing:
            progress("Transcribing…")

        case .done(let result):
            VStack(alignment: .leading, spacing: 6) {
                Label(result.statusLine, systemImage: result.pasted ? "checkmark.circle.fill" : "doc.on.clipboard")
                    .font(.headline)
                    .foregroundStyle(result.pasted ? .green : .orange)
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
