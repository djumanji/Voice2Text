import Foundation
import Testing
@testable import Voice2Text

@MainActor
final class FakeBackend: APIBackend {
    var pairingCode = "123456"
    var returnTargets: [String?] = []
    func pressReturn(target: String?, pid: Int32?) async -> Bool { returnTargets.append(target); return true }
    var lastUsed: String? = "com.tinyspeck.slackmacgap"
    var dictateResult: Result<DictationResponse, APIError> = .failure(.busy)
    var receivedUpload: DictationUpload?

    func serverStatus() -> StatusResponse {
        StatusResponse(name: "Cemre's MacBook Pro", model: "Parakeet TDT 0.6B v3", ready: true)
    }

    func appList() -> AppsResponse {
        AppsResponse(apps: [AppInfo(bundleId: "com.tinyspeck.slackmacgap", name: "Slack"),
                            AppInfo(bundleId: "com.apple.Notes", name: "Notes")],
                     lastUsedBundleId: lastUsed)
    }

    func dictate(_ upload: DictationUpload) async throws(APIError) -> DictationResponse {
        receivedUpload = upload
        return try dictateResult.get()
    }

    var hookToken = "hooktoken1234567890"
    var receivedHooks: [Data] = []
    let replyStore = ReplyStore()

    func receiveHook(_ body: Data) { receivedHooks.append(body) }

    func waitForReplies(since: String?, wait: TimeInterval) async -> [ReplyItem] {
        await replyStore.wait(since: since, wait: wait)
    }

    var sessionCalls: [String] = []
    var sessionError: APIError?

    func createSession(target: String?) async throws(APIError) -> SessionCreatedResponse {
        sessionCalls.append("create:\(target ?? "nil")")
        if let sessionError { throw sessionError }
        return SessionCreatedResponse(sessionId: "11111111-1111-1111-1111-111111111111")
    }

    func appendAudio(sessionId: UUID, seq: Int, pcm: Data) async throws(APIError) -> AudioAckResponse {
        sessionCalls.append("audio:\(seq):\(pcm.count)")
        if let sessionError { throw sessionError }
        return AudioAckResponse(received: seq, partial: "hello", audioSec: 1.0)
    }

    func finishSession(id: UUID, target: String?, deliver: DeliverMode) async throws(APIError) -> DictationResponse {
        sessionCalls.append("finish:\(target ?? "nil"):\(deliver.rawValue)")
        return try dictateResult.get()
    }

    func cancelSession(id: UUID) throws(APIError) {
        sessionCalls.append("cancel")
        if let sessionError { throw sessionError }
    }
}

@MainActor
struct APIRouterTests {
    let backend = FakeBackend()
    var router: APIRouter { APIRouter(backend: backend) }

    private func request(_ method: String, _ path: String, token: String? = nil,
                         headers: [String: String] = [:], body: Data = Data()) -> HTTPRequest {
        let (cleanPath, query) = HTTPRequestParser.splitTarget(path)
        var all = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        if let token { all["x-voice2text-token"] = token }
        return HTTPRequest(method: method, path: cleanPath, query: query, headers: all, body: body)
    }

    private func json(_ response: HTTPResponse) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    // MARK: Auth

    @Test func authAcceptsOnlyTheExactCode() {
        #expect(APIAuth.isAuthorized(request("GET", "/v1/apps", token: "123456"), code: "123456"))
        #expect(APIAuth.isAuthorized(request("GET", "/v1/apps", token: " 123456 "), code: "123456"))
        #expect(!APIAuth.isAuthorized(request("GET", "/v1/apps", token: "123457"), code: "123456"))
        #expect(!APIAuth.isAuthorized(request("GET", "/v1/apps", token: "12345"), code: "123456"))
        #expect(!APIAuth.isAuthorized(request("GET", "/v1/apps", token: ""), code: "123456"))
        #expect(!APIAuth.isAuthorized(request("GET", "/v1/apps"), code: "123456"))
        #expect(!APIAuth.isAuthorized(request("GET", "/v1/apps", token: ""), code: ""))
    }

    @Test func statusNeedsNoAuth() async throws {
        let response = await router.handle(request("GET", "/v1/status"))
        #expect(response.status == 200)
        let body = try json(response)
        #expect(body["name"] as? String == "Cemre's MacBook Pro")
        #expect(body["apiVersion"] as? Int == 2)
        #expect(body["features"] as? [String] == ["streaming", "voiceRouting", "deliver", "replies"])
        #expect(body["model"] as? String == "Parakeet TDT 0.6B v3")
        #expect(body["ready"] as? Bool == true)
    }

