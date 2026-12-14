import AppKit
import Foundation

/// Wires the app's services together. One instance for the app's lifetime.
@Observable
final class AppState {
    static let shared = AppState()

    let preferences = Preferences()
    let pairing = PairingStore()
    let models = ModelManager()
    let history = HistoryStore()
    let tracker = AppTracker()
    let dictation: DictationController
    let server: HTTPServer
    /// The sidebar item shown in the main window.
    var section: MainWindow.Section = .history
    /// Set by the menu-bar label; opens (or brings forward) the main window.
    @ObservationIgnored var windowOpener: (() -> Void)?
    @ObservationIgnored var didShowWindowAtLaunch = false
    @ObservationIgnored private let router: APIRouter
    @ObservationIgnored private let overlay: RecordingOverlayController
    @ObservationIgnored private let modifierMonitor = ModifierShortcutMonitor()

    /// Unit tests host inside the app; don't grab the port or the hotkey there.
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private init() {
        dictation = DictationController(models: models, history: history, tracker: tracker,
                                        pairing: pairing, preferences: preferences)
        router = APIRouter(backend: dictation)
        // `-serverPort <n>` overrides 47800 for local testing; the watch always uses 47800.
        let port = Self.launchArgument("serverPort").flatMap { UInt16("\($0)") } ?? HTTPServer.defaultPort
        server = HTTPServer(router: router, port: port)
        overlay = RecordingOverlayController(dictation: dictation, preferences: preferences)
    }

    /// Values passed on the command line as `-name value`.
    private static func launchArgument(_ name: String) -> Any? {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[name]
    }

    /// Points the modifier-key monitor at the key chosen in Settings (re-run whenever it changes).
    private func syncModifierShortcut() {
        withObservationTracking {
            let key = preferences.modifierShortcut
            modifierMonitor.key = key
            if key != nil { modifierMonitor.start() } else { modifierMonitor.stop() }
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncModifierShortcut() }
        }
    }

    func showMainWindow(section: MainWindow.Section? = nil) {
        if let section { self.section = section }
        windowOpener?()
        NSApp.activate()
    }

    /// Shows or hides the Dock icon to match Settings (re-run whenever it changes).
    private func syncDockIcon() {
        withObservationTracking {
            _ = NSApp.setActivationPolicy(preferences.showInDock ? .regular : .accessory)
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncDockIcon() }
        }
    }

    /// Briefly shows the recording overlay in `style` (Settings preview).
    func previewOverlay(_ style: OverlayStyle) {
        overlay.preview(style)
    }

    func start() {
        guard !Self.isRunningTests else { return }
        dictation.registerHotkey()
        modifierMonitor.onPress = { [dictation] in dictation.modifierPressed() }
        modifierMonitor.onRelease = { [dictation] in dictation.modifierReleased() }
        modifierMonitor.onChord = { [dictation] in dictation.modifierChorded() }
        syncModifierShortcut()
        overlay.start()
        syncDockIcon()
        // `-micCheck 1`: records 1.5 s with voice processing on and writes only the channel count and level
        // (no audio is kept) to /tmp/voice2text-miccheck.txt. Used to verify the mic pipeline.
        if let seconds = (Self.launchArgument("recordCheck") as? String).flatMap(Double.init) {
            Task { await dictation.recordCheck(seconds: seconds) }
        }
        if Self.launchArgument("micCheck") != nil {
            Task { await MicRecorder.selfCheck(reduceNoise: true) }
        }
        if let style = (Self.launchArgument("cardDemo") as? String).flatMap(OverlayStyle.init(rawValue:)) {
            preferences.overlayStyle = style
            dictation.showDemoCard()
        }
        if let demo = (Self.launchArgument("overlayDemo") as? String).flatMap(OverlayStyle.init(rawValue:)) {
            overlay.preview(demo, seconds: 6)
        }
        server.start()
        Task {
            await models.refresh()
            if preferences.trimNonSpeech { await SpeechTrimmer.shared.preload() }
            await models.checkForUpdates()
            // `Voice2Text -installModel <id>` installs and selects a model without the UI (handy from Terminal).
            if let id = Self.launchArgument("installModel") as? String,
               let model = models.catalog.first(where: { $0.id == id }) {
                models.select(model)
                if models.state(of: model) != .installed { models.install(model) }
            }
        }
        if !Accessibility.isTrusted {
            Accessibility.requestIfNeeded()
        }
    }
}
