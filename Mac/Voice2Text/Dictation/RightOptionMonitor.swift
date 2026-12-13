import AppKit
import Carbon.HIToolbox

/// Hold the right ⌥ key to talk, release it to stop (like Spokenly / SuperWhisper).
///
/// Modifier-only keys can't be registered as normal hotkeys, so this watches modifier changes with
/// NSEvent monitors (global ones need the Accessibility permission, which pasting needs anyway).
/// If another key is pressed while right ⌥ is down (e.g. ⌥E to type é), the recording is discarded.
final class RightOptionMonitor {
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    var onChord: () -> Void = {}

    private var monitors: [Any] = []
    private var isDown = false

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard monitors.isEmpty else { return }
        let flags: (NSEvent) -> Void = { [weak self] event in self?.handleFlags(event) }
        let keyDown: (NSEvent) -> Void = { [weak self] _ in self?.handleKeyDown() }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keyDown) { monitors.append(m) }
        // Global monitors don't see events sent to our own windows.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keyDown($0); return $0 }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isDown = false
    }

    private func handleFlags(_ event: NSEvent) {
        guard event.keyCode == UInt16(kVK_RightOption) else {
            // Another modifier joined in (e.g. right ⌥ + ⌘): it's a shortcut, not push-to-talk.
            if isDown, !event.modifierFlags.intersection([.command, .control, .shift]).isEmpty { chord() }
            return
        }
        let down = event.modifierFlags.contains(.option)
        if down, !isDown {
            isDown = true
            onPress()
        } else if !down, isDown {
            isDown = false
            onRelease()
        }
    }

    private func handleKeyDown() {
        if isDown { chord() }
    }

    private func chord() {
        isDown = false
        onChord()
    }
}
