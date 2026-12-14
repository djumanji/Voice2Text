import AppKit

/// Apps in the Applications folders: for "paste into <app>" when it isn't running, and the app picker.
nonisolated enum InstalledApps {
    static let all: [VoiceRouter.App] = {
        let fm = FileManager.default
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var seen = Set<String>()
        var out: [VoiceRouter.App] = []
        for dir in dirs {
            for item in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                      seen.insert(id.lowercased()).inserted else { continue }
                out.append(VoiceRouter.App(bundleId: id, name: String(item.dropLast(4)), isRunning: false))
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()

    /// Display name for a bundle id (installed or running), or nil if it isn't on this Mac.
    static func name(for bundleId: String) -> String? {
        if let app = all.first(where: { $0.bundleId.caseInsensitiveCompare(bundleId) == .orderedSame }) { return app.name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return nil
    }
}
