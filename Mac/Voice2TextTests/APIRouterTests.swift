import Foundation
import Testing
@testable import Voice2Text

@MainActor
final class FakeBackend: APIBackend {
    var pairingCode = "123456"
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
        #expect(body["apiVersion"] as? Int == 1)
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
        #expect(Set(body.keys) == ["id", "text", "words", "durationSec", "wpm", "pasted", "targetApp"])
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
}
