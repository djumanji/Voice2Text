import Foundation

/// What the HTTP API needs from the rest of the app. Faked in tests.
protocol APIBackend: AnyObject {
    var pairingCode: String { get }
    func serverStatus() -> StatusResponse
    func appList() -> AppsResponse
    func dictate(_ upload: DictationUpload) async throws(APIError) -> DictationResponse
}

nonisolated enum APIAuth {
    static let headerName = "X-Voice2Text-Token"

    static func isAuthorized(_ request: HTTPRequest, code: String) -> Bool {
        guard !code.isEmpty, let token = request.header(headerName)?.trimmingCharacters(in: .whitespaces) else {
            return false
        }
        // Compare every byte so timing doesn't leak how much of the code matched.
        let a = Array(token.utf8), b = Array(code.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Maps requests to the endpoints in docs/API.md.
final class APIRouter {
    weak var backend: (any APIBackend)?

    init(backend: any APIBackend) {
        self.backend = backend
    }

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        guard let backend else { return .error(APIError(status: 500, code: "bad_request", message: "Server is shutting down.")) }

        if request.path == "/v1/status" {
            guard request.method == "GET" else { return methodNotAllowed() }
            return .json(200, backend.serverStatus())
        }

        guard APIAuth.isAuthorized(request, code: backend.pairingCode) else {
            return .error(.unauthorized)
        }

        switch request.path {
        case "/v1/apps":
            guard request.method == "GET" else { return methodNotAllowed() }
            return .json(200, backend.appList())

        case "/v1/dictations":
            guard request.method == "POST" else { return methodNotAllowed() }
            guard !request.body.isEmpty else { return .error(.badRequest("The request body must be the audio file.")) }
            var duration: Double?
            if let header = request.header("X-Audio-Duration") {
                guard let value = Double(header), value.isFinite, value >= 0 else {
                    return .error(.badRequest("X-Audio-Duration must be a number of seconds."))
                }
                duration = value
            }
            let target = request.query["target"].flatMap { $0.isEmpty ? nil : $0 }
            let upload = DictationUpload(
                audio: request.body, contentType: request.header("Content-Type"),
                durationSec: duration, targetBundleId: target)
            do {
                return .json(200, try await backend.dictate(upload))
            } catch {
                return .error(error)
            }

        default:
            return .error(.badRequest("Unknown endpoint \(request.path).", status: 404))
        }
    }

    private func methodNotAllowed() -> HTTPResponse {
        .error(.badRequest("Method not allowed.", status: 405))
    }
}
