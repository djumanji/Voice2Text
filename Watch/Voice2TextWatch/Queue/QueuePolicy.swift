import Foundation

/// What to do with a recording after an upload attempt failed.
enum SendDisposition: Equatable, Sendable {
    /// Throw the recording away: resending can never succeed (e.g. "No speech detected").
    case drop
    /// Keep it and try again later (Mac unreachable, busy, no model, server hiccup).
    case keep
    /// Keep it, and ask the user to re-pair (wrong code).
    case rePair

    /// WATCH_SPEC §3: 401 → re-pair; 409/503/network → keep; other 4xx and
    /// `transcription_failed` → drop.
    static func forError(_ error: MacClientError) -> SendDisposition {
        switch error {
        case .unauthorized:
            return .rePair
        case .server(let status, let code, _):
            if status == 401 || code == "unauthorized" { return .rePair }
            if code == "transcription_failed" { return .drop }
            if status == 409 || status == 503 || code == "busy" || code == "no_model" { return .keep }
            if (400..<500).contains(status) { return .drop }
            return .keep
        case .notPaired, .invalidHost:
            return .rePair
        case .hostNotFound, .macAppNotRunning, .unreachable, .timedOut, .invalidResponse, .cancelled:
            return .keep
        }
    }
}

/// What a streaming uploader does after a chunk request failed.
enum ChunkRetryAction: Equatable, Sendable {
    case retry
    /// 409 "Missing chunk n": resend from chunk n.
    case resend(from: Int)
    case fatal

    static func forError(_ error: MacClientError) -> ChunkRetryAction {
        switch error {
        case .server(let status, let code, let message):
            if status == 409, code == "bad_request" || code == nil, let n = missingChunk(in: message) {
                return .resend(from: n)
            }
            if status == 401 || status == 404 || code == "unauthorized" || code == "unknown_session" { return .fatal }
            if status == 409 || status >= 500 { return .retry }
            return .fatal
        case .unauthorized, .notPaired, .invalidHost, .cancelled:
            return .fatal
        default:
            return .retry
        }
    }

    /// "Missing chunk 5" → 5
    static func missingChunk(in message: String?) -> Int? {
        guard let message, let range = message.range(of: "Missing chunk") else { return nil }
        let digits = message[range.upperBound...].drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits)
    }
}
