import Foundation
import OSLog

/// Receives Claude Code's Stop-hook calls, decides whether the reply goes to the watch, and queues it.
@Observable
final class ReplyCenter {
    let store = ReplyStore()
    let hookToken: String
    /// When the last reply arrived from Claude Code (or the test button), for Settings.
    private(set) var lastReplyAt: Date?
    private(set) var lastReplyPreview: String?
    /// The most recent dictation from the watch (starts the forwarding window).
    private(set) var lastWatchDictation: ReplyForwardingPolicy.WatchDictation?

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let transcriptRoot: URL
    @ObservationIgnored private var seen: [String] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Replies")

    init(preferences: Preferences, defaults: UserDefaults = .standard, transcriptRoot: URL? = nil) {
        self.preferences = preferences
        hookToken = HookTokenStore.token(defaults: defaults)
        var root = transcriptRoot ?? ClaudeTranscript.defaultRoot
        #if DEBUG
        // `-replyTranscriptRoot <dir>` lets a test instance read synthetic transcripts.
        if transcriptRoot == nil, let override = defaults.string(forKey: "replyTranscriptRoot"), !override.isEmpty {
            root = URL(fileURLWithPath: override)
        }
        #endif
        self.transcriptRoot = root
    }

    /// Called when a dictation from the watch was delivered.
    func noteWatchDictation(bundleId: String?, at date: Date = Date()) {
        lastWatchDictation = .init(date: date, bundleId: bundleId)
    }

    /// Pushes a sample reply to the watch queue (Settings → Send test reply).
    func sendTestReply() {
        let markdown = "This is a **test reply** from Voice2Text. If you can read it on your watch, replies are working."
        let output = ReplyFormatter.format(markdown)
        push(ReplyItem(title: "Claude · Test", text: output.text, speech: output.speech))
    }

    // MARK: Hook

    /// The hook's JSON. Returns immediately; the transcript is read in the background.
    func receiveHook(_ body: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return }
        let session = object["session_id"] as? String ?? ""
        let cwd = object["cwd"] as? String
        let inline = (object["last_assistant_message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = object["transcript_path"] as? String
        let root = transcriptRoot
        Task {
            var text = inline.flatMap { $0.isEmpty ? nil : $0 }
            var sourceId: String?
            if text == nil, let path {
                if ClaudeTranscript.isAllowed(path: path, root: root) {
                    // The transcript can lag the hook by a moment: try a few times.
                    for attempt in 0 ..< 4 {
                        if attempt > 0 { try? await Task.sleep(for: .milliseconds(300)) }
                        let reply = await Task.detached { ClaudeTranscript.lastReply(atPath: path) }.value
                        if let reply { text = reply.text; sourceId = reply.sourceId; break }
                    }
                } else {
                    log.notice("Ignored a transcript path outside ~/.claude/projects")
                }
            }
            guard let text else { return }
            accept(markdown: text, session: session, sourceId: sourceId, cwd: cwd)
        }
    }

    /// Formats, de-duplicates and (per the setting) queues a reply.
    func accept(markdown: String, session: String, sourceId: String?, cwd: String?, now: Date = Date()) {
        let key = "\(session)|\(sourceId ?? String(markdown.hashValue))"
        guard !seen.contains(key) else { return }
        seen.append(key)
        if seen.count > 50 { seen.removeFirst(seen.count - 50) }

        lastReplyAt = now
        let output = ReplyFormatter.format(markdown)
        lastReplyPreview = String(output.text.prefix(80))
        guard ReplyForwardingPolicy.shouldForward(mode: preferences.replyForwardMode,
                                                  lastWatchDictation: lastWatchDictation, now: now) else {
            log.notice("Reply not forwarded (mode \(self.preferences.replyForwardMode.rawValue, privacy: .public))")
            return
        }
        store.add(ReplyItem(createdAt: now, title: ReplyFormatter.title(cwd: cwd), text: output.text, speech: output.speech))
    }

    private func push(_ item: ReplyItem) {
        lastReplyAt = item.createdAt
        lastReplyPreview = String(item.text.prefix(80))
        store.add(item)
    }
}
