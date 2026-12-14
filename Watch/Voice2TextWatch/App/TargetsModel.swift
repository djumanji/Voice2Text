import Foundation
import Observation
import UIKit

/// The Mac's open apps (`GET /v1/apps`) and the current target choice.
@MainActor
@Observable
final class TargetsModel {
    private(set) var apps: [MacApp] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// nil until the first answer; true when the Mac answered the last request.
    private(set) var isReachable: Bool?
    /// App icons from the Mac, by bundle id (kept for the app's lifetime; also cached on disk).
    private(set) var icons: [String: UIImage] = [:]
    @ObservationIgnored private var iconsLoading: Set<String> = []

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
    private static var iconDir: URL {
        URL.cachesDirectory.appending(path: "AppIcons", directoryHint: .isDirectory)
    }

    /// Fetches icons we don't have yet (disk cache first), a few at a time.
    private func loadIcons(for apps: [MacApp], client: MacClient) {
        for app in apps where icons[app.bundleId] == nil && !iconsLoading.contains(app.bundleId) {
            let file = Self.iconDir.appending(path: app.bundleId + ".png")
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                icons[app.bundleId] = image
                continue
            }
            iconsLoading.insert(app.bundleId)
            Task {
                defer { iconsLoading.remove(app.bundleId) }
                guard let data = await client.appIcon(bundleId: app.bundleId), let image = UIImage(data: data) else { return }
                icons[app.bundleId] = image
                try? FileManager.default.createDirectory(at: Self.iconDir, withIntermediateDirectories: true)
                try? data.write(to: file)
            }
        }
    }

    func load() async {
        guard let client = store.makeClient(), !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let response = try await client.apps()
            apps = response.apps
            errorMessage = nil
            isReachable = true
            loadIcons(for: response.apps, client: client)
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
