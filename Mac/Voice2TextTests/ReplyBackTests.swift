import Foundation
import Testing
@testable import Voice2Text

// MARK: - Transcript parsing

struct ClaudeTranscriptTests {
    private func jsonl(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    private let user = #"{"type":"user","message":{"role":"user","content":"please fix the thing"}}"#
    private let toolResult = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#
    private func assistant(_ blocks: String, uuid: String = "u1", extra: String = "") -> String {
        #"{"type":"assistant","uuid":"\#(uuid)",\#(extra)"message":{"role":"assistant","content":[\#(blocks)]}}"#
    }

    @Test func takesTextBlocksAfterTheLastUserLineAndIgnoresToolCalls() {
        let data = jsonl([
            user,
            assistant(#"{"type":"text","text":"Looking at it."}"#, uuid: "a1"),
            assistant(#"{"type":"tool_use","id":"t1","name":"Read","input":{}}"#, uuid: "a2"),
            toolResult,
            assistant(#"{"type":"thinking","thinking":"hmm"}"#, uuid: "a3"),
            assistant(#"{"type":"text","text":"All fixed."},{"type":"tool_use","id":"t2","name":"X","input":{}}"#, uuid: "a4"),
            #"{"type":"system","content":"noise"}"#,
        ])
        let reply = ClaudeTranscript.lastReply(inJSONL: data)
        #expect(reply?.text == "All fixed.")
        #expect(reply?.sourceId == "a4")
    }

    @Test func joinsSeveralTextLinesOfTheFinalMessage() {
        let data = jsonl([user,
                          assistant(#"{"type":"text","text":"First."}"#, uuid: "a1"),
                          assistant(#"{"type":"text","text":"Second."}"#, uuid: "a2")])
        #expect(ClaudeTranscript.lastReply(inJSONL: data)?.text == "First.\n\nSecond.")
    }

    @Test func skipsSidechainLinesAndBrokenLines() {
        let data = jsonl([user,
                          assistant(#"{"type":"text","text":"Real."}"#, uuid: "a1"),
                          assistant(#"{"type":"text","text":"Subagent chatter."}"#, uuid: "a2", extra: #""isSidechain":true,"#),
                          "{not json"])
        #expect(ClaudeTranscript.lastReply(inJSONL: data)?.text == "Real.")
    }

    @Test func noTextMeansNoReply() {
        let data = jsonl([user, assistant(#"{"type":"tool_use","id":"t","name":"X","input":{}}"#)])
        #expect(ClaudeTranscript.lastReply(inJSONL: data) == nil)
        #expect(ClaudeTranscript.lastReply(inJSONL: Data()) == nil)
    }

    @Test func readsTheTailOfALargeFile() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "v2t-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let filler = #"{"type":"progress","data":"\#(String(repeating: "x", count: 4000))"}"#
        var lines = [user, assistant(#"{"type":"text","text":"Old reply."}"#, uuid: "old"), user]
        lines += Array(repeating: filler, count: 600) // > 2 MB between the prompt and the end
        lines += [assistant(#"{"type":"text","text":"New reply."}"#, uuid: "new")]
        let file = dir.appending(path: "s.jsonl")
        try jsonl(lines).write(to: file)
        #expect(ClaudeTranscript.lastReply(atPath: file.path)?.text == "New reply.")
    }

    @Test func pathRestriction() {
        let root = FileManager.default.temporaryDirectory.appending(path: "v2t-root-\(UUID().uuidString)")
        #expect(ClaudeTranscript.isAllowed(path: root.appending(path: "p/s.jsonl").path, root: root))
        #expect(!ClaudeTranscript.isAllowed(path: root.appending(path: "p/s.txt").path, root: root))
        #expect(!ClaudeTranscript.isAllowed(path: "/etc/passwd.jsonl", root: root))
        #expect(!ClaudeTranscript.isAllowed(path: root.path + "/../outside/s.jsonl", root: root))
        #expect(!ClaudeTranscript.isAllowed(path: root.path + "-evil/s.jsonl", root: root))
    }
}

// MARK: - Markdown cleaning

struct ReplyFormatterTests {
    @Test func stripsMarkdown() {
        let md = "# Title\n\nSome **bold**, *italic*, _more_ and `code` with a [link](https://x.dev/a_b).\n\n- one\n- two\n\n> quoted\n\n---\n1. first"
        let out = ReplyFormatter.format(md)
        #expect(out.text == "Title\n\nSome bold, italic, more and code with a link.\n\n• one\n• two\n\nquoted\n\n1. first")
        #expect(out.speech == "Title\n\nSome bold, italic, more and code with a link.\n\none\ntwo\n\nquoted\n\n1. first")
    }

    @Test func codeBlocksBecomeMarkerInTextAndVanishInSpeech() {
        let md = "Before\n\n```swift\nlet x = 1\n\n\nlet y = 2\n```\n\nAfter"
        let out = ReplyFormatter.format(md)
        #expect(out.text == "Before\n\n[code]\n\nAfter")
        #expect(out.speech == "Before\n\nAfter")
    }

    @Test func keepsSnakeCaseAndCollapsesBlankLines() {
        let out = ReplyFormatter.format("use my_var_name\n\n\n\n\nnext")
        #expect(out.text == "use my_var_name\n\nnext")
    }

    @Test func speechReadsUrlsAsLink() {
        #expect(ReplyFormatter.format("see https://example.com/x now").speech == "see link now")
    }

    @Test func capsLength() {
        let long = String(repeating: "word ", count: 1000)
        let out = ReplyFormatter.format(long)
        #expect(out.text.count == 2000 && out.text.hasSuffix("…"))
        #expect(out.speech.count <= 1000 && out.speech.hasSuffix("…"))
        #expect(ReplyFormatter.format("short").text == "short")
    }

    @Test func titleUsesProjectFolder() {
        #expect(ReplyFormatter.title(cwd: "/Users/me/Desktop/Voice2Text") == "Claude · Voice2Text")
        #expect(ReplyFormatter.title(cwd: nil) == "Claude")
        #expect(ReplyFormatter.title(cwd: "/") == "Claude")
    }
}

// MARK: - Forwarding rules

struct ReplyForwardingTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let terminal = "com.apple.Terminal"

    private func last(_ ago: TimeInterval, _ id: String?) -> ReplyForwardingPolicy.WatchDictation {
        .init(date: now.addingTimeInterval(-ago), bundleId: id)
    }

    @Test func offNeverForwards() {
        #expect(!ReplyForwardingPolicy.shouldForward(mode: .off, lastWatchDictation: last(1, terminal), now: now))
    }

    @Test func alwaysForwardsEvenWithoutDictation() {
        #expect(ReplyForwardingPolicy.shouldForward(mode: .always, lastWatchDictation: nil, now: now))
    }

    @Test func afterDictationNeedsRecentDictationIntoAListedApp() {
        let mode = ReplyForwardMode.afterWatchDictation
        #expect(!ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: nil, now: now))
        #expect(ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: last(30, terminal), now: now))
        #expect(ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: last(600, "com.microsoft.VSCode"), now: now))
        #expect(!ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: last(601, terminal), now: now))
        #expect(!ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: last(30, "com.tinyspeck.slackmacgap"), now: now))
        #expect(!ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: last(30, nil), now: now))
        #expect(ReplyForwardingPolicy.shouldForward(mode: mode, lastWatchDictation: last(30, "x.y"), now: now, appBundleIds: ["x.y"]))
    }

    @Test func loopbackAddresses() {
        for ok in ["127.0.0.1", "::1", "::ffff:127.0.0.1", "127.0.0.1%lo0", "::1%lo0"] {
            #expect(LoopbackAddress.isLoopback(ok), "\(ok)")
        }
        for bad in ["192.168.1.5", "10.0.0.1", "fe80::1", "", "127.0.0.1.evil.com"] {
            #expect(!LoopbackAddress.isLoopback(bad), "\(bad)")
        }
        #expect(!LoopbackAddress.isLoopback(nil))
    }
}

// MARK: - Store and long-poll

@MainActor
struct ReplyStoreTests {
    private func item(_ n: Int) -> ReplyItem { ReplyItem(id: "r\(n)", title: "Claude", text: "t\(n)", speech: "s\(n)") }

    @Test func keepsTheLast20() {
        let store = ReplyStore()
        for n in 1 ... 25 { store.add(item(n)) }
        #expect(store.items.count == 20)
        #expect(store.items.first?.reply.id == "r6")
    }

    @Test func sinceSemantics() {
        let store = ReplyStore()
        for n in 1 ... 3 { store.add(item(n)) }
        #expect(store.replies(after: store.baseline(since: "r1")).map(\.id) == ["r2", "r3"])
        #expect(store.replies(after: store.baseline(since: "r3")).isEmpty)
        #expect(store.replies(after: store.baseline(since: "gone")).count == 3)
        #expect(store.replies(after: store.baseline(since: "")).isEmpty) // empty = from now on
    }

    @Test func waitReturnsOnTimeoutWithEmptyList() async {
        let store = ReplyStore()
        let started = Date()
        let result = await store.wait(since: nil, wait: 0.3)
        #expect(result.isEmpty)
        #expect(Date().timeIntervalSince(started) >= 0.25)
    }

    @Test func waitReturnsAsSoonAsAReplyArrives() async {
        let store = ReplyStore()
        let started = Date()
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            store.add(item(1))
        }
        let result = await store.wait(since: nil, wait: 10)
        #expect(result.map(\.id) == ["r1"])
        #expect(Date().timeIntervalSince(started) < 3)
    }

    @Test func waitReturnsImmediatelyWhenAlreadyNewer() async {
        let store = ReplyStore()
        store.add(item(1)); store.add(item(2))
        let result = await store.wait(since: "r1", wait: 10)
        #expect(result.map(\.id) == ["r2"])
    }
}

// MARK: - Router

@MainActor
struct ReplyRouterTests {
    let backend = FakeBackend()
    var router: APIRouter { APIRouter(backend: backend) }

    private func request(_ method: String, _ path: String, token: String? = nil, hook: String? = nil,
                         remote: String? = "127.0.0.1", body: Data = Data()) -> HTTPRequest {
        let (cleanPath, query) = HTTPRequestParser.splitTarget(path)
        var headers: [String: String] = [:]
        if let token { headers["x-voice2text-token"] = token }
        if let hook { headers["x-voice2text-hook"] = hook }
        return HTTPRequest(method: method, path: cleanPath, query: query, headers: headers, body: body, remoteAddress: remote)
    }

    @Test func hookAccepts202ForLoopbackWithToken() async {
        let body = Data(#"{"session_id":"s"}"#.utf8)
        let response = await router.handle(request("POST", "/v1/hooks/claude-code", hook: backend.hookToken, body: body))
        #expect(response.status == 202)
        #expect(String(decoding: response.body, as: UTF8.self) == "{}")
        #expect(backend.receivedHooks == [body])
        let v6 = await router.handle(request("POST", "/v1/hooks/claude-code", hook: backend.hookToken, remote: "::1"))
        #expect(v6.status == 202)
    }

    @Test func hookRejectsNonLoopbackBadTokenAndPairingCode() async {
        let lan = await router.handle(request("POST", "/v1/hooks/claude-code", hook: backend.hookToken, remote: "192.168.1.9"))
        #expect(lan.status == 403)
        let unknown = await router.handle(request("POST", "/v1/hooks/claude-code", hook: backend.hookToken, remote: nil))
        #expect(unknown.status == 403)
        let wrong = await router.handle(request("POST", "/v1/hooks/claude-code", hook: "nope"))
        #expect(wrong.status == 401)
        let none = await router.handle(request("POST", "/v1/hooks/claude-code"))
        #expect(none.status == 401)
        let pairing = await router.handle(request("POST", "/v1/hooks/claude-code", token: "123456"))
        #expect(pairing.status == 401)
        let get = await router.handle(request("GET", "/v1/hooks/claude-code", hook: backend.hookToken))
        #expect(get.status == 405)
        #expect(backend.receivedHooks.isEmpty)
    }

    @Test func hookTokenDoesNotOpenWatchEndpoints() async {
        let response = await router.handle(request("GET", "/v1/replies", hook: backend.hookToken))
        #expect(response.status == 401)
    }

    @Test func repliesNeedPairingCodeAndReturnJSON() async throws {
        backend.replyStore.add(ReplyItem(id: "r1", createdAt: Date(timeIntervalSince1970: 0), title: "Claude · P", text: "hi", speech: "hi"))
        let denied = await router.handle(request("GET", "/v1/replies"))
        #expect(denied.status == 401)
        let ok = await router.handle(request("GET", "/v1/replies?since=zzz", token: "123456"))
        #expect(ok.status == 200)
        let body = try #require(JSONSerialization.jsonObject(with: ok.body) as? [String: Any])
        let replies = try #require(body["replies"] as? [[String: Any]])
        #expect(replies.count == 1)
        #expect(Set(replies[0].keys) == ["id", "createdAt", "title", "text", "speech"])
        #expect(replies[0]["createdAt"] as? String == "1970-01-01T00:00:00Z")
        let bad = await router.handle(request("GET", "/v1/replies?wait=abc", token: "123456"))
        #expect(bad.status == 400)
    }

    @Test func longPollDoesNotBlockOtherRequests() async throws {
        let router = self.router
        let poll = Task { await router.handle(request("GET", "/v1/replies?wait=3", token: "123456")) }
        try await Task.sleep(for: .milliseconds(150))
        let started = Date()
        let status = await router.handle(request("GET", "/v1/status"))
        let apps = await router.handle(request("GET", "/v1/apps", token: "123456"))
        #expect(status.status == 200 && apps.status == 200)
        #expect(Date().timeIntervalSince(started) < 1)
        backend.replyStore.add(ReplyItem(id: "late", title: "Claude", text: "t", speech: "s"))
        let result = await poll.value
        #expect(result.status == 200)
        #expect(String(decoding: result.body, as: UTF8.self).contains("\"late\""))
    }
}

// MARK: - Settings-file installer

struct ClaudeHookInstallerTests {
    private func tempFile(_ contents: String?) throws -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "v2t-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "settings.json")
        if let contents { try Data(contents.utf8).write(to: file) }
        return (dir, file)
    }

    private func object(_ url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func backups(_ dir: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(".voice2text-backup-") }
    }

    private let existing = """
    {"model":"opus","env":{"A":"1"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}],
     "PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"echo pre"}]}]}}
    """

    @Test func installPreservesEverythingAndBacksUp() throws {
        let (dir, file) = try tempFile(existing)
        defer { try? FileManager.default.removeItem(at: dir) }
        let installer = ClaudeHookInstaller(settingsURL: file)
        #expect(!installer.isInstalled)
        let outcome = try installer.install(token: "tok", port: 47800)
        guard case .installed(let backup?) = outcome else { Issue.record("expected installed with backup"); return }
        #expect(try Data(contentsOf: backup) == Data(existing.utf8))
        #expect(installer.isInstalled)

        let root = try object(file)
        #expect(root["model"] as? String == "opus")
        #expect((root["env"] as? [String: String]) == ["A": "1"])
        let hooks = try #require(root["hooks"] as? [String: Any])
        #expect((hooks["PreToolUse"] as? [Any])?.count == 1)
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        let ours = try #require((stop[1]["hooks"] as? [[String: Any]])?.first)
        #expect(ours["type"] as? String == "command")
        #expect(ours["command"] as? String == ClaudeHookInstaller.command(token: "tok", port: 47800))
    }

    @Test func installIsIdempotent() throws {
        let (dir, file) = try tempFile(existing)
        defer { try? FileManager.default.removeItem(at: dir) }
        let installer = ClaudeHookInstaller(settingsURL: file)
        try installer.install(token: "tok", port: 47800)
        let after = try Data(contentsOf: file)
        #expect(try installer.install(token: "tok", port: 47800) == .alreadyInstalled)
        #expect(try Data(contentsOf: file) == after)
        #expect(try backups(dir).count == 1)
        let stop = try #require((object(file)["hooks"] as? [String: Any])?["Stop"] as? [Any])
        #expect(stop.count == 2)
    }

    @Test func reinstallWithNewTokenReplacesOurEntryOnly() throws {
        let (dir, file) = try tempFile(existing)
        defer { try? FileManager.default.removeItem(at: dir) }
        let installer = ClaudeHookInstaller(settingsURL: file)
        try installer.install(token: "old", port: 47800, now: Date(timeIntervalSince1970: 0))
        let outcome = try installer.install(token: "new", port: 47800, now: Date(timeIntervalSince1970: 100))
        guard case .updated = outcome else { Issue.record("expected updated"); return }
        let stop = try #require((object(file)["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        #expect(text.contains("X-Voice2Text-Hook: new'") && !text.contains("hook: old"))
    }

    @Test func uninstallRemovesOnlyOurEntry() throws {
        let (dir, file) = try tempFile(existing)
        defer { try? FileManager.default.removeItem(at: dir) }
        let installer = ClaudeHookInstaller(settingsURL: file)
        try installer.install(token: "tok", port: 47800)
        let outcome = try installer.uninstall(now: Date().addingTimeInterval(5))
        guard case .removed(let backup?) = outcome else { Issue.record("expected removed with backup"); return }
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(!installer.isInstalled)
        let root = try object(file)
        let original = try #require(JSONSerialization.jsonObject(with: Data(existing.utf8)) as? [String: Any])
        #expect(NSDictionary(dictionary: root).isEqual(to: original))
        #expect(try installer.uninstall() == .notInstalled)
    }

    @Test func uninstallTidiesEmptyHooks() throws {
        let (dir, file) = try tempFile(#"{"model":"opus"}"#)
        defer { try? FileManager.default.removeItem(at: dir) }
        let installer = ClaudeHookInstaller(settingsURL: file)
        try installer.install(token: "tok", port: 1)
        try installer.uninstall(now: Date().addingTimeInterval(5))
        let root = try object(file)
        #expect(Array(root.keys) == ["model"])
    }

    @Test func createsMissingFileWithoutBackup() throws {
        let (dir, file) = try tempFile(nil)
        defer { try? FileManager.default.removeItem(at: dir) }
        let installer = ClaudeHookInstaller(settingsURL: file)
        #expect(try installer.install(token: "tok", port: 47800) == .installed(backup: nil))
        #expect(installer.isInstalled)
        #expect(try backups(dir).isEmpty)
    }

    @Test func refusesToTouchInvalidOrUnexpectedFiles() throws {
        for bad in ["{not json", "[1,2]", #"{"hooks":[]}"#, #"{"hooks":{"Stop":{}}}"#] {
            let (dir, file) = try tempFile(bad)
            defer { try? FileManager.default.removeItem(at: dir) }
            let installer = ClaudeHookInstaller(settingsURL: file)
            #expect(throws: ClaudeHookInstaller.InstallError.self) { try installer.install(token: "t", port: 1) }
            #expect(try Data(contentsOf: file) == Data(bad.utf8))
            #expect(try backups(dir).isEmpty)
            #expect(!installer.isInstalled)
        }
    }

    @Test func entryJSONShowsTheExactEntry() {
        let json = ClaudeHookInstaller.entryJSON(token: "tok", port: 47800)
        #expect(json.contains("\"Stop\""))
        #expect(json.contains("X-Voice2Text-Hook: tok"))
        #expect(json.contains("http://127.0.0.1:47800/v1/hooks/claude-code"))
        #expect(json.contains("|| true"))
    }
}
