import SwiftUI
import WatchKit

@main
struct Voice2TextWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: PairingStore
    @State private var queue: QueueModel
    @State private var dictation: DictationController
    @State private var targets: TargetsModel
    private let launch = LaunchActions.shared

    init() {
        let store = PairingStore()
        let queue = QueueModel(pairing: store)
        _store = State(initialValue: store)
        _queue = State(initialValue: queue)
        _dictation = State(initialValue: DictationController(store: store, queue: queue))
        _targets = State(initialValue: TargetsModel(store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView(store: store, dictation: dictation, targets: targets, launch: launch)
                .onOpenURL { url in
                    // voice2text://record (from the complication) starts recording immediately.
                    if url.host == "record" { launch.startRequested = true }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await queue.flush() } }
        }
        .backgroundTask(.appRefresh(QueueModel.refreshTag)) {
            await queue.flush()
            await queue.scheduleRefreshIfNeeded()
        }
    }
}

/// Pairing screen until a host + code are saved, then the dictation screen.
struct RootView: View {
    let store: PairingStore
    let dictation: DictationController
    let targets: TargetsModel
    let launch: LaunchActions

    var body: some View {
        if store.isConfigured {
            MainView(store: store, dictation: dictation, targets: targets)
                .task {
                    #if DEBUG
                    // Simulator can't deliver voice2text:// (error 115): simulate the same request.
                    if UserDefaults.standard.bool(forKey: "V2TSimulateURL") { launch.startRequested = true }
                    #endif
                    consumeStartRequest()
                }
                .onChange(of: launch.startRequested) { _, _ in consumeStartRequest() }
                #if DEBUG
                .task { await SmokeTest.runIfRequested(dictation: dictation) }
                #endif
        } else {
            NavigationStack {
                SettingsView(store: store)
            }
        }
    }

    private func consumeStartRequest() {
        guard launch.startRequested else { return }
        launch.startRequested = false
        guard !dictation.recorder.isRecording, !dictation.isBusy else { return }
        Task { await dictation.startRecording() }
    }
}
