import KeyboardShortcuts
import SwiftUI

/// The menu shown from the menu-bar icon.
struct MenuBarContent: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let dictation = state.dictation
        Text(dictation.status.label)
        if let message = dictation.lastMessage {
            Text(message)
        }

        Button(dictation.status == .recording ? "Stop Dictation" : "Start Dictation") {
            dictation.toggle()
        }
        .disabled(dictation.status == .transcribing)
        if let shortcut = KeyboardShortcuts.getShortcut(for: .toggleDictation) {
            Text("Hotkey: \(shortcut.description)")
        }
        if let key = state.preferences.modifierShortcut {
            Text("Hold \(key.title) to talk, double-tap to lock")
        }

        Divider()
        Picker("Style", selection: Binding(
            get: { state.preferences.styleOverride },
            set: { state.preferences.styleOverride = $0 })) {
            Text("Automatic (per app)").tag(TextStyle?.none)
            Divider()
            ForEach(TextStyle.allCases) { style in
                Text(style.title).tag(TextStyle?.some(style))
            }
        }
        Text("Model: \(state.models.selectedModel?.name ?? "none")\(state.models.isSelectedInstalled ? "" : " (not installed)")")
        Text("Watch: \(NetworkInfo.bonjourHostName):\(String(state.server.port)) · code \(state.pairing.code)")

        Divider()
        Button("Open Voice2Text…") { open(.history) }
            .keyboardShortcut("o")
        Button("Models…") { open(.models) }
        Button("Styles…") { open(.styles) }
        Button("Settings…") { open(.settings) }
            .keyboardShortcut(",")
        Divider()
        Button("Quit Voice2Text") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func open(_ section: MainWindow.Section) {
        state.section = section
        openWindow(id: MainWindow.id)
        NSApp.activate()
    }

}
