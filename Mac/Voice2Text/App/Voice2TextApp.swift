import SwiftUI

@main
struct Voice2TextApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environment(state)
        } label: {
            Image(systemName: state.dictation.status.symbol)
                .accessibilityLabel("Voice2Text: \(state.dictation.status.label)")
        }

        Window("Voice2Text", id: MainWindow.id) {
            MainWindow()
                .environment(state)
                .modelContainer(state.history.container)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 900, height: 600)
        .defaultLaunchBehavior(.suppressed)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.shared.start()
    }
}
