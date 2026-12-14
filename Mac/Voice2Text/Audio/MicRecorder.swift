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

    /// - Parameter reduceNoise: Apple's voice processing (noise suppression + echo cancellation, the same
    ///   as FaceTime). It also lets the user pick Voice Isolation in Control Center → Mic Mode.
    func start(reduceNoise: Bool = false) throws {
        guard !isRecording else { return }
        let input = engine.inputNode
        if input.isVoiceProcessingEnabled != reduceNoise {
            // Can only change while the engine is stopped (it is, between recordings).
            try input.setVoiceProcessingEnabled(reduceNoise)
        }
        if reduceNoise {
            // Voice processing turns other audio (music, videos) down; keep that to the minimum.
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioError.noInputDevice }
        guard let converter = AVAudioConverter(from: format, to: AudioFormat.target) else {
            throw AudioError.unsupportedFormat
        }
        // Voice processing can report several input channels; the processed voice is on the first.
        if format.channelCount > 1 { converter.channelMap = [0] }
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

    /// Records 1.5 s and writes a one-line summary (input channels, sample count, loudness) to
    /// /tmp/voice2text-miccheck.txt. Only runs if microphone access is already granted; audio isn't kept.
    static func selfCheck(reduceNoise: Bool) async {
        let out = URL(fileURLWithPath: "/tmp/voice2text-miccheck.txt")
        func write(_ line: String) { try? (line + "\n").write(to: out, atomically: true, encoding: .utf8) }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { write("mic not authorized"); return }
        let recorder = MicRecorder()
        do {
            try recorder.start(reduceNoise: reduceNoise)
            let channels = recorder.engine.inputNode.outputFormat(forBus: 0).channelCount
            try? await Task.sleep(for: .seconds(1.5))
            let samples = recorder.stop()
            let rms = samples.isEmpty ? 0 : (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
            write("ok voiceProcessing=\(reduceNoise) channels=\(channels) samples=\(samples.count) rms=\(rms)")
        } catch {
            write("error \(error.localizedDescription)")
        }
    }

    /// A copy of the audio so far (last `lastSeconds` only, if given), for live partial transcripts.
    func snapshot(lastSeconds: Double? = nil) -> [Float] {
        sink?.snapshot(last: lastSeconds.map { Int($0 * AudioFormat.sampleRate) }) ?? []
    }

    /// Seconds of audio captured so far.
    var capturedSeconds: Double { Double(sink?.count ?? 0) / AudioFormat.sampleRate }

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
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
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

    var count: Int { lock.withLock { samples.count } }

    func snapshot(last: Int?) -> [Float] {
        lock.withLock { last.map { Array(samples.suffix($0)) } ?? samples }
    }

    func drain() -> [Float] {
        lock.withLock {
            defer { samples = [] }
            return samples
        }
    }
}
