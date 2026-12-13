import Foundation

/// Everything that can go wrong talking to the Mac, with a message fit for a watch screen.
enum MacClientError: Error, Equatable, Sendable {
    case notPaired
    case invalidHost
    case hostNotFound
    case macAppNotRunning
    case unreachable
    case timedOut
    case unauthorized
    case server(status: Int, code: String?, message: String?)
    case invalidResponse
    case cancelled

    static func from(_ error: Error) -> MacClientError {
        if let error = error as? MacClientError { return error }
        if error is CancellationError { return .cancelled }
        guard let urlError = error as? URLError else { return .unreachable }
        switch urlError.code {
        case .timedOut:
            return .timedOut
        case .cannotFindHost, .dnsLookupFailed:
            return .hostNotFound
        case .cannotConnectToHost:
            return .macAppNotRunning
        case .badURL, .unsupportedURL, .appTransportSecurityRequiresSecureConnection:
            return .invalidHost
        case .cancelled:
            return .cancelled
        case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData, .cannotDecodeRawData:
            return .invalidResponse
        default:
            return .unreachable
        }
    }

    var userMessage: String {
        switch self {
        case .notPaired:
            return "Not paired yet. Enter the Mac host and code in Settings."
        case .invalidHost:
            return "That Mac host doesn't look right. Check it in Settings."
        case .hostNotFound:
            return "Can't find the Mac. Check the host in Settings (or use its IP), and that the watch is on the same Wi-Fi."
        case .macAppNotRunning:
            return "Can't connect to Voice2Text on the Mac. Is the Mac app running, on the same Wi-Fi?"
        case .unreachable:
            return "Can't reach the Mac. Is it awake, on the same Wi-Fi, with Voice2Text running?"
        case .timedOut:
            return "The Mac took too long to answer. Try again."
        case .unauthorized:
            return "Pairing code changed. Re-enter it in Settings."
        case .server(let status, let code, let message):
            switch code {
            case "unauthorized":
                return MacClientError.unauthorized.userMessage
            case "no_model":
                return "No speech model on the Mac. Install or pick one in Voice2Text on the Mac."
            case "busy":
                return "The Mac is busy with another dictation. Try again in a moment."
            case "transcription_failed":
                return "Transcription failed" + (message.map { ": \($0)" } ?? ". Try again.")
            case "paste_failed":
                return "Couldn't paste. The text is on the Mac clipboard."
            case "bad_request":
                return "The Mac rejected the recording" + (message.map { ": \($0)" } ?? ".")
            default:
                return message ?? "The Mac returned an error (HTTP \(status))."
            }
        case .invalidResponse:
            return "Got an unexpected reply from the Mac. Are both apps up to date?"
        case .cancelled:
            return "Cancelled."
        }
    }

    /// Whether re-sending the same recording could help.
    var isRetryable: Bool {
        switch self {
        case .notPaired, .invalidHost, .unauthorized, .cancelled: return false
        case .server(_, let code, _): return code != "unauthorized" && code != "bad_request"
        default: return true
        }
    }

    /// Fixing this needs a trip to Settings.
    var needsSettings: Bool {
        switch self {
        case .notPaired, .invalidHost, .hostNotFound, .unauthorized: return true
        case .server(_, let code, _): return code == "unauthorized"
        default: return false
        }
    }
}
