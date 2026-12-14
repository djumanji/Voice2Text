import Combine
import SwiftUI

/// Settings → Claude Code: connect the Stop hook, choose which replies go to the watch.
struct ClaudeCodeSection: View {
    @Environment(AppState.self) private var state
    @State private var installed = false
    @State private var confirming: Confirmation?
    @State private var errorMessage: String?

    private let installer = ClaudeHookInstaller(settingsURL: ClaudeHookInstaller.defaultSettingsURL)
    private let refreshTimer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    enum Confirmation: Identifiable {
        case connect, disconnect
        var id: Self { self }
    }

    private var replies: ReplyCenter { state.dictation.replies }

    var body: some View {
        @Bindable var preferences = state.preferences
        Section {
            LabeledContent("Status") {
                Label(installed ? "Connected" : "Not connected",
                      systemImage: installed ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(installed ? .green : .secondary)
                if installed {
                    Button("Disconnect…") { confirming = .disconnect }
                } else {
                    Button("Connect Claude Code…") { confirming = .connect }
                }
            }
            Picker("Send replies to the watch", selection: $preferences.replyForwardMode) {
                ForEach(ReplyForwardMode.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Last reply") {
                if let at = replies.lastReplyAt {
                    Text(at, style: .relative)
                } else {
                    Text("None yet").foregroundStyle(.secondary)
                }
            }
            if let preview = replies.lastReplyPreview {
                Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack {
                Button("Send test reply") { replies.sendTestReply() }
                Text("Pushes a sample reply to the watch queue.").font(.caption).foregroundStyle(.secondary)
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("Claude Code")
        } footer: {
            Text("Claude Code's replies appear on the watch. “After a watch dictation” sends replies that finish within 10 minutes of a dictation pasted into a terminal or editor.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { installed = installer.isInstalled }
        .onReceive(refreshTimer) { _ in installed = installer.isInstalled }
        .sheet(item: $confirming) { action in
            ConfirmSheet(action: action, settingsPath: installer.settingsURL.path,
                         json: ClaudeHookInstaller.entryJSON(token: replies.hookToken, port: state.server.port)) { go in
                confirming = nil
                guard go else { return }
                apply(action)
            }
        }
    }

    private func apply(_ action: Confirmation) {
        errorMessage = nil
        do {
            switch action {
            case .connect: try installer.install(token: replies.hookToken, port: state.server.port)
            case .disconnect: try installer.uninstall()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        installed = installer.isInstalled
    }
}

private struct ConfirmSheet: View {
    let action: ClaudeCodeSection.Confirmation
    let settingsPath: String
    let json: String
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(action == .connect ? "Connect Claude Code" : "Disconnect Claude Code").font(.headline)
            switch action {
            case .connect:
                Text("This adds a Stop hook to \(settingsPath). Everything else in that file is kept, and a backup is saved next to it first. The hook forwards Claude's finished reply to this app on this Mac.")
                ScrollView {
                    Text(json).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(height: 170)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            case .disconnect:
                Text("This removes only the Voice2Text Stop hook from \(settingsPath), after saving a backup. Nothing else is changed.")
            }
            HStack {
                Spacer()
                Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                Button(action == .connect ? "Add hook" : "Remove hook") { done(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
