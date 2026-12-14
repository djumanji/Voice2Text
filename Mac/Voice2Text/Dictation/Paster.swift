import AppKit
import ApplicationServices

/// Accessibility permission (needed to post ⌘V into other apps).
enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads to System Settings → Privacy & Security → Accessibility.
    @discardableResult
    static func requestIfNeeded() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// What happened to a transcript.
enum PasteOutcome: Equatable {
    case pasted
    /// Nothing that takes text had focus, so we didn't paste (the text is on the clipboard).
    case noTextField
    /// Couldn't paste: no Accessibility permission, or the app quit (the text is on the clipboard).
    case failed

    var pasted: Bool { self == .pasted }
}

/// Puts text on the clipboard and pastes it with a synthetic ⌘V.
enum Paster {
    /// Copies `text`, brings `app` forward (if given) and posts ⌘V — unless `onlyIntoTextField`
    /// and the focused element clearly can't take text.
    static func paste(_ text: String, into app: NSRunningApplication?, restoreClipboardAfter: Bool = false,
                      onlyIntoTextField: Bool = false) async -> PasteOutcome {
        let pasteboard = NSPasteboard.general
        let previous = restoreClipboardAfter ? pasteboard.string(forType: .string) : nil
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard Accessibility.isTrusted else { return .failed }

        if let app {
            guard !app.isTerminated else { return .failed }
            guard await activate(app) else { return .failed }
        }

        if onlyIntoTextField, FocusInspector.focus() == .notEditable { return .noTextField }

        postCommandV()

        if restoreClipboardAfter, let previous {
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                // Only restore if nobody replaced our text in the meantime.
                if pasteboard.string(forType: .string) == text {
                    pasteboard.clearContents()
                    pasteboard.setString(previous, forType: .string)
                }
            }
        }
        return .pasted
    }

    /// Activates `app` and waits (≥ 250 ms, up to ~1.5 s) until it is frontmost.
    static func activate(_ app: NSRunningApplication) async -> Bool {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            NSApp.yieldActivation(to: app)
            app.activate(options: [.activateAllWindows])
        }
        try? await Task.sleep(for: .milliseconds(250))
        for attempt in 0 ..< 10 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
            if attempt == 3, let url = app.bundleURL {
                // Fallback for apps that ignore cooperative activation.
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            }
            try? await Task.sleep(for: .milliseconds(125))
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    /// Presses Return in the frontmost app (after a paste, to send / submit).
    static func postReturn() {
        // A hardware-like Return: HID-state source, no modifiers, and an explicit "\r" so terminals that
        // decode keys themselves (Ghostty with Claude Code's enhanced keyboard mode) see a real Enter.
        let source = CGEventSource(stateID: .hidSystemState)
        let key: CGKeyCode = 36 // kVK_Return
        var cr: [UniChar] = [13]
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &cr)
            event.post(tap: .cghidEventTap)
            if down { usleep(15_000) } // a real keypress has a short gap between down and up
        }
    }

    static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9 // kVK_ANSI_V
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
