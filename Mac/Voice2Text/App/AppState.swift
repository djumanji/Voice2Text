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
    @ObservationIgnored private let router: APIRouter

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
    }

    /// Values passed on the command line as `-name value`.
    private static func launchArgument(_ name: String) -> Any? {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[name]
    }

    func start() {
        guard !Self.isRunningTests else { return }
        dictation.registerHotkey()
        server.start()
        Task {
            await models.refresh()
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
