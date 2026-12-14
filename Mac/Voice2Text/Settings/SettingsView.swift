import AVFoundation
import Combine
import KeyboardShortcuts
import SwiftUI

/// Hotkey, clipboard, permissions and the watch connection details.
struct SettingsView: View {
    @Environment(AppState.self) private var state
    @State private var accessibilityTrusted = Accessibility.isTrusted
    @State private var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var addresses = NetworkInfo.lanIPv4Addresses

    private let refreshTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var preferences = state.preferences
        Form {
            Section("Recording display") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(OverlayStyle.allCases) { style in
                        Button {
                            preferences.overlayStyle = style
                            state.previewOverlay(style)
                        } label: {
                            VStack(spacing: 6) {
                                OverlayStylePreview(style: style)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(preferences.overlayStyle == style ? Color.accentColor : .secondary.opacity(0.3),
                                                          lineWidth: preferences.overlayStyle == style ? 3 : 1)
                                    )
                                Text(style.title)
                                    .font(.callout.weight(preferences.overlayStyle == style ? .semibold : .regular))
                                    .foregroundStyle(preferences.overlayStyle == style ? .primary : .secondary)
                            }
                            // The preview ignores clicks, so make the whole tile the click target.
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            Section("Dictation") {
                LabeledContent("Dictation shortcut") {
                    ShortcutRecorder(name: .toggleDictation, modifierShortcut: $preferences.modifierShortcut)
                }
                Text("Click, then press a key combination (e.g. ⌥Space) or a single key like Option on its own. Hold it while you speak and let go to paste. Double-tap it to lock recording on (hands-free), then tap once to stop. A single key needs the Accessibility permission.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Restore the previous clipboard after pasting", isOn: $preferences.restoreClipboard)
                Text("Off: the transcript stays on the clipboard. Watch dictations always stay on the clipboard.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Play start/stop sounds", isOn: $preferences.playSounds)
                Toggle("Reduce background noise (Mac mic)", isOn: $preferences.reduceNoise)
                Text("Apple's voice processing, as in FaceTime. Adds about 1 second before recording starts, and turns other audio down slightly while you dictate. \"Skip non-speech audio\" below already handles most noise.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Skip non-speech audio", isOn: $preferences.trimNonSpeech)
                Text("Cuts noise and long pauses out of recordings (Mac and watch) before transcribing, so the model doesn't invent words from noise.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show the transcript after each dictation", isOn: $preferences.showTranscriptAfterDictation)
                Text("Appears in the recording display for a few seconds with a Copy button. When there's no text field to paste into, it always appears and stays longer.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show Voice2Text in the Dock", isOn: $preferences.showInDock)
            }

            Section {
                ForEach(preferences.returnApps, id: \.self) { id in
                    HStack(spacing: 8) {
                        if let icon = MenuAppIcons.small(id) { Image(nsImage: icon) }
                        Text(InstalledApps.name(for: id) ?? id)
                        Spacer()
                        Button {
                            preferences.returnApps.removeAll { $0 == id }
                        } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain)
                            .help("Don't press Return in this app")
                    }
                }
                Menu("Add app…") {
                    let running = state.tracker.runningApps().filter { !preferences.returnApps.contains($0.bundleId) }
                    if !running.isEmpty {
                        Section("Open apps") {
                            ForEach(running, id: \.bundleId) { app in
                                Button(app.name) { preferences.returnApps.append(app.bundleId) }
                            }
                        }
                    }
                    Section("All apps") {
                        ForEach(InstalledApps.all.filter { !preferences.returnApps.contains($0.bundleId) }, id: \.bundleId) { app in
                            Button(app.name) { preferences.returnApps.append(app.bundleId) }
                        }
                    }
                }
                .fixedSize()
            } header: {
                Text("Press Return after pasting")
            } footer: {
                Text("Sends the message or submits the prompt (e.g. Claude Code in a terminal, Slack, Messages). In a plain shell, Return runs what you said as a command. Anywhere else, end with “press enter” to send once.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Voice routing") {
                Toggle("Route by saying the app name", isOn: $preferences.voiceRouting)
                Text("Say where it goes: “Slack, running ten minutes late”, “Paste into Slack: …”, or end with “…, send it to Notes”. Any app's own name works; below, pick which app a word means. Apps that aren't open are opened first. Works for the Mac shortcut and the watch.")
                    .font(.caption).foregroundStyle(.secondary)
                if preferences.voiceRouting {
                    HStack(spacing: 10) {
                        Text("Word you say").frame(width: 150, alignment: .leading)
                        Text("App").padding(.leading, 26)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    ForEach($preferences.voiceAliases) { $alias in
                        HStack(spacing: 10) {
                            TextField("Word you say", text: $alias.phrase, prompt: Text("e.g. chat"))
                                .labelsHidden()
                                .multilineTextAlignment(.leading)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 150)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            AppPicker(bundleId: $alias.bundleId, appName: $alias.appName)
                            if alias.bundleId.map({ InstalledApps.name(for: $0) == nil }) ?? false {
                                Text("Not installed").font(.caption).foregroundStyle(.orange)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                preferences.voiceAliases.removeAll { $0.id == alias.id }
                            } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                                .help("Remove")
                        }
                    }
                    HStack {
                        Button("Add word") { preferences.voiceAliases.append(.init(phrase: "", appName: "")) }
                        Button("Reset to defaults") { preferences.voiceAliases = VoiceRouter.defaultAliases }
                    }
                }
            }

            Section("Permissions") {
                LabeledContent("Microphone") {
                    PermissionBadge(granted: micStatus == .authorized,
                                    text: micStatusText)
                    if micStatus == .notDetermined {
                        Button("Allow…") {
                            Task {
                                _ = await MicRecorder.requestPermission()
                                micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
                            }
                        }
                    } else if micStatus != .authorized {
                        Button("Open Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                    }
                }
                LabeledContent("Accessibility (to paste)") {
                    PermissionBadge(granted: accessibilityTrusted, text: accessibilityTrusted ? "Allowed" : "Not allowed")
                    if !accessibilityTrusted {
                        Button("Allow…") {
                            Accessibility.requestIfNeeded()
                            Accessibility.openSettings()
                        }
                    }
                }
            }

            ClaudeCodeSection()

            Section {
                LabeledContent("Status", value: serverStatus)
                LabeledContent("Host name") { Copyable(NetworkInfo.bonjourHostName) }
                LabeledContent("IP address") { Copyable(addresses.first ?? "Not connected") }
                if addresses.count > 1 {
                    LabeledContent("Other addresses", value: addresses.dropFirst().joined(separator: ", "))
                }
                LabeledContent("Port") { Copyable(String(state.server.port)) }
                LabeledContent("Pairing code") {
                    Copyable(state.pairing.code)
                        .font(.title3.monospacedDigit().weight(.semibold))
                    Button("Regenerate") { state.pairing.regenerate() }
                }
            } header: {
                Text("Apple Watch")
            } footer: {
                Text("On the watch, enter the host name (or IP), the port and the pairing code. Regenerating the code disconnects the watch until you enter the new one.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(refreshTimer) { _ in
            accessibilityTrusted = Accessibility.isTrusted
            micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
            addresses = NetworkInfo.lanIPv4Addresses
        }
    }

    private var micStatusText: String {
        switch micStatus {
        case .authorized: "Allowed"
        case .notDetermined: "Not asked yet"
        default: "Denied"
        }
    }

    private var serverStatus: String {
        switch state.server.state {
        case .running: "Listening"
        case .starting: "Starting…"
        case .stopped: "Stopped"
        case .failed(let message): "Failed: \(message)"
        }
    }
}

private struct PermissionBadge: View {
    let granted: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(granted ? .green : .orange)
    }
}

private struct Copyable: View {
    let value: String
    init(_ value: String) { self.value = value }

    var body: some View {
        Text(value)
            .textSelection(.enabled)
            .contextMenu {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                }
            }
    }
}
