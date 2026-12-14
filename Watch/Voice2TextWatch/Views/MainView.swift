import SwiftUI

/// Idle: app strip + big Dictate button. Recording: listening animation. Then Sending → Sent.
struct MainView: View {
    let store: PairingStore
    let dictation: DictationController
    let targets: TargetsModel

    @State private var showSettings = false
    @State private var showQueue = false
    @State private var stripIndex = 0
    private enum EnterState { case idle, pressing, done, failed }
    @State private var enterState = EnterState.idle

    private var items: [TargetChoice] {
        AppStrip.items(apps: targets.apps, saved: store.target)
    }

    private var destination: String {
        AppStrip.title(store.target ?? .frontmost)
    }

    var body: some View {
        NavigationStack {
            content
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showSettings) {
                    SettingsView(store: store)
                }
                .navigationDestination(isPresented: $showQueue) {
                    QueueListView(queue: dictation.queue) { showSettings = true }
                }
        }
        .environment(\.appIcons, targets.icons)
        .task(id: store.host + store.code) { await targets.load() }
        .task(id: dictation.phase) { await autoReturn() }
        .onChange(of: dictation.phase) { _, phase in
            if phase == .idle { Task { await targets.load() } }
        }
        #if DEBUG
        .onAppear { if UserDefaults.standard.bool(forKey: "V2TShowQueue") { showQueue = true } }
        #endif
    }

    @ViewBuilder private var content: some View {
        if dictation.recorder.isRecording {
            RecordingView(dictation: dictation, items: items, index: $stripIndex)
                .onChange(of: stripIndex) { _, i in
                    let list = items
                    guard list.indices.contains(i), list[i] != (store.target ?? .frontmost) else { return }
                    targets.select(list[i])
                }
        } else {
            switch dictation.phase {
            case .idle, .recording:
                idle
            case .sending, .transcribing:
                OutcomeView(stage: .working, title: nil, caption: "→ \(destination)") { EmptyView() }
            case .done(let result):
                OutcomeView(stage: result.pasted ? .success : .saved, title: result.sentLine, caption: result.wpmLine) {
                    if result.pasted { enterButton }
                }
                .onTapGesture { dictation.acknowledge() }
            case .saved:
                OutcomeView(stage: .saved, title: "Saved, will send later", caption: "→ \(destination)") { EmptyView() }
                    .onTapGesture { dictation.acknowledge() }
            case .failed(let message, let canRetry, let needsSettings):
                OutcomeView(stage: .warning, title: nil, caption: message) {
                    failedButtons(canRetry: canRetry, needsSettings: needsSettings)
                }
            }
        }
    }

    // MARK: idle

    private var idle: some View {
        VStack(spacing: 4) {
            AppStripView(items: items, index: $stripIndex)
                .frame(height: 62)
            dictateButton
            bottomRow
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .ignoresSafeArea(edges: .top) // the strip sits left of the clock; the button gets the room
        .onAppear { stripIndex = AppStrip.index(of: store.target, in: items) }
        .onChange(of: stripIndex) { _, i in
            let list = items
            guard list.indices.contains(i), list[i] != (store.target ?? .frontmost) else { return }
            targets.select(list[i])
        }
        .onChange(of: items) { _, list in
            stripIndex = AppStrip.index(of: store.target, in: list)
        }
    }

    private var dictateButton: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            Button {
                dictation.toggleRecording()
            } label: {
                ZStack {
                    Circle().fill(
                        RadialGradient(colors: [Color(red: 1, green: 0.32, blue: 0.3), Color(red: 0.82, green: 0.1, blue: 0.14)],
                                       center: .top, startRadius: 4, endRadius: size)
                    )
                    VStack(spacing: 1) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: size * 0.3, weight: .semibold))
                        Text("Dictate")
                            .font(.system(size: size * 0.17, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
            }
            .buttonStyle(.plain)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Dictate to \(destination)")
    }

    private var bottomRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(targets.isReachable == true ? Color.green : (targets.isReachable == false ? Color.red : Color.gray))
                .frame(width: 7, height: 7)
                .accessibilityLabel(targets.isReachable == true ? "Mac reachable" : "Mac not reachable")
            if dictation.queue.count > 0 {
                Button { showQueue = true } label: {
                    Text("\(dictation.queue.count) waiting")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(dictation.queue.count) recordings waiting to send")
            }
            Spacer(minLength: 0)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .frame(height: 22)
        .padding(.horizontal, 6)
    }

    // MARK: after stop

    @ViewBuilder private func failedButtons(canRetry: Bool, needsSettings: Bool) -> some View {
        HStack(spacing: 6) {
            if canRetry {
                Button { dictation.retry() } label: { Image(systemName: "arrow.clockwise") }
                    .tint(.blue)
                    .accessibilityLabel("Retry")
                Button(role: .destructive) { dictation.discard() } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Discard")
            } else if needsSettings {
                Button { dictation.acknowledge(); showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
                Button { dictation.acknowledge() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Dismiss")
            } else {
                Button("OK") { dictation.acknowledge() }
            }
        }
    }

    /// Success / saved screens go back to idle by themselves.
    /// "Enter ↵": presses Return in the Mac app the text was pasted into (send / submit), then back to idle.
    private var enterButton: some View {
        Button {
            Task {
                enterState = .pressing
                enterState = await dictation.pressEnter() ? .done : .failed
                try? await Task.sleep(for: .milliseconds(600))
                enterState = .idle
                dictation.acknowledge()
            }
        } label: {
            Label(enterState == .done ? "Sent" : enterState == .failed ? "Couldn't" : "Enter",
                  systemImage: enterState == .done ? "checkmark" : enterState == .failed ? "xmark" : "return")
                .font(.system(.body, design: .rounded).weight(.semibold))
                .frame(maxWidth: 120)
        }
        .tint(enterState == .failed ? .orange : .blue)
        .disabled(enterState == .pressing)
        .accessibilityHint("Presses Return in the Mac app to send it")
    }

    private func autoReturn() async {
        switch dictation.phase {
        case .done(let result) where result.pasted:
            // Longer, so there's time to tap Enter.
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, enterState == .idle else { return }
            dictation.acknowledge()
        case .done, .saved:
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            dictation.acknowledge()
        default:
            break
        }
    }
}
