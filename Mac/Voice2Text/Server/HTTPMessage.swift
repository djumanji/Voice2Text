import Foundation

/// A parsed HTTP/1.1 request. Header names are stored lowercased.
nonisolated struct HTTPRequest: Sendable, Equatable {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var body: Data
    /// The peer's IP address as the server saw it (nil in unit tests that don't set it).
    var remoteAddress: String? = nil

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// An HTTP response. Every response closes the connection (`Connection: close`).
nonisolated struct HTTPResponse: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body: Data = Data()

    static func json(_ status: Int, _ value: some Encodable) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: body)
    }

    static func error(_ error: APIError) -> HTTPResponse {
        json(error.status, ErrorBody(error: error.code, message: error.message))
    }

    /// The bytes sent on the wire.
    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reasonPhrase(status))\r\n"
        var all = headers
        all["Content-Length"] = String(body.count)
        all["Connection"] = "close"
        for (name, value) in all.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 201: "Created"
        case 202: "Accepted"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 409: "Conflict"
        case 413: "Payload Too Large"
        case 422: "Unprocessable Entity"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        default: "Status"
        }
    }
}

nonisolated struct ErrorBody: Codable, Sendable, Equatable {
    var error: String
    var message: String
}

/// An error that maps to one of the API.md error codes.
nonisolated struct APIError: Error, Sendable, Equatable {
    var status: Int
    var code: String
    var message: String

    static let unauthorized = APIError(status: 401, code: "unauthorized", message: "Missing or wrong pairing code.")
    static let busy = APIError(status: 409, code: "busy", message: "Another dictation is in progress.")
    static let noModel = APIError(status: 503, code: "no_model", message: "No speech model is installed or selected on the Mac.")

    static func badRequest(_ message: String, status: Int = 400) -> APIError {
        APIError(status: status, code: "bad_request", message: message)
    }

    static func transcriptionFailed(_ message: String) -> APIError {
        APIError(status: 500, code: "transcription_failed", message: message)
    }
}
