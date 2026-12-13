import SwiftUI

@main
struct Voice2TextWatchApp: App {
    @State private var store: PairingStore
    @State private var dictation: DictationController
    @State private var targets: TargetsModel

    init() {
        let store = PairingStore()
        _store = State(initialValue: store)
        _dictation = State(initialValue: DictationController(store: store))
        _targets = State(initialValue: TargetsModel(store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView(store: store, dictation: dictation, targets: targets)
                .onOpenURL { url in
                    // voice2text://record (from the complication) jumps straight into recording.
                    if url.host == "record", store.isConfigured, !dictation.recorder.isRecording {
                        Task { await dictation.startRecording() }
                    }
                }
        }
    }
}

/// Pairing screen until a host + code are saved, then the dictation screen.
struct RootView: View {
    let store: PairingStore
    let dictation: DictationController
    let targets: TargetsModel

    var body: some View {
        if store.isConfigured {
            MainView(store: store, dictation: dictation, targets: targets)
                #if DEBUG
                .task { await SmokeTest.runIfRequested(dictation: dictation) }
                #endif
        } else {
            NavigationStack {
                SettingsView(store: store)
            }
        }
    }
}
