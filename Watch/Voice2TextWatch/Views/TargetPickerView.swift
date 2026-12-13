import SwiftUI

/// Pick which Mac app receives the text.
struct TargetPickerView: View {
    let targets: TargetsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            row(.frontmost, systemImage: "macwindow")
            if let error = targets.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            ForEach(targets.apps) { app in
                row(.app(app), systemImage: "app")
            }
            // Keep a saved choice visible even if the app isn't open on the Mac right now.
            if case .app(let saved)? = targets.selection, !targets.apps.contains(saved) {
                row(.app(saved), systemImage: "app.dashed")
            }
            if targets.isLoading {
                HStack {
                    ProgressView()
                    Text("Loading apps…")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Send to")
        .task { await targets.load() }
        .refreshable { await targets.load() }
    }

    private func row(_ choice: TargetChoice, systemImage: String) -> some View {
        Button {
            targets.select(choice)
            dismiss()
        } label: {
            HStack {
                Label(choice.displayName, systemImage: systemImage)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if targets.selection == choice {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
    }
}
