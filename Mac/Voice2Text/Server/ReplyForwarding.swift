import Foundation

/// "Send Claude Code replies to the watch".
nonisolated enum ReplyForwardMode: String, CaseIterable, Identifiable, Sendable {
    case off, afterWatchDictation, always

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .afterWatchDictation: "After a watch dictation"
        case .always: "Always"
        }
    }
}

/// Decides whether a finished Claude Code reply goes to the watch. Pure, so it's easy to test.
nonisolated enum ReplyForwardingPolicy {
    /// Replies finishing within this long of the last watch dictation are forwarded.
    static let window: TimeInterval = 10 * 60

    /// Terminals, editors and Claude's own app: where a dictation can be talking to Claude Code.
    static let defaultAppBundleIds: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "dev.zed.Zed", "com.apple.dt.Xcode", "com.anthropic.claudefordesktop",
    ]

    struct WatchDictation: Equatable, Sendable {
        var date: Date
        var bundleId: String?
    }

    static func shouldForward(mode: ReplyForwardMode, lastWatchDictation: WatchDictation?, now: Date,
                              appBundleIds: Set<String> = defaultAppBundleIds) -> Bool {
        switch mode {
        case .off: return false
        case .always: return true
        case .afterWatchDictation:
            guard let last = lastWatchDictation, let id = last.bundleId, appBundleIds.contains(id) else { return false }
            let age = now.timeIntervalSince(last.date)
            return age >= 0 && age <= window
        }
    }
}

/// Where a request came from: only the Mac itself may call the hook endpoint.
nonisolated enum LoopbackAddress {
    static func isLoopback(_ host: String?) -> Bool {
        guard var host = host?.lowercased() else { return false }
        if let percent = host.firstIndex(of: "%") { host = String(host[..<percent]) } // zone id
        if host.hasPrefix("::ffff:") { host = String(host.dropFirst(7)) }
        return host == "::1" || host == "127.0.0.1" || host.hasPrefix("127.") && host.split(separator: ".").count == 4
    }
}

/// The random token the hook command sends (separate from the watch pairing code). Kept in UserDefaults.
nonisolated struct HookTokenStore: Sendable {
    private static let key = "hookToken"

    static func token(defaults: UserDefaults = .standard) -> String {
        if let saved = defaults.string(forKey: key), saved.count >= 16 { return saved }
        let token = (0 ..< 3).map { _ in String(UInt64.random(in: 0 ... UInt64.max), radix: 36) }.joined()
        defaults.set(token, forKey: key)
        return token
    }
}
