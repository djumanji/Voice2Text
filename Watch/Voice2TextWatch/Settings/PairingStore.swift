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
    }

    private let defaults: UserDefaults

    private(set) var host: String
    private(set) var code: String
    var target: TargetChoice? {
        didSet { defaults.set(try? JSONEncoder().encode(target), forKey: Key.target) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        host = defaults.string(forKey: Key.host) ?? ""
        code = defaults.string(forKey: Key.code) ?? ""
        target = defaults.data(forKey: Key.target).flatMap { try? JSONDecoder().decode(TargetChoice.self, from: $0) }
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
