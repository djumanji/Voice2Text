import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Press to start, press again to stop. Hold it down for push-to-talk.
    static let toggleDictation = Self("toggleDictation", default: .init(.space, modifiers: [.option]))
    /// Esc while recording on the Mac: throw the recording away. Only registered while recording,
    /// so Esc works normally the rest of the time (and isn't passed to the app while it is).
    static let cancelDictation = Self("cancelDictation", default: .init(.escape))
}

/// Small user settings stored in UserDefaults.
@Observable
final class Preferences {
    private enum Key {
        static let restoreClipboard = "restoreClipboard"
        static let lastUsedBundleId = "lastUsedBundleId"
        static let playSounds = "playSounds"
        static let overlayStyle = "overlayStyle"
        static let holdRightOptionToTalk = "holdRightOptionToTalk" // legacy (bool)
        static let modifierShortcut = "modifierShortcut"
        static let showInDock = "showInDock"
        static let showTranscriptAfterDictation = "showTranscriptAfterDictation"
        static let reduceNoise = "reduceNoise"
        static let trimNonSpeech = "trimNonSpeech"
        static let defaultStyle = "defaultStyle"
        static let appStyles = "appStyles"
        static let styleOverride = "styleOverride"
        static let voiceRouting = "voiceRouting"
        static let returnApps = "returnApps"
        static let voiceAliases = "voiceAliases"
        static let replyForwardMode = "replyForwardMode"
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

    /// After each dictation, show the transcript in the recording display for a few seconds (with Copy).
    var showTranscriptAfterDictation: Bool {
        didSet { defaults.set(showTranscriptAfterDictation, forKey: Key.showTranscriptAfterDictation) }
    }

    /// Apple voice processing on the Mac mic (noise suppression, echo cancellation).
    var reduceNoise: Bool {
        didSet { defaults.set(reduceNoise, forKey: Key.reduceNoise) }
    }

    /// Cut non-speech parts (noise, pauses) out of recordings before transcribing (Mac and watch).
    /// Style for apps without their own (Settings → Styles).
    var defaultStyle: TextStyle {
        didSet { defaults.set(defaultStyle.rawValue, forKey: Key.defaultStyle) }
    }

    /// Per-app styles: bundle id → style.
    var appStyles: [String: TextStyle] {
        didSet { defaults.set(appStyles.mapValues(\.rawValue), forKey: Key.appStyles) }
    }

    /// Quick switch (menu bar / overlay): one style for every app until set back to Automatic (nil).
    var styleOverride: TextStyle? {
        didSet { defaults.set(styleOverride?.rawValue, forKey: Key.styleOverride) }
    }

    /// The style for a dictation going to `bundleId`.
    func style(for bundleId: String?) -> TextStyle {
        if let styleOverride { return styleOverride }
        if let bundleId, let style = appStyles[bundleId] { return style }
        return defaultStyle
    }

    /// True if any dictation could get rewritten (worth warming up the model when recording starts).
    var anyStyleInUse: Bool {
        (styleOverride ?? defaultStyle) != .asIs || appStyles.values.contains { $0 != .asIs }
    }

    var trimNonSpeech: Bool {
        didSet { defaults.set(trimNonSpeech, forKey: Key.trimNonSpeech) }
    }

    /// Route a dictation by saying the app name first ("Slack, running late").
    /// Apps where Return is pressed after pasting (send the message / submit the prompt).
    var returnApps: [String] {
        didSet { defaults.set(returnApps, forKey: Key.returnApps) }
    }

    var voiceRouting: Bool {
        didSet { defaults.set(voiceRouting, forKey: Key.voiceRouting) }
    }

    var voiceAliases: [VoiceRouter.Alias] {
        didSet { defaults.set(try? JSONEncoder().encode(voiceAliases), forKey: Key.voiceAliases) }
    }

    /// Which Claude Code replies go to the watch (Settings → Claude Code).
    var replyForwardMode: ReplyForwardMode {
        didSet { defaults.set(replyForwardMode.rawValue, forKey: Key.replyForwardMode) }
    }

