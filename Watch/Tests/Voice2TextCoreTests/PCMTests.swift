import XCTest
@testable import Voice2TextCore

final class PCMTests: XCTestCase {
    func testChunkerFramesFixedSizes() {
        var c = PCMChunker(chunkBytes: 10)
        XCTAssertEqual(c.feed(Data(repeating: 1, count: 4)).count, 0)
        let out = c.feed(Data(repeating: 2, count: 18)) // 22 buffered -> 2 chunks, 2 left
        XCTAssertEqual(out.map(\.count), [10, 10])
        XCTAssertEqual(out[0], Data([1, 1, 1, 1, 2, 2, 2, 2, 2, 2]))
        XCTAssertEqual(c.flush(), Data([2, 2]))
        XCTAssertNil(c.flush())
    }

    func testDefaultChunkIsHalfASecond() {
        XCTAssertEqual(PCMFormat.chunkBytes, 16_000)
        var c = PCMChunker()
        XCTAssertEqual(c.feed(Data(count: 64_000)).count, 4)
    }

    func testInt16LittleEndianBytes() {
        XCTAssertEqual(PCMChunker.bytes(from: [1, -2, 0x1234]), Data([0x01, 0x00, 0xFE, 0xFF, 0x34, 0x12]))
    }

    func testWavHeader() {
        let h = WavHeader.make(dataLength: 32_000)
        XCTAssertEqual(h.count, 44)
        XCTAssertEqual(String(decoding: h[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: h[8..<12], as: UTF8.self), "WAVE")
        func u32(_ o: Int) -> UInt32 { h[o..<o + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) } }
        func u16(_ o: Int) -> UInt16 { UInt16(h[o]) | UInt16(h[o + 1]) << 8 }
        XCTAssertEqual(u32(4), 36 + 32_000)
        XCTAssertEqual(u16(20), 1)       // PCM
        XCTAssertEqual(u16(22), 1)       // mono
        XCTAssertEqual(u32(24), 16_000)  // sample rate
        XCTAssertEqual(u32(28), 32_000)  // byte rate
        XCTAssertEqual(u16(32), 2)       // block align
        XCTAssertEqual(u16(34), 16)      // bits
        XCTAssertEqual(String(decoding: h[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(u32(40), 32_000)
    }

    func testWriterAndPipeline() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pipe-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let lock = NSLock()
        nonisolated(unsafe) var chunks: [Data] = []
        let pipeline = try PCMPipeline(url: url, chunkBytes: 8) { c in lock.lock(); chunks.append(c); lock.unlock() }
        pipeline.ingest([1, 2, 3])        // 6 bytes
        pipeline.ingest([4, 5, 10000])    // 12 -> one 8-byte chunk, 4 left
        XCTAssertGreaterThan(pipeline.level, 0)
        let duration = pipeline.finish()  // emits the 4-byte remainder
        XCTAssertEqual(chunks.map(\.count), [8, 4])
        XCTAssertEqual(duration, 12.0 / 32_000, accuracy: 1e-9)
        let file = try Data(contentsOf: url)
        XCTAssertEqual(file.count, 44 + 12)
        XCTAssertEqual(file[40], 12) // data length patched in the header
        XCTAssertEqual(Data(file.dropFirst(44)), chunks.reduce(Data(), +))
    }
}
