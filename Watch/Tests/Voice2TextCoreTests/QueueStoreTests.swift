import XCTest
@testable import Voice2TextCore

final class QueueStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func wav(bytes: Int = 100) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString).wav")
        try Data(count: bytes).write(to: url)
        return url
    }

    private func item(_ id: String, at t: TimeInterval) -> QueueItem {
        QueueItem(id: id, recordedAt: Date(timeIntervalSince1970: t), durationSec: 2, targetBundleId: "com.apple.Notes", targetName: "Notes", attempts: 0)
    }

    func testAddMovesFileAndWritesSidecar() throws {
        let store = QueueStore(directory: dir)
        let src = try wav()
        try store.add(wav: src, item: item("a", at: 100))
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.wavURL(for: "a").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a.json").path))
        XCTAssertEqual(store.list(), [item("a", at: 100)])
    }

    func testListIsOldestFirst() throws {
        let store = QueueStore(directory: dir)
        try store.add(wav: wav(), item: item("new", at: 300))
        try store.add(wav: wav(), item: item("old", at: 100))
        try store.add(wav: wav(), item: item("mid", at: 200))
        XCTAssertEqual(store.list().map(\.id), ["old", "mid", "new"])
    }

    func testCapEvictsOldestByCount() throws {
        let store = QueueStore(directory: dir, maxItems: 2)
        try store.add(wav: wav(), item: item("a", at: 1))
        try store.add(wav: wav(), item: item("b", at: 2))
        let evicted = try store.add(wav: wav(), item: item("c", at: 3))
        XCTAssertEqual(evicted.map(\.id), ["a"])
        XCTAssertEqual(store.list().map(\.id), ["b", "c"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.wavURL(for: "a").path))
        XCTAssertEqual(store.notices().count, 1)
    }

    func testCapEvictsOldestBySize() throws {
        let store = QueueStore(directory: dir, maxItems: 50, maxBytes: 250)
        try store.add(wav: wav(bytes: 100), item: item("a", at: 1))
        try store.add(wav: wav(bytes: 100), item: item("b", at: 2))
        try store.add(wav: wav(bytes: 100), item: item("c", at: 3))
        XCTAssertEqual(store.list().map(\.id), ["b", "c"])
        XCTAssertEqual(store.totalBytes(), 200)
    }

    func testNewestItemIsNeverEvictedEvenIfHuge() throws {
        let store = QueueStore(directory: dir, maxItems: 50, maxBytes: 10)
        try store.add(wav: wav(bytes: 100), item: item("a", at: 1))
        XCTAssertEqual(store.list().map(\.id), ["a"])
    }

    func testDeleteRemovesBothFiles() throws {
        let store = QueueStore(directory: dir)
        try store.add(wav: wav(), item: item("a", at: 1))
        store.delete(id: "a")
        XCTAssertTrue(store.list().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.wavURL(for: "a").path))
    }

    func testUpdateAttemptsAndPersistence() throws {
        let store = QueueStore(directory: dir)
        try store.add(wav: wav(), item: item("a", at: 1))
        var a = store.list()[0]
        a.attempts = 3
        store.update(a)
        XCTAssertEqual(QueueStore(directory: dir).list()[0].attempts, 3)
    }

    func testOrphanSidecarIsIgnored() throws {
        let store = QueueStore(directory: dir)
        try store.add(wav: wav(), item: item("a", at: 1))
        try FileManager.default.removeItem(at: store.wavURL(for: "a"))
        XCTAssertTrue(store.list().isEmpty)
    }

    func testNotices() {
        let store = QueueStore(directory: dir)
        store.addNotice(QueueNotice(id: "n", date: Date(timeIntervalSince1970: 5), message: "Couldn't transcribe"))
        XCTAssertEqual(store.notices().map(\.message), ["Couldn't transcribe"])
        store.dismissNotice(id: "n")
        XCTAssertTrue(store.notices().isEmpty)
    }
}
