@preconcurrency import AVFoundation

/// Decodes uploaded audio (AAC .m4a from the watch, or WAV) into 16 kHz mono samples.
nonisolated enum AudioFileDecoder {
    struct Decoded: Sendable {
        var samples: [Float]
        var durationSec: Double
    }

    @concurrent
    static func decode(_ data: Data, contentType: String?) async throws -> Decoded {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice2text-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension(for: data, contentType: contentType))
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try decodeFile(at: url)
    }

    static func decodeFile(at url: URL) throws -> Decoded {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AudioError.unreadable(error.localizedDescription)
        }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0 else { return Decoded(samples: [], durationSec: 0) }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
            throw AudioError.unsupportedFormat
        }
        try file.read(into: buffer)
        let samples = try AudioFormat.convert(buffer)
        return Decoded(samples: samples, durationSec: Double(file.length) / file.processingFormat.sampleRate)
    }

    /// AVAudioFile picks the parser from the extension, so sniff the bytes and fall back to Content-Type.
    static func fileExtension(for data: Data, contentType: String?) -> String {
        let head = [UInt8](data.prefix(12))
        if head.count >= 12 {
            if head[0 ..< 4] == [0x52, 0x49, 0x46, 0x46] { return "wav" } // RIFF
            if head[4 ..< 8] == [0x66, 0x74, 0x79, 0x70] { return "m4a" } // ftyp
            if head[0 ..< 4] == [0x63, 0x61, 0x66, 0x66] { return "caf" } // caff
        }
        let type = contentType?.lowercased() ?? ""
        if type.contains("wav") { return "wav" }
        if type.contains("caf") { return "caf" }
        return "m4a"
    }
}
