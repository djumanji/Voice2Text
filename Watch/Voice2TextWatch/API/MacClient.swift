import Foundation

/// URLSession client for the Mac's local HTTP API (docs/API.md).
final class MacClient: Sendable, StreamingTransport {
    let endpoint: MacEndpoint
    private let session: URLSession

    init(endpoint: MacEndpoint, session: URLSession = MacClient.makeSession()) {
        self.endpoint = endpoint
        self.session = session
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = MacEndpoint.dictationTimeout + 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    func status() async throws -> MacStatus {
        try await perform(endpoint.statusRequest())
    }

    func apps() async throws -> AppsResponse {
        try await perform(endpoint.appsRequest())
    }

    /// Uploads the audio file and waits for the transcript (up to 120 s).
    /// `onUploaded` fires once the whole body has been sent, i.e. the Mac is transcribing.
    func sendDictation(
        fileURL: URL,
        duration: TimeInterval?,
        target: String?,
        contentType: String = "audio/mp4",
        deliver: DeliverMode? = nil,
        recordedAt: Date? = nil,
        onUploaded: @escaping @Sendable () -> Void = {}
    ) async throws -> DictationResult {
        let request = endpoint.dictationRequest(
            target: target, duration: duration, contentType: contentType, deliver: deliver, recordedAt: recordedAt)
        let delegate = UploadProgressDelegate(onUploaded: onUploaded)
        do {
            let (data, response) = try await session.upload(for: request, fromFile: fileURL, delegate: delegate)
            return try Self.decode(data: data, response: response)
        } catch {
            throw MacClientError.from(error)
        }
    }

    // MARK: v2 streaming sessions

    func createSession(target: String?) async throws -> String {
        let created: SessionCreated = try await perform(endpoint.createSessionRequest(target: target))
        return created.sessionId
    }

    func sendChunk(sessionId: String, seq: Int, data: Data) async throws -> ChunkAck {
        do {
            let (body, response) = try await session.upload(
                for: endpoint.audioChunkRequest(sessionId: sessionId, seq: seq), from: data)
            return try Self.decode(data: body, response: response)
        } catch {
            throw MacClientError.from(error)
        }
    }

    func finishSession(sessionId: String, target: String?, deliver: DeliverMode) async throws -> DictationResult {
        try await perform(endpoint.finishSessionRequest(sessionId: sessionId, target: target, deliver: deliver))
    }

    /// Presses Return on the Mac (in `target`, or the app the last dictation went to). True if it was pressed.
    func pressReturn(target: String?) async -> Bool {
        struct Pressed: Decodable { let pressed: Bool }
        guard let result: Pressed = try? await perform(endpoint.pressReturnRequest(target: target)) else { return false }
        return result.pressed
    }

    /// The app's icon as PNG data, or nil (older Macs, unknown app).
    func appIcon(bundleId: String) async -> Data? {
        guard let (data, response) = try? await session.data(for: endpoint.appIconRequest(bundleId: bundleId)),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        return data
    }

    /// Best effort: errors are ignored (the session expires after 60 s anyway).
    func cancelSession(sessionId: String) async {
        _ = try? await session.data(for: endpoint.cancelSessionRequest(sessionId: sessionId))
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        do {
            let (data, response) = try await session.data(for: request)
            return try Self.decode(data: data, response: response)
        } catch {
            throw MacClientError.from(error)
        }
    }

    /// Maps a raw HTTP response onto a decoded body or a `MacClientError`.
    static func decode<T: Decodable>(data: Data, response: URLResponse) throws -> T {
        guard let http = response as? HTTPURLResponse else { throw MacClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let body = try? JSONDecoder().decode(APIErrorBody.self, from: data)
            if http.statusCode == 401 || body?.error == "unauthorized" { throw MacClientError.unauthorized }
            throw MacClientError.server(status: http.statusCode, code: body?.error, message: body?.message)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MacClientError.invalidResponse
        }
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let onUploaded: @Sendable () -> Void

    init(onUploaded: @escaping @Sendable () -> Void) {
        self.onUploaded = onUploaded
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        if totalBytesExpectedToSend > 0, totalBytesSent >= totalBytesExpectedToSend {
            onUploaded()
        }
    }
}
