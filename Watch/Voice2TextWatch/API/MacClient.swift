import Foundation

/// URLSession client for the Mac's local HTTP API (docs/API.md).
final class MacClient: Sendable {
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
        onUploaded: @escaping @Sendable () -> Void = {}
    ) async throws -> DictationResult {
        let request = endpoint.dictationRequest(target: target, duration: duration)
        let delegate = UploadProgressDelegate(onUploaded: onUploaded)
        do {
            let (data, response) = try await session.upload(for: request, fromFile: fileURL, delegate: delegate)
            return try Self.decode(data: data, response: response)
        } catch {
            throw MacClientError.from(error)
        }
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
