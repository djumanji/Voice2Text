import OSLog
import Foundation

/// What the HTTP API needs from the rest of the app. Faked in tests.
protocol APIBackend: AnyObject {
    var pairingCode: String { get }
    func serverStatus() -> StatusResponse
    func appList() -> AppsResponse
    func dictate(_ upload: DictationUpload) async throws(APIError) -> DictationResponse
    func createSession(target: String?) async throws(APIError) -> SessionCreatedResponse
    func appendAudio(sessionId: UUID, seq: Int, pcm: Data) async throws(APIError) -> AudioAckResponse
    func finishSession(id: UUID, target: String?, deliver: DeliverMode) async throws(APIError) -> DictationResponse
    func cancelSession(id: UUID) throws(APIError)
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
        let started = Date()
        let response = await route(request)
        // One line per watch request (Console.app → subsystem com.cemreuludag.Voice2Text, category API).
        let line = "\(request.method) \(request.path) → \(response.status) (\(request.body.count) B, \(String(format: "%.2f", Date().timeIntervalSince(started)))s)"
        Self.log.notice("\(line, privacy: .public)")
        RequestLog.append(line, error: response.status >= 400 ? String(data: response.body.prefix(200), encoding: .utf8) : nil)
        return response
    }

    private static let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "API")

    private func route(_ request: HTTPRequest) async -> HTTPResponse {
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
            var deliver = DeliverMode.paste
            if let raw = request.query["deliver"], !raw.isEmpty {
                guard let mode = DeliverMode(rawValue: raw) else { return .error(.badRequest("deliver must be paste or history.")) }
                deliver = mode
            }
            var recordedAt: Date?
            if let raw = request.query["recordedAt"], !raw.isEmpty {
                guard let date = Self.parseDate(raw) else { return .error(.badRequest("recordedAt must be ISO 8601.")) }
                recordedAt = date
            }
            let upload = DictationUpload(
                audio: request.body, contentType: request.header("Content-Type"),
                durationSec: duration, targetBundleId: target, deliver: deliver, recordedAt: recordedAt)
            do {
                return .json(200, try await backend.dictate(upload))
            } catch {
                return .error(error)
            }

        default:
            if request.path.hasPrefix("/v2/sessions") { return await handleSessions(request, backend: backend) }
            return .error(.badRequest("Unknown endpoint \(request.path).", status: 404))
        }
    }

    static let maxChunkBytes = 1 << 20

    private func handleSessions(_ request: HTTPRequest, backend: any APIBackend) async -> HTTPResponse {
        let parts = request.path.split(separator: "/").map(String.init) // ["v2","sessions",id?,action?]
        guard parts.count >= 2, parts.count <= 4 else { return unknown(request) }
        do {
            if parts.count == 2 {
                guard request.method == "POST" else { return methodNotAllowed() }
                var create = SessionCreateRequest()
                if !request.body.isEmpty {
                    guard let decoded = try? JSONDecoder().decode(SessionCreateRequest.self, from: request.body) else {
                        return .error(.badRequest("The body must be JSON."))
                    }
                    create = decoded
                }
                if let rate = create.sampleRate, rate != 16_000 { return .error(.badRequest("sampleRate must be 16000.")) }
                if let format = create.format, format != "pcm_s16le" { return .error(.badRequest("format must be pcm_s16le.")) }
                let target = create.target.flatMap { $0.isEmpty ? nil : $0 }
                return .json(201, try await backend.createSession(target: target))
            }
            guard let id = UUID(uuidString: parts[2]) else { return .error(SessionError.unknown.apiError) }
            if parts.count == 3 {
                guard request.method == "DELETE" else { return methodNotAllowed() }
                try backend.cancelSession(id: id)
                return HTTPResponse(status: 204)
            }
            switch parts[3] {
            case "audio":
                guard request.method == "POST" else { return methodNotAllowed() }
                guard let seq = request.query["seq"].flatMap({ Int($0) }), seq >= 0 else {
                    return .error(.badRequest("seq must be a number from 0."))
                }
                guard !request.body.isEmpty, request.body.count % 2 == 0 else {
                    return .error(.badRequest("The body must be 16-bit PCM (an even, non-zero number of bytes)."))
                }
                guard request.body.count <= Self.maxChunkBytes else {
                    return .error(.badRequest("Chunks can be at most 1 MB.", status: 413))
                }
                return .json(200, try await backend.appendAudio(sessionId: id, seq: seq, pcm: request.body))
            case "finish":
                guard request.method == "POST" else { return methodNotAllowed() }
                var finish = SessionFinishRequest()
                if !request.body.isEmpty {
                    guard let decoded = try? JSONDecoder().decode(SessionFinishRequest.self, from: request.body) else {
                        return .error(.badRequest("The body must be JSON."))
                    }
                    finish = decoded
                }
                var deliver = DeliverMode.paste
                if let raw = finish.deliver {
                    guard let mode = DeliverMode(rawValue: raw) else { return .error(.badRequest("deliver must be paste or history.")) }
                    deliver = mode
                }
                let target = finish.target.flatMap { $0.isEmpty ? nil : $0 }
                return .json(200, try await backend.finishSession(id: id, target: target, deliver: deliver))
            default:
                return unknown(request)
            }
        } catch {
            return .error(error)
        }
    }

    private func unknown(_ request: HTTPRequest) -> HTTPResponse {
        .error(.badRequest("Unknown endpoint \(request.path).", status: 404))
    }

    static func parseDate(_ raw: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: raw) ?? fractional.date(from: raw)
    }

    private func methodNotAllowed() -> HTTPResponse {
        .error(.badRequest("Method not allowed.", status: 405))
    }
}


/// A short text log of watch requests: ~/Library/Logs/Voice2Text/requests.log (last ~500 lines).
nonisolated enum RequestLog {
    private static let url = URL.libraryDirectory.appending(path: "Logs/Voice2Text/requests.log")
    private static let queue = DispatchQueue(label: "Voice2Text.RequestLog")

    static func append(_ line: String, error: String?) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) \(line)\(error.map { " " + $0 } ?? "")\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var lines = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) ?? []
            lines.append(String(text.dropLast()))
            if lines.count > 500 { lines.removeFirst(lines.count - 500) }
            try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
