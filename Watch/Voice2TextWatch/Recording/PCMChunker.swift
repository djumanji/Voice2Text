import Foundation

/// Fixed 16 kHz mono Int16 little-endian PCM constants.
enum PCMFormat {
    static let sampleRate = 16_000
    static let bytesPerSecond = sampleRate * 2
    /// ~1 s per chunk (≈32 KB).
    /// Half-second chunks: the Mac can show the first words sooner.
    static let chunkBytes = bytesPerSecond / 2
}

/// Splits a PCM byte stream into fixed-size chunks; `flush()` returns the remainder.
struct PCMChunker {
    let chunkBytes: Int
    private var buffer = Data()

    init(chunkBytes: Int = PCMFormat.chunkBytes) {
        precondition(chunkBytes > 0 && chunkBytes % 2 == 0)
        self.chunkBytes = chunkBytes
    }

    mutating func feed(_ data: Data) -> [Data] {
        buffer.append(data)
        var out: [Data] = []
        while buffer.count >= chunkBytes {
            out.append(Data(buffer.prefix(chunkBytes)))
            buffer.removeFirst(chunkBytes)
        }
        return out
    }

    mutating func flush() -> Data? {
        defer { buffer = Data() }
        return buffer.isEmpty ? nil : buffer
    }

    /// Int16 samples → little-endian bytes.
    static func bytes(from samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for s in samples {
            let le = s.littleEndian
            data.append(UInt8(truncatingIfNeeded: le))
            data.append(UInt8(truncatingIfNeeded: le >> 8))
        }
        return data
    }
}

/// 44-byte RIFF/WAVE header for PCM.
enum WavHeader {
    static func make(dataLength: Int, sampleRate: Int = PCMFormat.sampleRate, channels: Int = 1, bitsPerSample: Int = 16) -> Data {
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(truncatingIfNeeded: v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { var x = UInt16(truncatingIfNeeded: v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let blockAlign = channels * bitsPerSample / 8
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataLength)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(channels)
        u32(sampleRate); u32(sampleRate * blockAlign); u16(blockAlign); u16(bitsPerSample)
        d.append(contentsOf: Array("data".utf8)); u32(dataLength)
        return d
    }
}

/// Writes a `.wav` incrementally: placeholder header, PCM appended, header fixed on `finalize()`.
final class WavFileWriter {
    let url: URL
    private let handle: FileHandle
    private(set) var dataBytes = 0

    init(url: URL) throws {
        self.url = url
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: WavHeader.make(dataLength: 0)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        try? handle.write(contentsOf: data)
        dataBytes += data.count
    }

    /// Rewrites the header with the real length and closes the file. Returns the PCM byte count.
    @discardableResult
    func finalize() -> Int {
        try? handle.seek(toOffset: 0)
        try? handle.write(contentsOf: WavHeader.make(dataLength: dataBytes))
        try? handle.close()
        return dataBytes
    }
}

/// Thread-safe sink the audio tap writes into: wav file + chunker + level + byte count.
final class PCMPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private let writer: WavFileWriter
    private var chunker: PCMChunker
    private let onChunk: @Sendable (Data) -> Void
    private var _level: Float = 0

    init(url: URL, chunkBytes: Int = PCMFormat.chunkBytes, onChunk: @escaping @Sendable (Data) -> Void) throws {
        writer = try WavFileWriter(url: url)
        chunker = PCMChunker(chunkBytes: chunkBytes)
        self.onChunk = onChunk
    }

    var url: URL { writer.url }
    var level: Float { lock.lock(); defer { lock.unlock() }; return _level }
    var byteCount: Int { lock.lock(); defer { lock.unlock() }; return writer.dataBytes }
    var seconds: TimeInterval { Double(byteCount) / Double(PCMFormat.bytesPerSecond) }

    func ingest(_ samples: [Int16]) {
        guard !samples.isEmpty else { return }
        let data = PCMChunker.bytes(from: samples)
        var sum = 0.0
        for s in samples { sum += Double(s) * Double(s) }
        let rms = (sum / Double(samples.count)).squareRoot() / 32768
        let db = rms > 0 ? Float(20 * log10(rms)) : -160
        lock.lock()
        writer.append(data)
        _level = RecordingMath.normalizedLevel(decibels: db)
        let chunks = chunker.feed(data)
        lock.unlock()
        chunks.forEach(onChunk)
    }

    /// Emits the last partial chunk, fixes the wav header, returns the duration.
    func finish() -> TimeInterval {
        lock.lock()
        let rest = chunker.flush()
        let bytes = writer.finalize()
        lock.unlock()
        if let rest { onChunk(rest) }
        return Double(bytes) / Double(PCMFormat.bytesPerSecond)
    }
}
