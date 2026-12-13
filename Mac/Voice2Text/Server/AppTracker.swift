import AppKit

/// Tracks when each app was last activated so /v1/apps can list recently used apps first.
final class AppTracker {
    private var lastActivated: [String: Date] = [:]
    private var observer: (any NSObjectProtocol)?

    init() {
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            lastActivated[front] = Date()
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleId = app?.bundleIdentifier
            MainActor.assumeIsolated {
                if let bundleId { self?.lastActivated[bundleId] = Date() }
            }
        }
    }

    /// Regular (Dock-visible) running apps, most recently used first, excluding Voice2Text.
    func runningApps() -> [AppInfo] {
        let candidates = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .compactMap { app -> AppInfo? in
                guard let id = app.bundleIdentifier else { return nil }
                return AppInfo(bundleId: id, name: app.localizedName ?? id)
            }
        return Self.order(candidates, lastActivated: lastActivated, excluding: Bundle.main.bundleIdentifier)
    }

    /// Recently activated first (newest → oldest), then never-seen apps in launch order. Deduplicated.
    nonisolated static func order(_ apps: [AppInfo], lastActivated: [String: Date], excluding ownBundleId: String?) -> [AppInfo] {
        var seen = Set<String>()
        let unique = apps.filter { $0.bundleId != ownBundleId && seen.insert($0.bundleId).inserted }
        let indexed = unique.enumerated().map { (index: $0.offset, app: $0.element) }
        return indexed.sorted { a, b in
            switch (lastActivated[a.app.bundleId], lastActivated[b.app.bundleId]) {
            case let (da?, db?): da != db ? da > db : a.index < b.index
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.index < b.index
            }
        }.map(\.app)
    }
}
