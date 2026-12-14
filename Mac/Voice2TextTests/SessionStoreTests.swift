import Foundation
import Testing
@testable import Voice2Text

nonisolated final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_000_000)
    var now: Date { lock.withLock { value } }
    func advance(_ s: TimeInterval) { lock.withLock { value.addTimeInterval(s) } }
}

/// The error thrown by `body`, if any.
func thrown(_ body: () throws(SessionError) -> some Any) -> SessionError? {
    do { _ = try body(); return nil } catch { return error }
}

struct SessionStoreTests {
    let clock = TestClock()
    func makeStore() -> SessionStore { SessionStore(clock: { [clock] in clock.now }) }
    let chunk = [Float](repeating: 0.1, count: 16_000)

    @Test func appendsInOrderAndDedupes() throws {
        var store = makeStore()
        let id = store.create(target: nil).id
        let r1 = try store.append(id: id, seq: 0, samples: chunk)
        #expect(r1 == .appended) 
        let r2 = try store.append(id: id, seq: 1, samples: chunk)
        #expect(r2 == .appended) 
        let r3 = try store.append(id: id, seq: 1, samples: chunk)
        #expect(r3 == .duplicate) 
        let r4 = try store.append(id: id, seq: 0, samples: chunk)
        #expect(r4 == .duplicate) 
        #expect(store.session?.samples.count == 32_000)
        #expect(store.session?.nextSeq == 2)
        #expect(store.session?.audioSec == 2)
    }

    @Test func gapIsRejectedWithExpectedSeq() throws {
        var store = makeStore()
        let id = store.create(target: nil).id
        _ = try store.append(id: id, seq: 0, samples: chunk)
        #expect(thrown { () throws(SessionError) in try store.append(id: id, seq: 3, samples: chunk) } == SessionError.gap(expected: 1))
        #expect(SessionError.gap(expected: 1).apiError.status == 409)
        #expect(SessionError.gap(expected: 1).apiError.message == "Missing chunk 1")
        // The client resends from 1.
        let r5 = try store.append(id: id, seq: 1, samples: chunk)
        #expect(r5 == .appended) 
        #expect(store.session?.samples.count == 32_000)
    }

    @Test func expiresAfter60SecondsIdle() throws {
        var store = makeStore()
        let id = store.create(target: "t").id
        clock.advance(59)
        _ = try store.append(id: id, seq: 0, samples: chunk) // activity resets the timer
        clock.advance(59)
        #expect(store.isActive(id))
        clock.advance(2)
        #expect(!store.isActive(id))
        #expect(thrown { () throws(SessionError) in try store.append(id: id, seq: 1, samples: chunk) } == SessionError.unknown)
        #expect(store.session == nil)
    }

    @Test func expireIfNeededReturnsTheId() {
        var store = makeStore()
        let id = store.create(target: nil).id
        let r6 = store.expireIfNeeded()
        #expect(r6 == nil) 
        clock.advance(61)
        let r7 = store.expireIfNeeded()
        #expect(r7 == id) 
        #expect(store.session == nil)
    }

    @Test func oneActiveSession() throws {
        var store = makeStore()
        let first = store.create(target: nil)
        #expect(first.replaced == nil)
        let second = store.create(target: nil)
        #expect(second.replaced == first.id)
        #expect(thrown { () throws(SessionError) in try store.append(id: first.id, seq: 0, samples: chunk) } == SessionError.unknown)
        let r8 = try store.append(id: second.id, seq: 0, samples: chunk)
        #expect(r8 == .appended) 
    }

    @Test func closeAndUnknown() throws {
        var store = makeStore()
        let id = store.create(target: nil).id
        let r9 = store.close(id: UUID())
        #expect(r9 == nil) 
        let r10 = store.close(id: id)?.id == id
        #expect(r10) 
        #expect(thrown { () throws(SessionError) in try store.append(id: id, seq: 0, samples: chunk) } == SessionError.unknown)
        #expect(SessionError.unknown.apiError.status == 404)
        #expect(SessionError.unknown.apiError.code == "unknown_session")
    }

    @Test func finishingMarksSession() throws {
        var store = makeStore()
        let id = store.create(target: nil).id
        let s = try store.markFinishing(id: id)
        #expect(s.finishing)
        #expect(store.session?.finishing == true)
    }
}

struct PartialSchedulerTests {
    @Test func throttlesAndSkipsWhileRunning() {
        var s = PartialScheduler()
        let t0 = Date(timeIntervalSince1970: 0)
        let r11 = s.shouldStart(now: t0, audioSec: 0.2)
        #expect(!r11) // too short
        let r12 = s.shouldStart(now: t0, audioSec: 1)
        #expect(r12) 
        s.didStart(now: t0)
        let r13 = s.shouldStart(now: t0.addingTimeInterval(5), audioSec: 6)
        #expect(!r13) // still running
        s.didFinish()
        let r14 = s.shouldStart(now: t0.addingTimeInterval(0.1), audioSec: 2)
        #expect(!r14) // < 0.2 s since start
        let r15 = s.shouldStart(now: t0.addingTimeInterval(0.25), audioSec: 2)
        #expect(r15) 
    }

    @Test func windowIsLast12SecondsOnceLonger() {
        let short = [Float](repeating: 0, count: 16_000 * 12)
        #expect(PartialScheduler.window(short).count == short.count)
        let long = (0..<(16_000 * 20)).map { Float($0 % 7) }
        let w = PartialScheduler.window(long)
        #expect(w.count == 16_000 * 12)
        #expect(Array(w) == Array(long.suffix(16_000 * 12)))
    }

    @Test func windowedTextDropsTheCutFirstWord() {
        #expect(PartialScheduler.cleanWindowText("ning, I will send it") == "…I will send it")
        #expect(PartialScheduler.cleanWindowText("hello") == "hello")
    }

    @Test func laterBatchGroupsWithinTenSeconds() {
        var b = LaterBatch()
        let t = Date(timeIntervalSince1970: 0)
        let r16 = b.register(now: t)
        #expect(r16 == 0) 
        let r17 = b.register(now: t.addingTimeInterval(4))
        #expect(r17 == 1) 
        let r18 = b.register(now: t.addingTimeInterval(9))
        #expect(r18 == 2) 
        let r19 = b.register(now: t.addingTimeInterval(30))
        #expect(r19 == 0) 
    }

    @Test func pcmConversion() {
        let data = Data([0x00, 0x40, 0x00, 0xC0, 0xFF, 0x7F]) // 16384, -16384, 32767
        let f = DictationController.floats(fromPCM16: data)
        #expect(f == [0.5, -0.5, 32767 / 32768])
    }

    @Test func statusAndResponseShapes() throws {
        let status = try JSONSerialization.jsonObject(with: JSONEncoder().encode(StatusResponse(name: "M", model: nil, ready: false))) as! [String: Any]
        #expect(status["apiVersion"] as? Int == 2)
        #expect(status["features"] as? [String] == ["streaming", "voiceRouting", "deliver", "replies"])
        #expect(status["model"] is NSNull)
    }
}
