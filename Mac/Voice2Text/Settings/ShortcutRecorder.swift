import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import SwiftUI

/// Click, then press either a key combination (⌥Space) or a single modifier key on its own (Option).
/// Esc cancels, Delete clears. Recording one kind replaces the other.
///
/// Replaces `KeyboardShortcuts.Recorder`, whose text field never entered recording mode on macOS 27
/// (it showed a text cursor and ignored key presses) and can't record a lone modifier key.
struct ShortcutRecorder: View {
    let name: KeyboardShortcuts.Name
    @Binding var modifierShortcut: ModifierKey?

    @State private var combo: KeyboardShortcuts.Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var hint: String?
    /// A lone modifier that went down with nothing else; becomes the shortcut if released alone.
    @State private var pendingModifier: ModifierKey?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Text(label)
                    .font(.body.monospaced())
                    .frame(minWidth: 160)
                    .foregroundStyle(isRecording ? Color.accentColor : .primary)
            }
            .buttonStyle(.bordered)

            if hasShortcut, !isRecording {
                Button("Clear") { setCombo(nil); modifierShortcut = nil }
                    .buttonStyle(.borderless)
            }
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { combo = KeyboardShortcuts.getShortcut(for: name) }
        .onDisappear(perform: stopRecording)
    }

    private var hasShortcut: Bool { combo != nil || modifierShortcut != nil }

    private var label: String {
        if isRecording { return pendingModifier?.title ?? "Press shortcut…" }
        let parts = [modifierShortcut?.title, combo?.description].compactMap(\.self)
        return parts.isEmpty ? "Click to record" : parts.joined(separator: "  or  ")
    }

    private func toggle() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        hint = nil
        pendingModifier = nil
        isRecording = true
        // Don't trigger dictation while the user presses the current shortcut to change it.
        KeyboardShortcuts.disable(name)
        ModifierShortcutMonitor.isPaused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { event in
            handle(event)
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording {
            KeyboardShortcuts.enable(name)
            ModifierShortcutMonitor.isPaused = false
        }
        isRecording = false
        pendingModifier = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .flagsChanged:
            handleModifier(event)
            return nil
        case .keyDown:
            pendingModifier = nil
            return handleKey(event)
        default:
            // Clicking anywhere else cancels; the click itself still goes through.
            stopRecording()
            return event
        }
    }

    /// A single modifier pressed and released with nothing else → that key is the shortcut.
    private func handleModifier(_ event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        if let key = ModifierKey(keyCode: event.keyCode), key.isDown(in: event.modifierFlags) {
            // Only a lone key counts; pressing a second modifier means a combination is coming.
            pendingModifier = held.subtracting(Self.flag(for: key)).isEmpty ? key : nil
        } else if let pending = pendingModifier, event.keyCode == pending.keyCode {
            setModifier(pending)
            stopRecording()
        } else if held.isEmpty {
            pendingModifier = nil
        } else {
            pendingModifier = nil
        }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch Int(event.keyCode) {
        case kVK_Escape where modifiers.isEmpty:
            stopRecording()
            return nil
        case kVK_Delete where modifiers.isEmpty, kVK_ForwardDelete where modifiers.isEmpty:
            setCombo(nil)
            modifierShortcut = nil
            stopRecording()
            return nil
        default:
            break
        }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        guard !modifiers.subtracting(.shift).isEmpty || functionKeys.contains(Int(event.keyCode)),
              let new = KeyboardShortcuts.Shortcut(event: event) else {
            hint = "Add ⌘, ⌥ or ⌃, or press a modifier key on its own."
            NSSound.beep()
            return nil
        }
        setCombo(new)
        modifierShortcut = nil
        stopRecording()
        return nil
    }

    private func setCombo(_ new: KeyboardShortcuts.Shortcut?) {
        KeyboardShortcuts.setShortcut(new, for: name)
        combo = new
        hint = nil
    }

    private func setModifier(_ key: ModifierKey) {
        setCombo(nil)
        modifierShortcut = key
    }

    private static func flag(for key: ModifierKey) -> NSEvent.ModifierFlags {
        switch key {
        case .leftOption, .rightOption: .option
        case .leftCommand, .rightCommand: .command
        case .leftControl, .rightControl: .control
        case .function: .function
        }
    }
}
