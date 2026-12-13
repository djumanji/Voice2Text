import SwiftUI

/// Target row, record button, status. Scroll with the Digital Crown to read the transcript.
struct MainView: View {
    let store: PairingStore
    let dictation: DictationController
    let targets: TargetsModel

    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 6) {
                        targetRow

                        RecordButton(
                            isRecording: dictation.recorder.isRecording,
                            isBusy: dictation.isBusy,
                            action: dictation.toggleRecording
                        )

                        StatusView(dictation: dictation) { showSettings = true }
                            .id("status")
                    }
                }
                .onChange(of: dictation.phase) { _, phase in
                    // Bring the error and its Retry button into view.
                    if case .failed = phase {
                        withAnimation { proxy.scrollTo("status", anchor: .top) }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .navigationDestination(isPresented: $showSettings) {
                SettingsView(store: store)
            }
        }
        .task(id: store.host + store.code) { await targets.load() }
    }

    private var targetRow: some View {
        NavigationLink {
            TargetPickerView(targets: targets)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.right")
                Text(store.target?.displayName ?? "Frontmost app").lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .disabled(dictation.isBusy || dictation.recorder.isRecording)
        .accessibilityLabel("Send to \(store.target?.displayName ?? "Frontmost app")")
    }
}
