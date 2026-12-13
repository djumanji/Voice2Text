import Foundation
import Testing
@testable import Voice2Text

struct HTTPRequestParserTests {
    private func data(_ string: String) -> Data { Data(string.utf8) }

    @Test func parsesSimpleGet() throws {
        let result = HTTPRequestParser.parse(data("GET /v1/status HTTP/1.1\r\nHost: mac.local:47800\r\nAccept: */*\r\n\r\n"))
        guard case .complete(let request) = result else { Issue.record("expected complete, got \(result)"); return }
        #expect(request.method == "GET")
        #expect(request.path == "/v1/status")
        #expect(request.query.isEmpty)
        #expect(request.header("host") == "mac.local:47800")
        #expect(request.header("ACCEPT") == "*/*")
        #expect(request.body.isEmpty)
    }

    @Test func needsMoreBytesUntilBlankLine() {
        #expect(HTTPRequestParser.parse(data("GET /v1/status HTTP/1.1\r\nHost: x\r\n")) == .incomplete(head: nil))
        #expect(HTTPRequestParser.parse(Data()) == .incomplete(head: nil))
    }

    @Test func waitsForTheWholeBody() throws {
        let head = "POST /v1/dictations?target=com.apple.Notes HTTP/1.1\r\nContent-Type: audio/wav\r\nContent-Length: 10\r\nX-Audio-Duration: 2.5\r\n\r\n"
        let partial = HTTPRequestParser.parse(data(head + "12345"))
        guard case .incomplete(let parsedHead?) = partial else { Issue.record("expected head, got \(partial)"); return }
        #expect(parsedHead.contentLength == 10)
        #expect(parsedHead.query["target"] == "com.apple.Notes")

        let full = HTTPRequestParser.parse(data(head + "1234567890"))
        guard case .complete(let request) = full else { Issue.record("expected complete, got \(full)"); return }
        #expect(request.method == "POST")
        #expect(request.path == "/v1/dictations")
        #expect(request.query["target"] == "com.apple.Notes")
        #expect(request.body == data("1234567890"))
        #expect(request.header("X-Audio-Duration") == "2.5")
    }

    @Test func ignoresBytesAfterContentLength() {
        let result = HTTPRequestParser.parse(data("POST /x HTTP/1.1\r\nContent-Length: 3\r\n\r\nabcdef"))
        guard case .complete(let request) = result else { Issue.record("expected complete"); return }
        #expect(request.body == data("abc"))
    }

    @Test func handlesBinaryBodies() {
        var bytes = data("POST /v1/dictations HTTP/1.1\r\nContent-Length: 4\r\n\r\n")
        bytes.append(contentsOf: [0x00, 0xFF, 0x0D, 0x0A])
        guard case .complete(let request) = HTTPRequestParser.parse(bytes) else { Issue.record("expected complete"); return }
        #expect([UInt8](request.body) == [0x00, 0xFF, 0x0D, 0x0A])
    }

    @Test func decodesPercentEncodedQuery() {
        let (path, query) = HTTPRequestParser.splitTarget("/v1/dictations?target=com.example.My%20App&x=")
        #expect(path == "/v1/dictations")
        #expect(query["target"] == "com.example.My App")
        #expect(query["x"] == "")
    }

    @Test func detectsExpectContinue() {
        let result = HTTPRequestParser.parse(data("POST /v1/dictations HTTP/1.1\r\nContent-Length: 100\r\nExpect: 100-continue\r\n\r\n"))
        guard case .incomplete(let head?) = result else { Issue.record("expected head"); return }
        #expect(head.expectsContinue)
    }

    @Test func rejectsBodiesOver50MB() {
        let result = HTTPRequestParser.parse(data("POST /v1/dictations HTTP/1.1\r\nContent-Length: \(50 * 1024 * 1024 + 1)\r\n\r\n"))
        #expect(result == .failure(.bodyTooLarge))
        let ok = HTTPRequestParser.parse(data("POST /v1/dictations HTTP/1.1\r\nContent-Length: \(50 * 1024 * 1024)\r\n\r\n"))
        guard case .incomplete(let head?) = ok else { Issue.record("50 MB exactly should be accepted"); return }
        #expect(head.contentLength == 50 * 1024 * 1024)
    }

    @Test func rejectsChunkedEncoding() {
        let result = HTTPRequestParser.parse(data("POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"))
        #expect(result == .failure(.unsupportedTransferEncoding))
    }

    @Test func rejectsMalformedInput() {
        if case .failure(.malformed) = HTTPRequestParser.parse(data("HELLO\r\n\r\n")) {} else { Issue.record("bad request line") }
        if case .failure(.malformed) = HTTPRequestParser.parse(data("GET / HTTP/1.1\r\nNoColon\r\n\r\n")) {} else { Issue.record("bad header") }
        if case .failure(.malformed) = HTTPRequestParser.parse(data("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n")) {} else { Issue.record("bad length") }
    }

    @Test func rejectsHugeHeaders() {
        let junk = String(repeating: "a", count: HTTPRequestParser.maxHeaderSize + 1)
        #expect(HTTPRequestParser.parse(data("GET / HTTP/1.1\r\nX: \(junk)")) == .failure(.headerTooLarge))
    }

    @Test func serializesResponsesWithLengthAndClose() {
        let response = HTTPResponse.json(200, ["ok": true])
        let text = String(decoding: response.serialized(), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: 11\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(text.contains("Content-Type: application/json; charset=utf-8\r\n"))
        #expect(text.hasSuffix("\r\n\r\n{\"ok\":true}"))
    }
}
