@preconcurrency import AVFoundation

/// Records the Mac microphone with AVAudioEngine and returns 16 kHz mono samples.
final class MicRecorder {
    private let engine = AVAudioEngine()
    private var sink: SampleSink?
    private(set) var isRecording = false

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start() throws {
        guard !isRecording else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioError.noInputDevice }
        guard let converter = AVAudioConverter(from: format, to: AudioFormat.target) else {
            throw AudioError.unsupportedFormat
        }
        let sink = SampleSink(converter: converter)
        Self.installTap(on: input, format: format, sink: sink)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.sink = sink
        isRecording = true
    }

    /// Loudness (RMS) of the most recent audio buffer, for the recording overlay. 0 when idle.
    var level: Float { sink?.level ?? 0 }

    /// Stops recording and returns the captured samples.
    func stop() -> [Float] {
        guard isRecording else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        let samples = sink?.drain() ?? []
        sink = nil
        return samples
    }

    /// The tap block runs on the audio thread, so it must not be main-actor isolated.
    private nonisolated static func installTap(on input: AVAudioInputNode, format: AVAudioFormat, sink: SampleSink) {
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            sink.append(buffer)
        }
    }
}

/// Converts tap buffers to 16 kHz mono and accumulates them. Thread-safe.
nonisolated final class SampleSink: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let lock = NSLock()
    private var samples: [Float] = []
    private var latestLevel: Float = 0

    var level: Float { lock.withLock { latestLevel } }

    init(converter: AVAudioConverter) {
        self.converter = converter
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        let ratio = AudioFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: AudioFormat.target, frameCapacity: capacity) else { return }
        let feeder = OneShotFeeder(buffer: buffer)
        var error: NSError?
        // Streaming conversion: report "no data now" (not end of stream) so the converter keeps its state.
        converter.convert(to: output, error: &error) { _, status in
            feeder.next(status, endOfStream: false)
        }
        guard error == nil, let data = output.floatChannelData else { return }
        let chunk = UnsafeBufferPointer(start: data[0], count: Int(output.frameLength))
        var sum: Float = 0
        for sample in chunk { sum += sample * sample }
        let rms = chunk.isEmpty ? 0 : (sum / Float(chunk.count)).squareRoot()
        lock.withLock {
            samples.append(contentsOf: chunk)
            latestLevel = rms
        }
    }

    func drain() -> [Float] {
        lock.withLock {
            defer { samples = [] }
            return samples
        }
    }
}
