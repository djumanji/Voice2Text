import Foundation

/// Adds / removes the Voice2Text `Stop` hook in a Claude Code settings file.
/// A pure file transformation (takes the file's URL), so tests run on a temp directory.
nonisolated struct ClaudeHookInstaller: Sendable {
    enum InstallError: Error, LocalizedError, Equatable {
        case unreadable(String)
        case notAnObject
        case hooksNotAnObject
        case stopNotAnArray

        var errorDescription: String? {
            switch self {
            case .unreadable(let why): "The settings file isn't valid JSON (\(why)). Nothing was changed."
            case .notAnObject: "The settings file isn't a JSON object. Nothing was changed."
            case .hooksNotAnObject: "\"hooks\" in the settings file isn't an object. Nothing was changed."
            case .stopNotAnArray: "\"hooks.Stop\" in the settings file isn't a list. Nothing was changed."
            }
        }
    }

    enum Outcome: Equatable {
        case installed(backup: URL?)
        case updated(backup: URL?)
        case alreadyInstalled
        case removed(backup: URL?)
        case notInstalled
    }

    /// Identifies our entry in a settings file.
    static let marker = "/v1/hooks/claude-code"

    let settingsURL: URL

    static var defaultSettingsURL: URL {
        URL.homeDirectory.appending(path: ".claude/settings.json")
    }

    /// The one-line command: forwards the hook JSON from stdin to the app, never fails, never blocks.
    static func command(token: String, port: UInt16) -> String {
        "curl -s -m 2 -X POST -H 'Content-Type: application/json' -H 'X-Voice2Text-Hook: \(token)' --data-binary @- http://127.0.0.1:\(port)\(marker) >/dev/null 2>&1 || true"
    }

    /// The entry added to `hooks.Stop`.
    static func entry(token: String, port: UInt16) -> [String: Any] {
        ["hooks": [["type": "command", "command": command(token: token, port: port), "timeout": 5] as [String: Any]]]
    }

    /// The change as pretty JSON, for the confirmation sheet.
    static func entryJSON(token: String, port: UInt16) -> String {
        serialize(["hooks": ["Stop": [entry(token: token, port: port)]]])
    }

    // MARK: Detection

    var isInstalled: Bool {
        guard let root = try? loadRoot() else { return false }
        return Self.stopGroups(in: root).contains(where: Self.isOurs)
    }

    // MARK: Install / uninstall

    @discardableResult
    func install(token: String, port: UInt16, now: Date = Date()) throws -> Outcome {
        var root = try loadRoot()
        var hooks = try Self.hooksObject(in: root)
        var stop = try Self.stopArray(in: hooks)
        let newEntry = Self.entry(token: token, port: port)

        if let index = stop.firstIndex(where: Self.isOurs) {
            if let existing = stop[index] as? [String: Any], NSDictionary(dictionary: existing).isEqual(to: newEntry) {
                return .alreadyInstalled
            }
            stop[index] = newEntry // same hook, new token / port
            hooks["Stop"] = stop
            root["hooks"] = hooks
            let backup = try backupIfExists(now: now)
            try write(root)
            return .updated(backup: backup)
        }
        stop.append(newEntry)
        hooks["Stop"] = stop
        root["hooks"] = hooks
        let backup = try backupIfExists(now: now)
        try write(root)
        return .installed(backup: backup)
    }

    /// Removes only our entry (and tidies up an emptied `Stop` / `hooks`).
    @discardableResult
    func uninstall(now: Date = Date()) throws -> Outcome {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return .notInstalled }
        var root = try loadRoot()
        var hooks = try Self.hooksObject(in: root)
        let stop = try Self.stopArray(in: hooks)
        guard stop.contains(where: Self.isOurs) else { return .notInstalled }

        let remaining = stop.filter { !Self.isOurs($0) }
        if remaining.isEmpty { hooks["Stop"] = nil } else { hooks["Stop"] = remaining }
        if hooks.isEmpty { root["hooks"] = nil } else { root["hooks"] = hooks }
        let backup = try backupIfExists(now: now)
        try write(root)
        return .removed(backup: backup)
    }

    // MARK: Helpers

    private func loadRoot() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return [:] }
        let data = try Data(contentsOf: settingsURL)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        let object: Any
        do { object = try JSONSerialization.jsonObject(with: data) } catch {
            throw InstallError.unreadable(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else { throw InstallError.notAnObject }
        return root
    }

    private static func hooksObject(in root: [String: Any]) throws -> [String: Any] {
        guard let value = root["hooks"] else { return [:] }
        guard let hooks = value as? [String: Any] else { throw InstallError.hooksNotAnObject }
        return hooks
    }

    private static func stopArray(in hooks: [String: Any]) throws -> [Any] {
        guard let value = hooks["Stop"] else { return [] }
        guard let stop = value as? [Any] else { throw InstallError.stopNotAnArray }
        return stop
    }

    private static func stopGroups(in root: [String: Any]) -> [Any] {
        ((root["hooks"] as? [String: Any])?["Stop"] as? [Any]) ?? []
    }

    /// True if a `Stop` group contains a command that posts to our endpoint.
    private static func isOurs(_ group: Any) -> Bool {
        guard let group = group as? [String: Any], let inner = group["hooks"] as? [Any] else { return false }
        return inner.contains { item in
            ((item as? [String: Any])?["command"] as? String)?.contains(marker) ?? false
        }
    }

    private func backupIfExists(now: Date) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: settingsURL.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = settingsURL.lastPathComponent + ".voice2text-backup-" + formatter.string(from: now)
        let dir = settingsURL.deletingLastPathComponent()
        var backup = dir.appending(path: base)
        var n = 2
        while fm.fileExists(atPath: backup.path) {
            backup = dir.appending(path: base + "-\(n)")
            n += 1
        }
        try fm.copyItem(at: settingsURL, to: backup)
        return backup
    }

    private func write(_ root: [String: Any]) throws {
        try FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((Self.serialize(root) + "\n").utf8).write(to: settingsURL, options: .atomic)
    }

    private static func serialize(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
