import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Press to start, press again to stop. Hold it down for push-to-talk.
    static let toggleDictation = Self("toggleDictation", default: .init(.space, modifiers: [.option]))
}

/// Small user settings stored in UserDefaults.
@Observable
final class Preferences {
    private enum Key {
        static let restoreClipboard = "restoreClipboard"
        static let lastUsedBundleId = "lastUsedBundleId"
        static let playSounds = "playSounds"
        static let overlayStyle = "overlayStyle"
        static let holdRightOptionToTalk = "holdRightOptionToTalk"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// After a Mac dictation is pasted, put the previous clipboard back.
    /// Off by default: the transcript stays on the clipboard. Watch dictations always keep it (API.md).
    var restoreClipboard: Bool {
        didSet { defaults.set(restoreClipboard, forKey: Key.restoreClipboard) }
    }

    var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Key.playSounds) }
    }

    /// How the recording overlay looks (or `.none` to hide it).
    var overlayStyle: OverlayStyle {
        didSet { defaults.set(overlayStyle.rawValue, forKey: Key.overlayStyle) }
    }

    /// Hold the right ⌥ key to talk; release to stop and paste.
    var holdRightOptionToTalk: Bool {
        didSet { defaults.set(holdRightOptionToTalk, forKey: Key.holdRightOptionToTalk) }
    }

    /// Target of the last watch dictation, returned by /v1/apps.
    var lastUsedBundleId: String? {
        didSet { defaults.set(lastUsedBundleId, forKey: Key.lastUsedBundleId) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restoreClipboard = defaults.bool(forKey: Key.restoreClipboard)
        playSounds = defaults.object(forKey: Key.playSounds) as? Bool ?? true
        lastUsedBundleId = defaults.string(forKey: Key.lastUsedBundleId)
        overlayStyle = defaults.string(forKey: Key.overlayStyle).flatMap(OverlayStyle.init(rawValue:)) ?? .panel
        holdRightOptionToTalk = defaults.object(forKey: Key.holdRightOptionToTalk) as? Bool ?? true
    }
}
