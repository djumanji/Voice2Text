import XCTest
@testable import Voice2TextCore

private actor FakeTransport: StreamingTransport {
    var statusResult: Result<MacStatus, MacClientError> = .success(MacStatus(name: "m", apiVersion: 2, model: nil, ready: true, features: ["streaming"]))
    var sent: [Int] = []
    var cancelled = false
    /// Errors to throw (once each) for the given attempt number of sendChunk.
    var failures: [Int: MacClientError] = [:]
    var calls = 0

    func setStatus(_ s: Result<MacStatus, MacClientError>) { statusResult = s }
    func setFailures(_ f: [Int: MacClientError]) { failures = f }

    func status() async throws -> MacStatus { try statusResult.get() }
    func createSession(target: String?) async throws -> String { "sid" }
    func sendChunk(sessionId: String, seq: Int, data: Data) async throws -> ChunkAck {
        calls += 1
        if let e = failures.removeValue(forKey: calls) { throw e }
        sent.append(seq)
        return ChunkAck(received: seq, partial: "words \(seq)", audioSec: Double(seq + 1))
    }
    func finishSession(sessionId: String, target: String?, deliver: DeliverMode) async throws -> DictationResult {
        DictationResult(id: "1", text: "done", words: 1, durationSec: 1, wpm: 60, pasted: true, targetApp: "Slack", routedBy: "target")
    }
    func cancelSession(sessionId: String) async { cancelled = true }
}

final class StreamUploaderTests: XCTestCase {
    func testSendsInOrderAndFinishes() async throws {
        let t = FakeTransport()
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: [0.01]) { _ in }
        await uploader.start()
        for i in 0..<5 { await uploader.append(Data([UInt8(i)])) }
        let r = try await uploader.finish(target: nil)
        XCTAssertEqual(r.text, "done")
        let sent = await t.sent
        XCTAssertEqual(sent, [0, 1, 2, 3, 4])
    }

    func testRetriesNetworkErrorThenContinues() async throws {
        let t = FakeTransport()
        await t.setFailures([2: .timedOut])
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: [0.01, 0.01]) { _ in }
        await uploader.start()
        for i in 0..<3 { await uploader.append(Data([UInt8(i)])) }
        _ = try await uploader.finish(target: nil)
        let sent = await t.sent
        XCTAssertEqual(sent, [0, 1, 2])
    }

    func testResendsFromGapOn409() async throws {
        let t = FakeTransport()
        // 2nd request (seq 1) answers "Missing chunk 0": the client must go back to 0.
        await t.setFailures([2: .server(status: 409, code: "bad_request", message: "Missing chunk 0")])
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: [0.01]) { _ in }
        await uploader.start()
        for i in 0..<3 { await uploader.append(Data([UInt8(i)])) }
        _ = try await uploader.finish(target: nil)
        let sent = await t.sent
        XCTAssertEqual(sent, [0, 0, 1, 2])
    }

    func testPersistentFailureMakesStreamNotLive() async throws {
        let t = FakeTransport()
        await t.setFailures([1: .timedOut, 2: .timedOut, 3: .timedOut])
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: [0.01, 0.01]) { _ in }
        await uploader.start()
        await uploader.append(Data([1]))
        do {
            _ = try await uploader.finish(target: nil)
            XCTFail("expected notLive")
        } catch {
            XCTAssertEqual(error as? StreamError, .notLive)
        }
        let state = await uploader.state
        XCTAssertEqual(state, .failed)
    }

    func testV1MacIsUnavailable() async throws {
        let t = FakeTransport()
        await t.setStatus(.success(MacStatus(name: "m", apiVersion: 1, model: nil, ready: true)))
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: []) { _ in }
        await uploader.start()
        await uploader.append(Data([1]))
        do { _ = try await uploader.finish(target: nil); XCTFail() } catch { XCTAssertEqual(error as? StreamError, .notLive) }
        let state = await uploader.state
        XCTAssertEqual(state, .unavailable)
    }

    func testPartialsAreReported() async throws {
        let t = FakeTransport()
        let box = NSLockedBox()
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: []) { box.set($0) }
        await uploader.start()
        await uploader.append(Data([1]))
        await uploader.append(Data([2]))
        _ = try await uploader.finish(target: nil)
        XCTAssertEqual(box.value, "words 1")
    }

    func testCancelDeletesSession() async {
        let t = FakeTransport()
        let uploader = StreamUploader(transport: t, target: nil, retryDelays: []) { _ in }
        await uploader.start()
        await uploader.cancel()
        let cancelled = await t.cancelled
        XCTAssertTrue(cancelled)
    }
}

private final class NSLockedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _v = ""
    func set(_ s: String) { lock.lock(); _v = s; lock.unlock() }
    var value: String { lock.lock(); defer { lock.unlock() }; return _v }
}
