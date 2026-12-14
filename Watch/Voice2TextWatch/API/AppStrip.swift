import Foundation

/// Pure logic behind the app strip on the idle screen and the pairing hint.
enum AppStrip {
    /// "Front app" first, then the Mac's open apps (recent first, as the Mac sends them).
    /// A saved choice that isn't open any more stays selectable at the end.
    static func items(apps: [MacApp], saved: TargetChoice?) -> [TargetChoice] {
        var items: [TargetChoice] = [.frontmost] + apps.map { TargetChoice.app($0) }
        if let saved, !items.contains(saved) { items.append(saved) }
        return items
    }

    /// Index of `choice` in `items`, or 0 (Front app) when it's missing.
    static func index(of choice: TargetChoice?, in items: [TargetChoice]) -> Int {
        guard let choice, let i = items.firstIndex(of: choice) else { return 0 }
        return i
    }

    /// Moves `index` by `delta`, wrapping around both ends.
    static func wrapped(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return (((index + delta) % count) + count) % count
    }

    /// Short name for the strip: "Front app" instead of "Frontmost app".
    static func title(_ choice: TargetChoice) -> String {
        switch choice {
        case .frontmost: return "Front app"
        case .app(let app): return app.name
        }
    }

    /// First letter, uppercased (empty for "Front app").
    static func monogram(_ choice: TargetChoice) -> String {
        guard case .app(let app) = choice else { return "" }
        return monogram(name: app.name)
    }

    static func monogram(name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
        return String(first).uppercased()
    }

    /// Stable hue 0..<1 from the bundle id (FNV-1a, so it doesn't change between launches).
    static func hue(forBundleId id: String) -> Double {
        var hash: UInt32 = 2166136261
        for byte in id.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        return Double(hash % 360) / 360
    }

    /// Pairing screen hint, or nil when the draft can be tested.
    static func pairingHint(host: String, code: String) -> String? {
        let hostOK = MacEndpoint(host: host, token: code) != nil
        let codeOK = isValidCode(code)
        if !hostOK && !codeOK { return "Enter the address and 6-digit code" }
        if !hostOK { return "Enter the Mac address" }
        if !codeOK { return "Enter the 6-digit code" }
        return nil
    }

    static func isValidCode(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isASCII) && code.allSatisfy(\.isNumber)
    }
}

extension DictationResult {
    /// Big success line on the watch: "Sent to Slack", "Sent to Slack by voice", "Copied on Mac".
    var sentLine: String {
        if routedBy == "none" { return "Saved to history" }
        guard pasted else { return "Copied on Mac" }
        let name = (targetApp?.isEmpty == false) ? targetApp! : "Mac"
        return routedBy == "voice" ? "Sent to \(name) by voice" : "Sent to \(name)"
    }
}
