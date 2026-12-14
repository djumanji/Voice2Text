import SwiftUI

/// Target row, record button, status. Scroll with the Digital Crown to read the transcript.
struct MainView: View {
    let store: PairingStore
    let dictation: DictationController
    let targets: TargetsModel

    @State private var showSettings = false
    @State private var showQueue = false

    var body: some View {
        NavigationStack {
            Group {
                if dictation.recorder.isRecording {
                    recordingLayout
                } else {
                    idleLayout
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !dictation.recorder.isRecording {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if dictation.recorder.isRecording {
                        Button(role: .destructive) {
                            dictation.cancelRecording()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Cancel recording")
                    }
                }
            }
            .navigationDestination(isPresented: $showSettings) {
                SettingsView(store: store)
            }
            .navigationDestination(isPresented: $showQueue) {
                QueueListView(queue: dictation.queue) { showSettings = true }
            }
        }
        .task(id: store.host + store.code) { await targets.load() }
        #if DEBUG
        .onAppear { if UserDefaults.standard.bool(forKey: "V2TShowQueue") { showQueue = true } }
        #endif
    }

    /// Timer + stop button + meter on top, live words below (newest at the bottom).
    private var recordingLayout: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(RecordingMath.elapsedString(dictation.recorder.elapsed))
                    .font(.title3.monospacedDigit())
                Spacer(minLength: 0)
                RecordButton(isRecording: true, isBusy: false, size: 44, action: dictation.toggleRecording)
            }
            LevelMeter(level: dictation.recorder.level)
            LiveTextView(text: dictation.partial, isStreaming: true)
        }
    }

    private var idleLayout: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 6) {
                    targetRow

                    RecordButton(
                        isRecording: false,
                        isBusy: dictation.isBusy,
                        action: dictation.toggleRecording
                    )

                    StatusView(dictation: dictation) { showSettings = true }
                        .id("status")

                    queueBadge
                }
            }
            .onChange(of: dictation.phase) { _, phase in
                // Bring the error and its Retry button into view.
                if case .failed = phase {
                    withAnimation { proxy.scrollTo("status", anchor: .top) }
                }
            }
        }
    }

    @ViewBuilder private var queueBadge: some View {
        if dictation.queue.count > 0 {
            Button {
                showQueue = true
            } label: {
                Label("\(dictation.queue.count) waiting", systemImage: "tray.full.fill")
                    .font(.footnote)
            }
            .tint(.orange)
            .accessibilityLabel("\(dictation.queue.count) recordings waiting to send")
        }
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
