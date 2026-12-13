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

    func appsRequest() -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/apps"))
        request.httpMethod = "GET"
        request.timeoutInterval = Self.infoTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        return request
    }

    /// The body (the audio file) is attached by the upload task.
    func dictationRequest(target: String?, duration: TimeInterval?, contentType: String = "audio/mp4") -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/dictations"), resolvingAgainstBaseURL: false)!
        if let target, !target.isEmpty {
            components.queryItems = [URLQueryItem(name: "target", value: target)]
        }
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
}
