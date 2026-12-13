import Foundation

/// The request line and headers, available as soon as the blank line has arrived.
nonisolated struct HTTPRequestHead: Sendable, Equatable {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var contentLength: Int
    /// Byte offset where the body starts in the receive buffer.
    var bodyOffset: Int

    var expectsContinue: Bool {
        headers["expect"]?.lowercased() == "100-continue"
    }
}

nonisolated enum HTTPParseError: Error, Equatable {
    case malformed(String)
    case headerTooLarge
    case bodyTooLarge
    case unsupportedTransferEncoding
}

nonisolated enum HTTPParseResult: Equatable {
    /// More bytes are needed. `head` is set once the headers are complete.
    case incomplete(head: HTTPRequestHead?)
    case complete(HTTPRequest)
    case failure(HTTPParseError)
}

/// A minimal HTTP/1.1 request parser: one request per connection, bodies
/// delimited by Content-Length only (no chunked encoding).
nonisolated enum HTTPRequestParser {
    static let maxHeaderSize = 16 * 1024
    static let maxBodySize = 50 * 1024 * 1024

    private static let headerTerminator = Data("\r\n\r\n".utf8)

    static func parse(_ buffer: Data) -> HTTPParseResult {
        guard let range = buffer.range(of: headerTerminator) else {
            return buffer.count > maxHeaderSize ? .failure(.headerTooLarge) : .incomplete(head: nil)
        }
        let headEnd = range.lowerBound - buffer.startIndex
        guard headEnd <= maxHeaderSize else { return .failure(.headerTooLarge) }

        let head: HTTPRequestHead
        switch parseHead(buffer.prefix(headEnd), bodyOffset: headEnd + headerTerminator.count) {
        case .success(let parsed): head = parsed
        case .failure(let error): return .failure(error)
        }

        let available = buffer.count - head.bodyOffset
        guard available >= head.contentLength else { return .incomplete(head: head) }

        let start = buffer.startIndex + head.bodyOffset
        let body = Data(buffer[start ..< start + head.contentLength])
        return .complete(HTTPRequest(
            method: head.method, path: head.path, query: head.query, headers: head.headers, body: body))
    }

    private static func parseHead(_ data: Data, bodyOffset: Int) -> Result<HTTPRequestHead, HTTPParseError> {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return .failure(.malformed("Headers are not text"))
        }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else {
            return .failure(.malformed("Bad request line"))
        }

        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else {
                return .failure(.malformed("Bad header line"))
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .failure(.malformed("Empty header name")) }
            headers[name] = value
        }

        if let encoding = headers["transfer-encoding"], encoding.lowercased() != "identity" {
            return .failure(.unsupportedTransferEncoding)
        }

        var contentLength = 0
        if let value = headers["content-length"] {
            guard let length = Int(value), length >= 0 else {
                return .failure(.malformed("Bad Content-Length"))
            }
            contentLength = length
        }
        guard contentLength <= maxBodySize else { return .failure(.bodyTooLarge) }

        let (path, query) = splitTarget(String(parts[1]))
        return .success(HTTPRequestHead(
            method: String(parts[0]).uppercased(), path: path, query: query,
            headers: headers, contentLength: contentLength, bodyOffset: bodyOffset))
    }

    /// Splits "/v1/dictations?target=com.apple.Notes" into a path and decoded query items.
    static func splitTarget(_ target: String) -> (String, [String: String]) {
        guard let components = URLComponents(string: target) else { return (target, [:]) }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        let path = components.path.isEmpty ? "/" : components.path
        return (path, query)
    }
}
