import XCTest
@testable import Voice2TextCore

final class MacEndpointTests: XCTestCase {
    func testBaseURLFromBonjourName() {
        XCTAssertEqual(MacEndpoint.baseURL(from: "Cemres-MacBook-Pro.local")?.absoluteString,
                       "http://Cemres-MacBook-Pro.local:47800")
    }

    func testBaseURLFromIPWithWhitespace() {
        XCTAssertEqual(MacEndpoint.baseURL(from: "  192.168.1.20 \n")?.absoluteString,
                       "http://192.168.1.20:47800")
    }

    func testBaseURLStripsSchemeAndPathKeepsPort() {
        XCTAssertEqual(MacEndpoint.baseURL(from: "http://192.168.1.20:8080/v1/status")?.absoluteString,
                       "http://192.168.1.20:8080")
        XCTAssertEqual(MacEndpoint.baseURL(from: "HTTPS://mac.local/")?.absoluteString,
                       "http://mac.local:47800")
    }

    func testBaseURLIPv6() {
        XCTAssertEqual(MacEndpoint.baseURL(from: "fe80::1")?.absoluteString, "http://[fe80::1]:47800")
        XCTAssertEqual(MacEndpoint.baseURL(from: "[::1]:9000")?.absoluteString, "http://[::1]:9000")
    }

    func testBaseURLRejectsGarbage() {
        XCTAssertNil(MacEndpoint.baseURL(from: ""))
        XCTAssertNil(MacEndpoint.baseURL(from: "   "))
        XCTAssertNil(MacEndpoint.baseURL(from: "my mac"))
        XCTAssertNil(MacEndpoint.baseURL(from: "mac.local:abc"))
        XCTAssertNil(MacEndpoint.baseURL(from: "mac.local:0"))
    }

    private let endpoint = MacEndpoint(host: "mac.local", token: "123456")!

    func testStatusRequestHasNoToken() {
        let r = endpoint.statusRequest()
        XCTAssertEqual(r.url?.absoluteString, "http://mac.local:47800/v1/status")
        XCTAssertEqual(r.httpMethod, "GET")
        XCTAssertNil(r.value(forHTTPHeaderField: "X-Voice2Text-Token"))
    }

    func testAppsRequestSendsToken() {
        let r = endpoint.appsRequest()
        XCTAssertEqual(r.url?.absoluteString, "http://mac.local:47800/v1/apps")
        XCTAssertEqual(r.httpMethod, "GET")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Voice2Text-Token"), "123456")
    }

    func testDictationRequestWithTarget() {
        let r = endpoint.dictationRequest(target: "com.tinyspeck.slackmacgap", duration: 2.9)
        XCTAssertEqual(r.url?.absoluteString,
                       "http://mac.local:47800/v1/dictations?target=com.tinyspeck.slackmacgap")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "audio/mp4")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Audio-Duration"), "2.90")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Voice2Text-Token"), "123456")
        XCTAssertEqual(r.timeoutInterval, 120)
        XCTAssertNil(r.httpBody, "body is streamed from the file by the upload task")
    }

    func testDictationRequestWithoutTargetHasNoQuery() {
        let r = endpoint.dictationRequest(target: nil, duration: nil)
        XCTAssertEqual(r.url?.absoluteString, "http://mac.local:47800/v1/dictations")
        XCTAssertNil(r.value(forHTTPHeaderField: "X-Audio-Duration"))
        XCTAssertEqual(endpoint.dictationRequest(target: "", duration: 0).url?.query, nil)
    }

    func testDictationTargetIsPercentEncoded() {
        let r = endpoint.dictationRequest(target: "com.example.a&b=c d", duration: 1)
        let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items, [URLQueryItem(name: "target", value: "com.example.a&b=c d")])
        XCTAssertFalse(r.url!.absoluteString.contains(" "))
    }
}
