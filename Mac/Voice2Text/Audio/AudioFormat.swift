@preconcurrency import AVFoundation

/// Every engine gets 16 kHz mono Float32.
nonisolated enum AudioFormat {
    static let sampleRate: Double = 16_000

    static let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!

    /// Converts a whole buffer (any rate / channel count) to 16 kHz mono samples.
    static func convert(_ input: AVAudioPCMBuffer) throws -> [Float] {
        if input.format == target, let data = input.floatChannelData {
            return Array(UnsafeBufferPointer(start: data[0], count: Int(input.frameLength)))
        }
        guard let converter = AVAudioConverter(from: input.format, to: target) else {
            throw AudioError.unsupportedFormat
        }
        let ratio = sampleRate / input.format.sampleRate
        let chunk = AVAudioFrameCount(max(4096, Double(input.frameLength) * ratio / 4))
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(input.frameLength) * ratio) + 1024)
        let feeder = OneShotFeeder(buffer: input)

        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: chunk) else {
                throw AudioError.unsupportedFormat
            }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, outStatus in
                feeder.next(outStatus, endOfStream: true)
            }
            if let error { throw error }
            if let data = output.floatChannelData, output.frameLength > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
            }
            if status == .endOfStream || status == .error || output.frameLength == 0 { break }
        }
        return samples
    }
}

/// Hands a buffer to AVAudioConverter once, then reports no more data.
nonisolated final class OneShotFeeder: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>, endOfStream: Bool) -> AVAudioBuffer? {
        if let buffer {
            self.buffer = nil
            status.pointee = .haveData
            return buffer
        }
        status.pointee = endOfStream ? .endOfStream : .noDataNow
        return nil
    }
}

nonisolated enum AudioError: LocalizedError {
    case unsupportedFormat
    case unreadable(String)
    case microphoneDenied
    case noInputDevice

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Unsupported audio format."
        case .unreadable(let reason): "Could not read the audio: \(reason)"
        case .microphoneDenied: "Microphone access is denied. Allow it in System Settings → Privacy & Security → Microphone."
        case .noInputDevice: "No microphone found."
        }
    }
}
