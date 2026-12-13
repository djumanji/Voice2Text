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

/// Puts text on the clipboard and pastes it with a synthetic ⌘V.
enum Paster {
    /// Copies `text`, brings `app` forward (if given) and posts ⌘V.
    /// Returns false when the text was only copied (no Accessibility permission, app gone, …).
    static func paste(_ text: String, into app: NSRunningApplication?, restoreClipboardAfter: Bool = false) async -> Bool {
        let pasteboard = NSPasteboard.general
        let previous = restoreClipboardAfter ? pasteboard.string(forType: .string) : nil
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard Accessibility.isTrusted else { return false }

        if let app {
            guard !app.isTerminated else { return false }
            guard await activate(app) else { return false }
        }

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
        return true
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
