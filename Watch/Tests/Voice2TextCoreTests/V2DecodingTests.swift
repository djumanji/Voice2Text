import XCTest
@testable import Voice2TextCore

final class V2DecodingTests: XCTestCase {
    private func dec<T: Decodable>(_ s: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(s.utf8)) }

    func testStatusV2() throws {
        let s: MacStatus = try dec(#"{"name":"M","apiVersion":2,"model":"P","ready":true,"features":["streaming","voiceRouting","deliver"],"extra":1}"#)
        XCTAssertTrue(s.supportsStreaming)
        XCTAssertEqual(s.features?.count, 3)
    }

    func testStatusV1HasNoStreaming() throws {
        let s: MacStatus = try dec(#"{"name":"M","apiVersion":1,"model":null,"ready":true}"#)
        XCTAssertNil(s.features)
        XCTAssertFalse(s.supportsStreaming)
    }

    func testStatusV2WithoutStreamingFeature() throws {
        let s: MacStatus = try dec(#"{"name":"M","apiVersion":2,"ready":true,"features":["deliver"]}"#)
        XCTAssertFalse(s.supportsStreaming)
    }

    func testSessionAndChunkAck() throws {
        let c: SessionCreated = try dec(#"{"sessionId":"u-1"}"#)
        XCTAssertEqual(c.sessionId, "u-1")
        let a: ChunkAck = try dec(#"{"received":3,"partial":"hello wor","audioSec":4.0}"#)
        XCTAssertEqual(a.received, 3)
        XCTAssertEqual(a.partial, "hello wor")
        let empty: ChunkAck = try dec(#"{"received":0,"partial":"","audioSec":1.0}"#)
        XCTAssertEqual(empty.partial, "")
    }

    func testResultRoutedByVoice() throws {
        let r: DictationResult = try dec(#"{"id":"1","text":"running late","words":2,"durationSec":1.5,"wpm":80,"pasted":true,"targetApp":"Slack","routedBy":"voice"}"#)
        XCTAssertEqual(r.routedBy, "voice")
        XCTAssertEqual(r.routedByVoiceLine, "→ Slack (by voice)")
        XCTAssertEqual(r.statusLine, "Pasted into Slack ✓")
    }

    func testV1ResultStillDecodes() throws {
        let r: DictationResult = try dec(#"{"id":"1","text":"x","words":1,"durationSec":1,"wpm":60,"pasted":false,"targetApp":null}"#)
        XCTAssertNil(r.routedBy)
        XCTAssertNil(r.routedByVoiceLine)
        XCTAssertEqual(r.statusLine, "Copied to clipboard")
    }

    func testHistoryDeliveryStatusLine() throws {
        let r: DictationResult = try dec(#"{"id":"1","text":"x","words":1,"durationSec":1,"wpm":60,"pasted":false,"targetApp":null,"routedBy":"none"}"#)
        XCTAssertEqual(r.statusLine, "Added to Mac history")
    }
}
