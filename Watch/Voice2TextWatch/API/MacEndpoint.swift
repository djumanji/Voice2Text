import Foundation

/// Builds the HTTP requests described in docs/API.md.
struct MacEndpoint: Equatable, Sendable {
    static let defaultPort = 47800
    static let tokenHeader = "X-Voice2Text-Token"
    static let durationHeader = "X-Audio-Duration"
    static let infoTimeout: TimeInterval = 10
    static let dictationTimeout: TimeInterval = 120

    let baseURL: URL
    let token: String

    /// `host` is what the user typed: `Cemres-MacBook-Pro.local`, `192.168.1.20`,
    /// optionally with `http://` or `:port`. Returns nil if it can't be a host.
    init?(host: String, token: String) {
        guard let url = Self.baseURL(from: host) else { return nil }
        self.baseURL = url
        self.token = token
    }

    static func baseURL(from input: String) -> URL? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["http://", "https://"] where host.lowercased().hasPrefix(scheme) {
            host.removeFirst(scheme.count)
        }
        if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace }) else { return nil }

        var port = defaultPort
        let colons = host.filter { $0 == ":" }.count
        if host.hasPrefix("[") {
            // [IPv6] or [IPv6]:port
            if let close = host.firstIndex(of: "]") {
                let rest = host[host.index(after: close)...]
                if rest.hasPrefix(":") {
                    guard let p = Int(rest.dropFirst()) else { return nil }
                    port = p
                } else if !rest.isEmpty {
                    return nil
                }
                host = String(host[...close])
            } else {
                return nil
            }
        } else if colons == 1 {
            let parts = host.split(separator: ":", omittingEmptySubsequences: false)
            guard let p = Int(parts[1]) else { return nil }
            host = String(parts[0])
            port = p
        } else if colons > 1 {
            host = "[\(host)]" // bare IPv6
        }
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }
        return URL(string: "http://\(host):\(port)")
    }

    func statusRequest() -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/status"))
        request.httpMethod = "GET"
        request.timeoutInterval = Self.infoTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// `GET /v1/apps/icon?bundleId=…&size=…` → PNG.
    func appIconRequest(bundleId: String, size: Int = 48) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/apps/icon"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "bundleId", value: bundleId), URLQueryItem(name: "size", value: String(size))]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.timeoutInterval = Self.infoTimeout
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        return request
    }

    func appsRequest() -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/apps"))
        request.httpMethod = "GET"
        request.timeoutInterval = Self.infoTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        return request
    }

    /// The body (the audio file) is attached by the upload task.
    /// `deliver` and `recordedAt` are API v2 and only sent when given (queued recordings).
    func dictationRequest(
        target: String?,
        duration: TimeInterval?,
        contentType: String = "audio/mp4",
        deliver: DeliverMode? = nil,
        recordedAt: Date? = nil
    ) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/dictations"), resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = []
        if let target, !target.isEmpty { items.append(URLQueryItem(name: "target", value: target)) }
        if let deliver { items.append(URLQueryItem(name: "deliver", value: deliver.rawValue)) }
        if let recordedAt { items.append(URLQueryItem(name: "recordedAt", value: Self.iso8601(recordedAt))) }
        if !items.isEmpty { components.queryItems = items }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.dictationTimeout
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        if let duration, duration > 0 {
            request.setValue(String(format: "%.2f", duration), forHTTPHeaderField: Self.durationHeader)
        }
        return request
    }

    /// UTC, e.g. `2026-12-14T09:30:00Z` (ISO 8601 with a time zone, and no characters that need escaping).
    static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    // MARK: v2 streaming sessions

    static let chunkTimeout: TimeInterval = 30

    private func jsonRequest(path: String, method: String, body: [String: Any]?, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    /// `POST /v2/sessions`
    func createSessionRequest(target: String?) -> URLRequest {
        jsonRequest(path: "v2/sessions", method: "POST", body: [
            "target": (target?.isEmpty == false ? target! as Any : NSNull()),
            "sampleRate": 16000,
            "format": "pcm_s16le",
        ], timeout: Self.infoTimeout)
    }

    /// `POST /v2/sessions/<id>/audio?seq=<n>`. The PCM body is attached by the upload task.
    func audioChunkRequest(sessionId: String, seq: Int) -> URLRequest {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v2/sessions/\(sessionId)/audio"),
            resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "seq", value: String(seq))]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.chunkTimeout
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        return request
    }

    /// `POST /v2/sessions/<id>/finish`
    func finishSessionRequest(sessionId: String, target: String?, deliver: DeliverMode) -> URLRequest {
        jsonRequest(path: "v2/sessions/\(sessionId)/finish", method: "POST", body: [
            "target": (target?.isEmpty == false ? target! as Any : NSNull()),
            "deliver": deliver.rawValue,
        ], timeout: Self.dictationTimeout)
    }

    /// `POST /v1/keys/return?target=…`: press Return in the app the text went to.
    func pressReturnRequest(target: String?) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/keys/return"), resolvingAgainstBaseURL: false)!
        if let target { components.queryItems = [URLQueryItem(name: "target", value: target)] }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.infoTimeout
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        return request
    }

    /// `DELETE /v2/sessions/<id>`
    func cancelSessionRequest(sessionId: String) -> URLRequest {
        jsonRequest(path: "v2/sessions/\(sessionId)", method: "DELETE", body: nil, timeout: Self.infoTimeout)
    }
}
