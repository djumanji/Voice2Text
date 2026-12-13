import XCTest
@testable import Voice2TextCore

/// Every JSON example from docs/API.md must decode.
final class DecodingTests: XCTestCase {
    private func http(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "http://mac.local:47800/")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    func testStatus() throws {
        let json = #"{ "name": "Cemre's MacBook Pro", "apiVersion": 1, "model": "Parakeet TDT 0.6B v3", "ready": true }"#
        let s: MacStatus = try MacClient.decode(data: Data(json.utf8), response: http(200))
        XCTAssertEqual(s, MacStatus(name: "Cemre's MacBook Pro", apiVersion: 1, model: "Parakeet TDT 0.6B v3", ready: true))
    }

    func testStatusWithNullModelNotReady() throws {
        let json = #"{ "name": "Mac", "apiVersion": 1, "model": null, "ready": false }"#
        let s: MacStatus = try MacClient.decode(data: Data(json.utf8), response: http(200))
        XCTAssertNil(s.model)
        XCTAssertFalse(s.ready)
    }

    func testApps() throws {
        let json = """
        {
          "apps": [
            { "bundleId": "com.tinyspeck.slackmacgap", "name": "Slack" },
            { "bundleId": "com.apple.Notes", "name": "Notes" }
          ],
          "lastUsedBundleId": "com.tinyspeck.slackmacgap"
        }
        """
        let a: AppsResponse = try MacClient.decode(data: Data(json.utf8), response: http(200))
        XCTAssertEqual(a.apps.map(\.name), ["Slack", "Notes"])
        XCTAssertEqual(a.lastUsedBundleId, "com.tinyspeck.slackmacgap")
    }

    func testAppsWithNullAndMissingLastUsed() throws {
        let a: AppsResponse = try MacClient.decode(data: Data(#"{"apps":[],"lastUsedBundleId":null}"#.utf8), response: http(200))
        XCTAssertNil(a.lastUsedBundleId)
        let b: AppsResponse = try MacClient.decode(data: Data(#"{"apps":[]}"#.utf8), response: http(200))
        XCTAssertNil(b.lastUsedBundleId)
    }

    func testDictation() throws {
        let json = """
        { "id": "5E2C", "text": "Hey, I'll be there in ten minutes.", "words": 8,
          "durationSec": 2.9, "wpm": 165.5, "pasted": true, "targetApp": "Slack" }
        """
        let d: DictationResult = try MacClient.decode(data: Data(json.utf8), response: http(200))
        XCTAssertEqual(d.text, "Hey, I'll be there in ten minutes.")
        XCTAssertEqual(d.words, 8)
        XCTAssertEqual(d.wpm, 165.5)
        XCTAssertEqual(d.statusLine, "Pasted into Slack ✓")
        XCTAssertEqual(d.wpmLine, "166 WPM")
    }

    func testDictationNotPasted() throws {
        let json = #"{"id":"1","text":"hi","words":1,"durationSec":1,"wpm":60,"pasted":false,"targetApp":"Slack"}"#
        let d: DictationResult = try MacClient.decode(data: Data(json.utf8), response: http(200))
        XCTAssertEqual(d.statusLine, "Copied to clipboard")
    }

    func testDictationFrontmostWithoutTargetApp() throws {
        let json = #"{"id":"1","text":"hi","words":1,"durationSec":1,"wpm":60,"pasted":true,"targetApp":null}"#
        let d: DictationResult = try MacClient.decode(data: Data(json.utf8), response: http(200))
        XCTAssertEqual(d.statusLine, "Pasted ✓")
    }

    func testErrorBody401WithoutMessage() {
        XCTAssertThrowsError(try MacClient.decode(data: Data(#"{"error":"unauthorized"}"#.utf8), response: http(401)) as MacStatus) {
            XCTAssertEqual($0 as? MacClientError, .unauthorized)
        }
    }

    func testErrorBodyWithMessage() {
        let body = #"{"error":"no_model","message":"No speech model installed"}"#
        XCTAssertThrowsError(try MacClient.decode(data: Data(body.utf8), response: http(503)) as DictationResult) {
            XCTAssertEqual($0 as? MacClientError, .server(status: 503, code: "no_model", message: "No speech model installed"))
        }
    }

    func testErrorWithNonJSONBody() {
        XCTAssertThrowsError(try MacClient.decode(data: Data("oops".utf8), response: http(500)) as DictationResult) {
            XCTAssertEqual($0 as? MacClientError, .server(status: 500, code: nil, message: nil))
        }
    }

    func testMalformedSuccessBody() {
        XCTAssertThrowsError(try MacClient.decode(data: Data("{}".utf8), response: http(200)) as DictationResult) {
            XCTAssertEqual($0 as? MacClientError, .invalidResponse)
        }
    }

    func testErrorBodyDecodes() throws {
        let e = try JSONDecoder().decode(APIErrorBody.self, from: Data(#"{"error":"busy","message":"Already transcribing"}"#.utf8))
        XCTAssertEqual(e, APIErrorBody(error: "busy", message: "Already transcribing"))
    }

    func testTargetChoiceRoundTrips() throws {
        for choice in [TargetChoice.frontmost, .app(MacApp(bundleId: "com.apple.Notes", name: "Notes"))] {
            let data = try JSONEncoder().encode(choice)
            XCTAssertEqual(try JSONDecoder().decode(TargetChoice.self, from: data), choice)
        }
        XCTAssertNil(TargetChoice.frontmost.bundleId)
        XCTAssertEqual(TargetChoice.frontmost.displayName, "Frontmost app")
    }
}
