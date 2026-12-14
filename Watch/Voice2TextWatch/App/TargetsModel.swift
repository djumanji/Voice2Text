import Foundation
import Observation

/// The Mac's open apps (`GET /v1/apps`) and the current target choice.
@MainActor
@Observable
final class TargetsModel {
    private(set) var apps: [MacApp] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// nil until the first answer; true when the Mac answered the last request.
    private(set) var isReachable: Bool?

    @ObservationIgnored private let store: PairingStore

    init(store: PairingStore) {
        self.store = store
    }

    var selection: TargetChoice? { store.target }

    func select(_ choice: TargetChoice) {
        store.target = choice
    }

    /// Fetches the app list. The watch's own last choice wins; with none yet,
    /// the Mac's `lastUsedBundleId` is preselected.
    func load() async {
        guard let client = store.makeClient(), !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let response = try await client.apps()
            apps = response.apps
            errorMessage = nil
            isReachable = true
            if store.target == nil,
               let last = response.lastUsedBundleId,
               let app = response.apps.first(where: { $0.bundleId == last }) {
                store.target = .app(app)
            }
        } catch {
            errorMessage = MacClientError.from(error).userMessage
            isReachable = false
        }
    }
}
