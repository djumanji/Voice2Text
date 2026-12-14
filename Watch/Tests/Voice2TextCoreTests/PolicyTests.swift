import XCTest
@testable import Voice2TextCore

final class PolicyTests: XCTestCase {
    private func server(_ status: Int, _ code: String?, _ message: String? = nil) -> MacClientError {
        .server(status: status, code: code, message: message)
    }

    func testQueueDispositions() {
        XCTAssertEqual(SendDisposition.forError(.unauthorized), .rePair)
        XCTAssertEqual(SendDisposition.forError(server(401, "unauthorized")), .rePair)
        XCTAssertEqual(SendDisposition.forError(server(409, "busy")), .keep)
        XCTAssertEqual(SendDisposition.forError(server(503, "no_model")), .keep)
        XCTAssertEqual(SendDisposition.forError(server(500, "transcription_failed", "No speech detected.")), .drop)
        XCTAssertEqual(SendDisposition.forError(server(400, "bad_request")), .drop)
        XCTAssertEqual(SendDisposition.forError(server(413, "bad_request")), .drop)
        XCTAssertEqual(SendDisposition.forError(server(500, nil)), .keep)
        for e: MacClientError in [.unreachable, .timedOut, .macAppNotRunning, .hostNotFound, .invalidResponse, .cancelled] {
            XCTAssertEqual(SendDisposition.forError(e), .keep, "\(e)")
        }
    }

    func testChunkRetryActions() {
        XCTAssertEqual(ChunkRetryAction.forError(server(409, "bad_request", "Missing chunk 12")), .resend(from: 12))
        XCTAssertEqual(ChunkRetryAction.forError(server(404, "unknown_session")), .fatal)
        XCTAssertEqual(ChunkRetryAction.forError(.unauthorized), .fatal)
        XCTAssertEqual(ChunkRetryAction.forError(server(409, "busy")), .retry)
        XCTAssertEqual(ChunkRetryAction.forError(.timedOut), .retry)
        XCTAssertEqual(ChunkRetryAction.forError(.unreachable), .retry)
        XCTAssertEqual(ChunkRetryAction.forError(server(400, "bad_request", "bad")), .fatal)
        XCTAssertEqual(ChunkRetryAction.missingChunk(in: "Missing chunk 7."), 7)
        XCTAssertNil(ChunkRetryAction.missingChunk(in: nil))
    }
}
