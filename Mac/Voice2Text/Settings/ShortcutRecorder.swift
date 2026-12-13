import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import SwiftUI

/// Click, then press a key combination. Esc cancels, Delete clears.
///
/// Replaces `KeyboardShortcuts.Recorder`, whose text field never entered recording mode on macOS 27
/// (it showed a text cursor and ignored key presses).
struct ShortcutRecorder: View {
    let name: KeyboardShortcuts.Name

    @State private var shortcut: KeyboardShortcuts.Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Text(label)
                    .font(.body.monospaced())
                    .frame(minWidth: 140)
                    .foregroundStyle(isRecording ? Color.accentColor : .primary)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)

            if shortcut != nil, !isRecording {
                Button("Clear") { set(nil) }
                    .buttonStyle(.borderless)
            }
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { shortcut = KeyboardShortcuts.getShortcut(for: name) }
        .onDisappear(perform: stopRecording)
    }

    private var label: String {
        if isRecording { return "Press shortcut…" }
        return shortcut?.description ?? "Click to record"
    }

    private func toggle() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        hint = nil
        isRecording = true
        // Don't trigger dictation while the user is pressing the current shortcut to change it.
        KeyboardShortcuts.disable(name)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            handle(event)
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording { KeyboardShortcuts.enable(name) }
        isRecording = false
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.type == .keyDown else {
            // Clicking anywhere else cancels; the click itself still goes through.
            stopRecording()
            return event
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch Int(event.keyCode) {
        case kVK_Escape where modifiers.isEmpty:
            stopRecording()
            return nil
        case kVK_Delete where modifiers.isEmpty, kVK_ForwardDelete where modifiers.isEmpty:
            set(nil)
            stopRecording()
            return nil
        default:
            break
        }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let isFunctionKey = functionKeys.contains(Int(event.keyCode))
        guard !modifiers.subtracting(.shift).isEmpty || isFunctionKey,
              let new = KeyboardShortcuts.Shortcut(event: event) else {
            hint = "Add ⌘, ⌥ or ⌃ (or use an F-key)."
            NSSound.beep()
            return nil
        }
        set(new)
        stopRecording()
        return nil
    }

    private func set(_ new: KeyboardShortcuts.Shortcut?) {
        KeyboardShortcuts.setShortcut(new, for: name)
        shortcut = new
        hint = nil
    }
}
