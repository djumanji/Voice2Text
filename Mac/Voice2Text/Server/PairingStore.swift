import Foundation

/// The 6-digit pairing code the watch sends as X-Voice2Text-Token.
/// Generated on first launch, kept in UserDefaults until regenerated.
@Observable
final class PairingStore {
    private static let key = "pairingCode"

    private(set) var code: String

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: Self.key), Self.isValid(saved) {
            code = saved
        } else {
            code = Self.makeCode()
            defaults.set(code, forKey: Self.key)
        }
    }

    func regenerate() {
        var next = Self.makeCode()
        while next == code { next = Self.makeCode() }
        code = next
        defaults.set(code, forKey: Self.key)
    }

    nonisolated static func makeCode() -> String {
        String(format: "%06d", Int.random(in: 0 ... 999_999))
    }

    nonisolated static func isValid(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isASCIIDigit)
    }
}

private extension Character {
    nonisolated var isASCIIDigit: Bool { isASCII && isNumber }
}