    @Test func otherEndpointsReturn401WithoutTheCode() async throws {
        for (method, path) in [("GET", "/v1/apps"), ("POST", "/v1/dictations"), ("GET", "/nope")] {
            for token in [nil, "000000"] {
                let response = await router.handle(request(method, path, token: token, body: Data("x".utf8)))
                #expect(response.status == 401)
                let body = try json(response)
                #expect(body["error"] as? String == "unauthorized")
                #expect(body["message"] is String)
            }
        }
    }

    // MARK: /v1/apps

    @Test func appsJSONShape() async throws {
        let response = await router.handle(request("GET", "/v1/apps", token: "123456"))
        #expect(response.status == 200)
        let body = try json(response)
        #expect(Set(body.keys) == ["apps", "lastUsedBundleId"])
        let apps = try #require(body["apps"] as? [[String: Any]])
        #expect(apps.count == 2)
        #expect(apps.allSatisfy { Set($0.keys) == ["bundleId", "name"] })
        #expect(apps[0]["bundleId"] as? String == "com.tinyspeck.slackmacgap")
        #expect(apps[0]["name"] as? String == "Slack")
        #expect(body["lastUsedBundleId"] as? String == "com.tinyspeck.slackmacgap")
    }

    @Test func appsWritesNullLastUsed() async throws {
        backend.lastUsed = nil
        let response = await router.handle(request("GET", "/v1/apps", token: "123456"))
        let body = try json(response)
        #expect(body.keys.contains("lastUsedBundleId"))
        #expect(body["lastUsedBundleId"] is NSNull)
    }

    // MARK: /v1/dictations

    @Test func dictationPassesUploadAndReturnsResult() async throws {
        backend.dictateResult = .success(DictationResponse(
            id: "5E2C", text: "Hey, I'll be there in ten minutes.", words: 7, durationSec: 2.9,
            wpm: 144.8, pasted: true, targetApp: "Slack"))
        let response = await router.handle(request(
            "POST", "/v1/dictations?target=com.tinyspeck.slackmacgap", token: "123456",
            headers: ["Content-Type": "audio/mp4", "X-Audio-Duration": "2.9"], body: Data([1, 2, 3])))
        #expect(response.status == 200)
        let upload = try #require(backend.receivedUpload)
        #expect(upload.targetBundleId == "com.tinyspeck.slackmacgap")
        #expect(upload.durationSec == 2.9)
        #expect(upload.contentType == "audio/mp4")
        #expect(upload.audio == Data([1, 2, 3]))
        let body = try json(response)
        #expect(Set(body.keys) == ["id", "text", "words", "durationSec", "wpm", "pasted", "targetApp", "routedBy"])
        #expect(body["pasted"] as? Bool == true)
        #expect(body["targetApp"] as? String == "Slack")
    }

    @Test func dictationErrorsUseTheContractCodes() async throws {
        backend.dictateResult = .failure(.busy)
        var response = await router.handle(request("POST", "/v1/dictations", token: "123456", body: Data([1])))
        #expect(response.status == 409)
        #expect(try json(response)["error"] as? String == "busy")

        backend.dictateResult = .failure(.noModel)
        response = await router.handle(request("POST", "/v1/dictations", token: "123456", body: Data([1])))
        #expect(try json(response)["error"] as? String == "no_model")

        response = await router.handle(request("POST", "/v1/dictations", token: "123456"))
        #expect(response.status == 400)
        #expect(try json(response)["error"] as? String == "bad_request")

        response = await router.handle(request("POST", "/v1/dictations", token: "123456",
                                                headers: ["X-Audio-Duration": "abc"], body: Data([1])))
        #expect(response.status == 400)
    }

    @Test func unknownRoutesAndMethods() async throws {
        #expect(await router.handle(request("GET", "/v2/nothing", token: "123456")).status == 404)
        #expect(await router.handle(request("POST", "/v1/apps", token: "123456")).status == 405)
        #expect(await router.handle(request("GET", "/v1/dictations", token: "123456")).status == 405)
    }

    // MARK: v1 additions

    @Test func dictationReadsDeliverAndRecordedAt() async throws {
        backend.dictateResult = .success(DictationResponse(id: "x", text: "t", words: 1, durationSec: 1, wpm: 60,
                                                           pasted: false, targetApp: nil, routedBy: "none"))
        let response = await router.handle(request(
            "POST", "/v1/dictations?deliver=history&recordedAt=2026-12-14T10:30:00%2B01:00", token: "123456", body: Data([1])))
        #expect(response.status == 200)
        let upload = try #require(backend.receivedUpload)
        #expect(upload.deliver == .history)
        #expect(upload.recordedAt == ISO8601DateFormatter().date(from: "2026-12-14T10:30:00+01:00"))
        #expect(try json(response)["routedBy"] as? String == "none")

        let bad = await router.handle(request("POST", "/v1/dictations?deliver=nope", token: "123456", body: Data([1])))
        #expect(bad.status == 400)
        let badDate = await router.handle(request("POST", "/v1/dictations?recordedAt=yesterday", token: "123456", body: Data([1])))
        #expect(badDate.status == 400)
    }

