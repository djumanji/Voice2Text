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
            MenuBarLabel(state: state)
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

/// The menu-bar icon. It's always on screen, so it also hands AppState a way to open the main window
/// (SwiftUI only exposes `openWindow` inside views).
private struct MenuBarLabel: View {
    let state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: state.dictation.status.symbol)
            .accessibilityLabel("Voice2Text: \(state.dictation.status.label)")
            .task {
                state.windowOpener = { openWindow(id: MainWindow.id) }
                // Launched from Finder / Spotlight / the Dock: show the window straight away.
                // Test launches (-recordCheck, -overlayDemo, -cardDemo, -micCheck) stay in the background.
                let testArgs = ["recordCheck", "overlayDemo", "cardDemo", "micCheck"]
                let isTestLaunch = testArgs.contains { UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[$0] != nil }
                if !state.didShowWindowAtLaunch, !isTestLaunch {
                    state.didShowWindowAtLaunch = true
                    state.showMainWindow()
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppState.shared.start()
    }

    /// Clicking the Dock icon, or opening the app again from Finder / Spotlight, shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppState.shared.showMainWindow()
        return false
    }
}
