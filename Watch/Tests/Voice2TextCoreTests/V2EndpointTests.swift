import XCTest
@testable import Voice2TextCore

final class V2EndpointTests: XCTestCase {
    private let endpoint = MacEndpoint(host: "mac.local:47821", token: "123456")!

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testCreateSession() throws {
        let r = endpoint.createSessionRequest(target: "com.apple.Notes")
        XCTAssertEqual(r.url?.absoluteString, "http://mac.local:47821/v2/sessions")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Voice2Text-Token"), "123456")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try json(r)
        XCTAssertEqual(body["target"] as? String, "com.apple.Notes")
        XCTAssertEqual(body["sampleRate"] as? Int, 16000)
        XCTAssertEqual(body["format"] as? String, "pcm_s16le")
    }

    func testCreateSessionNullTarget() throws {
        let body = try json(endpoint.createSessionRequest(target: nil))
        XCTAssertTrue(body["target"] is NSNull)
    }

    func testAudioChunk() {
        let r = endpoint.audioChunkRequest(sessionId: "abc-123", seq: 7)
        XCTAssertEqual(r.url?.absoluteString, "http://mac.local:47821/v2/sessions/abc-123/audio?seq=7")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Voice2Text-Token"), "123456")
        XCTAssertNil(r.httpBody, "PCM is attached by the upload task")
    }

    func testFinish() throws {
        let r = endpoint.finishSessionRequest(sessionId: "abc", target: nil, deliver: .paste)
        XCTAssertEqual(r.url?.path, "/v2/sessions/abc/finish")
        XCTAssertEqual(r.timeoutInterval, 120)
        let body = try json(r)
        XCTAssertEqual(body["deliver"] as? String, "paste")
        XCTAssertTrue(body["target"] is NSNull)
    }

    func testCancel() {
        let r = endpoint.cancelSessionRequest(sessionId: "abc")
        XCTAssertEqual(r.httpMethod, "DELETE")
        XCTAssertEqual(r.url?.path, "/v2/sessions/abc")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Voice2Text-Token"), "123456")
    }

    func testQueuedDictationRequest() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let r = endpoint.dictationRequest(target: "com.apple.Notes", duration: 3, contentType: "audio/wav",
                                          deliver: .history, recordedAt: date)
        let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.map(\.name), ["target", "deliver", "recordedAt"])
        XCTAssertEqual(items[1].value, "history")
        XCTAssertEqual(items[2].value, MacEndpoint.iso8601(date))
        XCTAssertTrue(items[2].value!.hasSuffix("Z"))
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "audio/wav")
    }

    func testPlainDictationHasNoV2Params() {
        XCTAssertNil(endpoint.dictationRequest(target: nil, duration: nil).url?.query)
    }
}