    /// Show the app in the Dock and ⌘-Tab (off: menu bar only).
    var showInDock: Bool {
        didSet { defaults.set(showInDock, forKey: Key.showInDock) }
    }

    /// A single modifier key used as the dictation shortcut (hold to talk, tap to start/stop), or nil.
    var modifierShortcut: ModifierKey? {
        didSet { defaults.set(modifierShortcut?.rawValue ?? "none", forKey: Key.modifierShortcut) }
    }

    /// Target of the last watch dictation, returned by /v1/apps.
    var lastUsedBundleId: String? {
        didSet { defaults.set(lastUsedBundleId, forKey: Key.lastUsedBundleId) }
    }

    /// Older words were typed app names: attach the matching app (a default's, or an installed one by name).
    private static func withPickedApp(_ alias: VoiceRouter.Alias) -> VoiceRouter.Alias {
        guard alias.bundleId == nil, !alias.appName.isEmpty else { return alias }
        var alias = alias
        if let known = VoiceRouter.defaultAliases.first(where: { $0.appName.caseInsensitiveCompare(alias.appName) == .orderedSame }) {
            alias.bundleId = known.bundleId
        } else if let installed = InstalledApps.all.first(where: { $0.name.caseInsensitiveCompare(alias.appName) == .orderedSame })
                    ?? InstalledApps.all.first(where: { $0.name.localizedCaseInsensitiveContains(alias.appName) }) {
            // Exact name, else a loose match: "Chrome" → Google Chrome, "Whatsapp" → WhatsApp.
            alias.bundleId = installed.bundleId
            alias.appName = installed.name
        }
        return alias
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restoreClipboard = defaults.bool(forKey: Key.restoreClipboard)
        playSounds = defaults.object(forKey: Key.playSounds) as? Bool ?? true
        lastUsedBundleId = defaults.string(forKey: Key.lastUsedBundleId)
        overlayStyle = defaults.string(forKey: Key.overlayStyle).flatMap(OverlayStyle.init(rawValue:)) ?? .panel
        voiceRouting = defaults.object(forKey: Key.voiceRouting) as? Bool ?? true
        // Empty by default: the watch has an Enter button after each dictation instead.
        returnApps = defaults.stringArray(forKey: Key.returnApps) ?? []
        voiceAliases = (defaults.data(forKey: Key.voiceAliases)
            .flatMap { try? JSONDecoder().decode([VoiceRouter.Alias].self, from: $0) } ?? VoiceRouter.defaultAliases)
            .map(Self.withPickedApp)
        replyForwardMode = defaults.string(forKey: Key.replyForwardMode).flatMap(ReplyForwardMode.init(rawValue:)) ?? .afterWatchDictation
        showInDock = defaults.object(forKey: Key.showInDock) as? Bool ?? true
        // Off by default: voice processing adds ~1.2 s before the mic starts.
        reduceNoise = defaults.object(forKey: Key.reduceNoise) as? Bool ?? false
        trimNonSpeech = defaults.object(forKey: Key.trimNonSpeech) as? Bool ?? true
        defaultStyle = defaults.string(forKey: Key.defaultStyle).flatMap(TextStyle.init(rawValue:)) ?? .asIs
        appStyles = (defaults.dictionary(forKey: Key.appStyles) as? [String: String] ?? [:]).compactMapValues(TextStyle.init(rawValue:))
        styleOverride = defaults.string(forKey: Key.styleOverride).flatMap(TextStyle.init(rawValue:))
        showTranscriptAfterDictation = defaults.object(forKey: Key.showTranscriptAfterDictation) as? Bool ?? true
        if let stored = defaults.string(forKey: Key.modifierShortcut) {
            modifierShortcut = ModifierKey(rawValue: stored)
        } else {
            // Default (and migration from the old on/off "hold right ⌥" setting): right ⌥.
            let legacyOn = defaults.object(forKey: Key.holdRightOptionToTalk) as? Bool ?? true
            modifierShortcut = legacyOn ? .rightOption : nil
        }
    }
}
