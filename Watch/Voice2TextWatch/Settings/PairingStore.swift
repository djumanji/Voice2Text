import Foundation
import Observation

/// Mac host, pairing code and last chosen target, persisted in UserDefaults.
@MainActor
@Observable
final class PairingStore {
    private enum Key {
        static let host = "v2t.host"
        static let code = "v2t.code"
        static let target = "v2t.target"
        static let maxMinutes = "v2t.maxMinutes"
    }

    private let defaults: UserDefaults

    private(set) var host: String
    private(set) var code: String
    var target: TargetChoice? {
        didSet { defaults.set(try? JSONEncoder().encode(target), forKey: Key.target) }
    }

    static let maxMinuteChoices = [1, 2, 5, 10]

    /// Safety stop for a recording (1 / 2 / 5 / 10 min, default 5).
    var maxRecordingMinutes: Int {
        didSet { defaults.set(maxRecordingMinutes, forKey: Key.maxMinutes) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        host = defaults.string(forKey: Key.host) ?? ""
        code = defaults.string(forKey: Key.code) ?? ""
        let saved = defaults.integer(forKey: Key.maxMinutes)
        maxRecordingMinutes = Self.maxMinuteChoices.contains(saved) ? saved : 5
        target = defaults.data(forKey: Key.target).flatMap { try? JSONDecoder().decode(TargetChoice.self, from: $0) }
        // Paired from the Mac at install time (launch arguments -v2t.host / -v2t.code): keep them.
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if args[Key.host] != nil || args[Key.code] != nil {
            defaults.set(host, forKey: Key.host)
            defaults.set(code, forKey: Key.code)
        }
    }

    var isConfigured: Bool { MacEndpoint(host: host, token: code) != nil && Self.isValidCode(code) }

    static func isValidCode(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isASCII) && code.allSatisfy(\.isNumber)
    }

    func save(host: String, code: String) {
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.code = code
        defaults.set(self.host, forKey: Key.host)
        defaults.set(code, forKey: Key.code)
    }

    func makeClient() -> MacClient? {
        guard isConfigured, let endpoint = MacEndpoint(host: host, token: code) else { return nil }
        return MacClient(endpoint: endpoint)
    }
}
