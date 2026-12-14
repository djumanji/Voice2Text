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

/// Watches one modifier key: hold it to talk, or tap it to start / stop.
///
/// Modifier-only keys can't be registered as normal hotkeys, so this uses NSEvent monitors
/// (global ones need the Accessibility permission, which pasting needs anyway).
/// Using the key as part of a combination (⌥E, ⌥⌘V…) never triggers dictation.
final class ModifierShortcutMonitor {
    /// Held this long without another key → push-to-talk starts. Released sooner → a tap.
    static let holdDelay: TimeInterval = 0.25
    /// Set while Settings is recording a new shortcut, so pressing the key doesn't start dictation.
    nonisolated(unsafe) static var isPaused = false

    var key: ModifierKey? {
        didSet { reset() }
    }
    var onTap: () -> Void = {}
    var onHoldStart: () -> Void = {}
    var onHoldEnd: () -> Void = {}
    /// The key was combined with another key after push-to-talk had started: discard the recording.
    var onHoldCancelled: () -> Void = {}

    private var monitors: [Any] = []
    private var isDown = false
    private var holding = false
    private var chorded = false
    private var holdTimer: Timer?

    func start() {
        guard monitors.isEmpty else { return }
        let flags: (NSEvent) -> Void = { [weak self] event in self?.handleFlags(event) }
        let keyDown: (NSEvent) -> Void = { [weak self] _ in self?.handleOtherInput() }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: keyDown) { monitors.append(m) }
        // Global monitors don't see events sent to our own windows.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: { keyDown($0); return $0 }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        reset()
    }

    private func reset() {
        holdTimer?.invalidate()
        holdTimer = nil
        isDown = false
        holding = false
        chorded = false
    }

    private func handleFlags(_ event: NSEvent) {
        guard let key, !Self.isPaused else { return }
        if event.keyCode == key.keyCode {
            let down = key.isDown(in: event.modifierFlags)
            if down, !isDown { pressed(otherModifiers: otherModifiers(event.modifierFlags, besides: key)) }
            else if !down, isDown { released() }
        } else if isDown {
            // Another modifier joined in (e.g. ⌥ + ⌘): it's a shortcut, not dictation.
            handleOtherInput()
        }
    }

    private func pressed(otherModifiers: Bool) {
        isDown = true
        chorded = otherModifiers
        guard !chorded else { return }
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.holdDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isDown, !self.chorded else { return }
                self.holding = true
                self.onHoldStart()
            }
        }
    }

    private func released() {
        holdTimer?.invalidate()
        holdTimer = nil
        let wasHolding = holding, wasChorded = chorded
        isDown = false
        holding = false
        chorded = false
        if wasHolding { onHoldEnd() }
        else if !wasChorded { onTap() }
    }

    private func handleOtherInput() {
        guard isDown, !chorded else { return }
        chorded = true
        holdTimer?.invalidate()
        holdTimer = nil
        if holding {
            holding = false
            onHoldCancelled()
        }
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
