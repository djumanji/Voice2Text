import XCTest
@testable import Voice2TextCore

/// Runs the real client against a live server implementing docs/API.md.
/// Skipped unless `V2T_MOCK_HOST` is set (e.g. `127.0.0.1:47800`) and the server
/// accepts the code in `V2T_MOCK_CODE` (default 123456).
final class MockServerIntegrationTests: XCTestCase {
    private var host: String!
    private var code: String!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["V2T_MOCK_HOST"] else { throw XCTSkip("V2T_MOCK_HOST not set") }
        self.host = host
        self.code = env["V2T_MOCK_CODE"] ?? "123456"
    }

    private func client(code: String? = nil) -> MacClient {
        MacClient(endpoint: MacEndpoint(host: host, token: code ?? self.code)!)
    }

    private func audioFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v2t-test-\(UUID().uuidString).m4a")
        try Data(repeating: 0xAB, count: 32_000).write(to: url)
        return url
    }

    func testStatusAndApps() async throws {
        let status = try await client().status()
        XCTAssertEqual(status.apiVersion, 1)
        let apps = try await client().apps()
        XCTAssertFalse(apps.apps.isEmpty)
    }

    func testWrongCodeIsUnauthorized() async throws {
        _ = try await client(code: "000000").status() // status needs no auth
        do {
            _ = try await client(code: "000000").apps()
            XCTFail("expected 401")
        } catch {
            XCTAssertEqual(error as? MacClientError, .unauthorized)
        }
    }

    func testDictationUpload() async throws {
        let file = try audioFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let uploaded = expectation(description: "upload finished")
        uploaded.assertForOverFulfill = false
        let result = try await client().sendDictation(fileURL: file, duration: 2.0, target: "com.tinyspeck.slackmacgap") {
            uploaded.fulfill()
        }
        await fulfillment(of: [uploaded], timeout: 1)
        XCTAssertTrue(result.pasted)
        XCTAssertEqual(result.targetApp, "Slack")
        XCTAssertTrue(result.text.contains("32000 bytes"), "mock echoes the body size: \(result.text)")
    }

    func testDictationFrontmost() async throws {
        let file = try audioFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let result = try await client().sendDictation(fileURL: file, duration: nil, target: nil)
        XCTAssertNil(result.targetApp)
    }

    func testServerErrorCodes() async throws {
        let file = try audioFile()
        defer { try? FileManager.default.removeItem(at: file) }
        for (target, code) in [("mock.busy", "busy"), ("mock.no_model", "no_model")] {
            do {
                _ = try await client().sendDictation(fileURL: file, duration: 1, target: target)
                XCTFail("expected \(code)")
            } catch let MacClientError.server(_, got, _) {
                XCTAssertEqual(got, code)
            }
        }
    }

    func testUnreachablePort() async throws {
        let c = MacClient(endpoint: MacEndpoint(host: "127.0.0.1:1", token: code)!)
        do {
            _ = try await c.status()
            XCTFail("expected failure")
        } catch {
            // Connection refused surfaces as cannotConnectToHost or, at times, another network error.
            let mapped = error as? MacClientError
            XCTAssertTrue(mapped == .macAppNotRunning || mapped == .unreachable, "\(String(describing: mapped))")
        }
    }
}