    // MARK: v2 sessions

    private let sid = "11111111-1111-1111-1111-111111111111"

    @Test func createSessionReturns201() async throws {
        let body = Data(#"{"target":"com.apple.Notes","sampleRate":16000,"format":"pcm_s16le"}"#.utf8)
        let response = await router.handle(request("POST", "/v2/sessions", token: "123456", body: body))
        #expect(response.status == 201)
        #expect(try json(response)["sessionId"] as? String == sid)
        #expect(backend.sessionCalls == ["create:com.apple.Notes"])
        let wrong = await router.handle(request("POST", "/v2/sessions", token: "123456", body: Data(#"{"sampleRate":44100}"#.utf8)))
        #expect(wrong.status == 400)
        #expect(await router.handle(request("POST", "/v2/sessions")).status == 401)
    }

    @Test func audioChunkAckShape() async throws {
        let response = await router.handle(request("POST", "/v2/sessions/\(sid)/audio?seq=3", token: "123456",
                                                   body: Data(repeating: 0, count: 64)))
        #expect(response.status == 200)
        let body = try json(response)
        #expect(Set(body.keys) == ["received", "partial", "audioSec"])
        #expect(body["received"] as? Int == 3)
        #expect(body["partial"] as? String == "hello")
        for path in ["/audio", "/audio?seq=x", "/audio?seq=-1"] {
            #expect(await router.handle(request("POST", "/v2/sessions/\(sid)\(path)", token: "123456", body: Data(count: 4))).status == 400)
        }
        #expect(await router.handle(request("POST", "/v2/sessions/\(sid)/audio?seq=0", token: "123456", body: Data(count: 3))).status == 400)
        #expect(await router.handle(request("POST", "/v2/sessions/\(sid)/audio?seq=0", token: "123456",
                                            body: Data(count: (1 << 20) + 2))).status == 413)
    }

    @Test func finishPassesTargetAndDeliver() async throws {
        backend.dictateResult = .success(DictationResponse(id: "x", text: "Hi", words: 1, durationSec: 1, wpm: 60,
                                                           pasted: true, targetApp: "Slack", routedBy: "voice"))
        let body = Data(#"{"target":null,"deliver":"history"}"#.utf8)
        let response = await router.handle(request("POST", "/v2/sessions/\(sid)/finish", token: "123456", body: body))
        #expect(response.status == 200)
        #expect(backend.sessionCalls == ["finish:nil:history"])
        #expect(try json(response)["routedBy"] as? String == "voice")
        let bad = await router.handle(request("POST", "/v2/sessions/\(sid)/finish", token: "123456", body: Data(#"{"deliver":"x"}"#.utf8)))
        #expect(bad.status == 400)
    }

    @Test func deleteReturns204AndUnknownIs404() async throws {
        let ok = await router.handle(request("DELETE", "/v2/sessions/\(sid)", token: "123456"))
        #expect(ok.status == 204)
        #expect(ok.body.isEmpty)
        backend.sessionError = SessionError.unknown.apiError
        let gone = await router.handle(request("DELETE", "/v2/sessions/\(sid)", token: "123456"))
        #expect(gone.status == 404)
        #expect(try json(gone)["error"] as? String == "unknown_session")
        let notUUID = await router.handle(request("POST", "/v2/sessions/abc/audio?seq=0", token: "123456", body: Data(count: 2)))
        #expect(notUUID.status == 404)
        #expect(await router.handle(request("GET", "/v2/sessions/\(sid)", token: "123456")).status == 405)
    }

    @Test func gapErrorShape() async throws {
        backend.sessionError = SessionError.gap(expected: 2).apiError
        let response = await router.handle(request("POST", "/v2/sessions/\(sid)/audio?seq=5", token: "123456", body: Data(count: 2)))
        #expect(response.status == 409)
        let body = try json(response)
        #expect(body["error"] as? String == "bad_request")
        #expect(body["message"] as? String == "Missing chunk 2")
    }
}

struct PressReturnRouteTests {
    @Test func pressReturnNeedsAuthAndPassesTarget() async throws {
        let backend = FakeBackend()
        let router = APIRouter(backend: backend)
        var req = HTTPRequest(method: "POST", path: "/v1/keys/return", query: ["target": "com.mitchellh.ghostty"], headers: [:], body: Data())
        #expect(await router.handle(req).status == 401)
        req.headers[APIAuth.headerName.lowercased()] = backend.pairingCode
        let res = await router.handle(req)
        #expect(res.status == 200)
        #expect(String(data: res.body, encoding: .utf8)?.contains("\"pressed\":true") == true)
        #expect(backend.returnTargets == ["com.mitchellh.ghostty"])
    }
}
