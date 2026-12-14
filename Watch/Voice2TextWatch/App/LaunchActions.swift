import AppIntents
import Observation

/// "Start recording as soon as the UI is up", set by the `voice2text://record` URL and by `StartDictationIntent`.
@MainActor
@Observable
final class LaunchActions {
    static let shared = LaunchActions()
    var startRequested = false
}

/// Siri / Shortcuts / Smart Stack: "Start dictation in Voice2Text". Opens the app and starts recording.
struct StartDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Dictation"
    static let description = IntentDescription("Opens Voice2Text and starts recording right away.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchActions.shared.startRequested = true
        return .result()
    }
}

struct Voice2TextShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: ["Start dictation in \(.applicationName)", "Dictate with \(.applicationName)"],
            shortTitle: "Start Dictation",
            systemImageName: "mic.fill")
    }
}
