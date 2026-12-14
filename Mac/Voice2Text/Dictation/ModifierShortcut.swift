import AppKit
import Carbon.HIToolbox

/// A single modifier key used on its own as the dictation shortcut (e.g. right ⌥).
enum ModifierKey: String, CaseIterable, Identifiable {
    case leftOption, rightOption, leftCommand, rightCommand, leftControl, rightControl, function

    var id: String { rawValue }

    var keyCode: UInt16 {
        let code = switch self {
        case .leftOption: kVK_Option
        case .rightOption: kVK_RightOption
        case .leftCommand: kVK_Command
        case .rightCommand: kVK_RightCommand
        case .leftControl: kVK_Control
        case .rightControl: kVK_RightControl
        case .function: kVK_Function
        }
        return UInt16(code)
    }

    var title: String {
        switch self {
        case .leftOption: "Left ⌥ Option"
        case .rightOption: "Right ⌥ Option"
        case .leftCommand: "Left ⌘ Command"
        case .rightCommand: "Right ⌘ Command"
        case .leftControl: "Left ⌃ Control"
        case .rightControl: "Right ⌃ Control"
        case .function: "fn"
        }
    }

    init?(keyCode: UInt16) {
        guard let key = Self.allCases.first(where: { $0.keyCode == keyCode }) else { return nil }
        self = key
    }

    /// Whether this exact key (left vs right) is held, from the device-specific bits of the event flags.
    func isDown(in flags: NSEvent.ModifierFlags) -> Bool {
        let raw = flags.rawValue
        switch self {
        case .leftOption: return raw & UInt(NX_DEVICELALTKEYMASK) != 0
        case .rightOption: return raw & UInt(NX_DEVICERALTKEYMASK) != 0
        case .leftCommand: return raw & UInt(NX_DEVICELCMDKEYMASK) != 0
        case .rightCommand: return raw & UInt(NX_DEVICERCMDKEYMASK) != 0
        case .leftControl: return raw & UInt(NX_DEVICELCTLKEYMASK) != 0
        case .rightControl: return raw & UInt(NX_DEVICERCTLKEYMASK) != 0
        case .function: return flags.contains(.function)
        }
    }
}

/// Watches one modifier key and reports raw press / release, plus "chord" when the key is used
/// together with another key (⌥E, ⌥⌘V…) so the caller can throw away a recording it started on press.
///
/// Modifier-only keys can't be registered as normal hotkeys, so this uses NSEvent monitors
/// (global ones need the Accessibility permission, which pasting needs anyway).
/// Recording starts on press, with no hold delay, so dictation feels instant.
final class ModifierShortcutMonitor {
    /// Set while Settings is recording a new shortcut, so pressing the key doesn't start dictation.
    nonisolated(unsafe) static var isPaused = false

    var key: ModifierKey? {
        didSet { reset() }
    }
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    /// The key was combined with another key while held. `onRelease` is not sent for this press.
    var onChord: () -> Void = {}

    private var monitors: [Any] = []
    private var isDown = false
    private var chorded = false

    func start() {
        guard monitors.isEmpty else { return }
        let flags: (NSEvent) -> Void = { [weak self] event in self?.handleFlags(event) }
        let other: (NSEvent) -> Void = { [weak self] _ in self?.handleOtherInput() }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: other) { monitors.append(m) }
        // Global monitors don't see events sent to our own windows.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        // Keys only: clicks on our own windows (e.g. the style chip mid-dictation) aren't ⌥-click combinations.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { other($0); return $0 }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        reset()
    }

    private func reset() {
        isDown = false
        chorded = false
    }

    private func handleFlags(_ event: NSEvent) {
        guard let key, !Self.isPaused else { return }
        if event.keyCode == key.keyCode {
            let down = key.isDown(in: event.modifierFlags)
            if down, !isDown {
                isDown = true
                chorded = otherModifiers(event.modifierFlags, besides: key)
                if !chorded { onPress() }
            } else if !down, isDown {
                isDown = false
                if !chorded { onRelease() }
                chorded = false
            }
        } else if isDown {
            // Another modifier joined in (e.g. ⌥ + ⌘): it's a shortcut, not dictation.
            handleOtherInput()
        }
    }

    private func handleOtherInput() {
        guard isDown, !chorded else { return }
        chorded = true
        onChord()
    }

    private func otherModifiers(_ flags: NSEvent.ModifierFlags, besides key: ModifierKey) -> Bool {
        var others = flags.intersection([.command, .option, .control, .shift, .function])
        switch key {
        case .leftOption, .rightOption: others.remove(.option)
        case .leftCommand, .rightCommand: others.remove(.command)
        case .leftControl, .rightControl: others.remove(.control)
        case .function: others.remove(.function)
        }
        return !others.isEmpty
    }
}
