import XCTest
@testable import Voice2TextCore

final class ErrorMappingTests: XCTestCase {
    func testURLErrorMapping() {
        XCTAssertEqual(MacClientError.from(URLError(.timedOut)), .timedOut)
        XCTAssertEqual(MacClientError.from(URLError(.cannotFindHost)), .hostNotFound)
        XCTAssertEqual(MacClientError.from(URLError(.dnsLookupFailed)), .hostNotFound)
        XCTAssertEqual(MacClientError.from(URLError(.cannotConnectToHost)), .macAppNotRunning)
        XCTAssertEqual(MacClientError.from(URLError(.notConnectedToInternet)), .unreachable)
        XCTAssertEqual(MacClientError.from(URLError(.networkConnectionLost)), .unreachable)
        XCTAssertEqual(MacClientError.from(URLError(.appTransportSecurityRequiresSecureConnection)), .invalidHost)
        XCTAssertEqual(MacClientError.from(URLError(.cancelled)), .cancelled)
        XCTAssertEqual(MacClientError.from(CancellationError()), .cancelled)
        XCTAssertEqual(MacClientError.from(MacClientError.unauthorized), .unauthorized)
    }

    func testMessages() {
        XCTAssertEqual(MacClientError.unauthorized.userMessage, "Pairing code changed. Re-enter it in Settings.")
        XCTAssertEqual(MacClientError.server(status: 401, code: "unauthorized", message: nil).userMessage,
                       "Pairing code changed. Re-enter it in Settings.")
        XCTAssertTrue(MacClientError.server(status: 503, code: "no_model", message: nil).userMessage.contains("No speech model"))
        XCTAssertTrue(MacClientError.server(status: 409, code: "busy", message: nil).userMessage.contains("busy"))
        XCTAssertEqual(MacClientError.server(status: 500, code: "transcription_failed", message: "decoder crashed").userMessage,
                       "Transcription failed: decoder crashed")
        XCTAssertEqual(MacClientError.server(status: 418, code: "weird", message: "Teapot").userMessage, "Teapot")
        XCTAssertEqual(MacClientError.server(status: 500, code: nil, message: nil).userMessage,
                       "The Mac returned an error (HTTP 500).")
        XCTAssertTrue(MacClientError.timedOut.userMessage.contains("too long"))
        XCTAssertTrue(MacClientError.unreachable.userMessage.contains("same Wi-Fi"))
        XCTAssertTrue(MacClientError.macAppNotRunning.userMessage.contains("running"))
        XCTAssertTrue(MacClientError.hostNotFound.userMessage.contains("host"))
    }

    func testRetryAndSettingsHints() {
        XCTAssertTrue(MacClientError.timedOut.isRetryable)
        XCTAssertTrue(MacClientError.unreachable.isRetryable)
        XCTAssertTrue(MacClientError.server(status: 409, code: "busy", message: nil).isRetryable)
        XCTAssertFalse(MacClientError.unauthorized.isRetryable)
        XCTAssertTrue(MacClientError.unauthorized.needsSettings)
        XCTAssertFalse(MacClientError.timedOut.needsSettings)
    }

    func testRecordingMath() {
        XCTAssertEqual(RecordingMath.elapsedString(0), "0:00")
        XCTAssertEqual(RecordingMath.elapsedString(7.9), "0:07")
        XCTAssertEqual(RecordingMath.elapsedString(83), "1:23")
        XCTAssertEqual(RecordingMath.normalizedLevel(decibels: -160), 0)
        XCTAssertEqual(RecordingMath.normalizedLevel(decibels: 0), 1)
        XCTAssertEqual(RecordingMath.normalizedLevel(decibels: -25), 0.5, accuracy: 0.001)
        XCTAssertEqual(RecordingMath.normalizedLevel(decibels: -.infinity), 0)
    }
}
