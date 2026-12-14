import Accelerate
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

    let analyzer = SpectrumAnalyzer()
    let silentBands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)

    /// Band levels (0…1) of the last ~32 ms of audio. Zeros when idle.
    func spectrum() -> [Float] {
        guard isRecording, let sink else { return silentBands }
        return analyzer.bands(from: sink.snapshot(last: SpectrumAnalyzer.size)[...])
    }

    /// Loudness (RMS) of the most recent audio buffer, for the recording overlay. 0 when idle.
    var level: Float { sink?.level ?? 0 }

    /// Records 1.5 s and writes a one-line summary (input channels, sample count, loudness) to
    /// /tmp/voice2text-miccheck.txt. Only runs if microphone access is already granted; audio isn't kept.
    static func selfCheck(reduceNoise: Bool) async {
        let out = URL(fileURLWithPath: "/tmp/voice2text-miccheck.txt")
        var lines: [String] = []
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            try? "mic not authorized\n".write(to: out, atomically: true, encoding: .utf8); return
        }
        // Times start-up: how long start() takes, and how long until the first audio arrives.
        for processing in [false, true, true] {
            let recorder = MicRecorder()
            let t0 = Date()
            do {
                try recorder.start(reduceNoise: processing)
                let started = Date().timeIntervalSince(t0)
                while recorder.capturedSeconds == 0, Date().timeIntervalSince(t0) < 5 {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                let firstAudio = Date().timeIntervalSince(t0)
                let channels = recorder.engine.inputNode.outputFormat(forBus: 0).channelCount
                try? await Task.sleep(for: .seconds(0.5))
                _ = recorder.stop()
                lines.append(String(format: "voiceProcessing=%@ start()=%.0fms firstAudio=%.0fms channels=%d",
                                    processing ? "on" : "off", started * 1000, firstAudio * 1000, channels))
            } catch {
                lines.append("error \(error.localizedDescription)")
            }
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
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

/// A cheap FFT spectrum: 512 samples (32 ms at 16 kHz) folded into 32 log-spaced bands, 80 Hz to 7.6 kHz.
final class SpectrumAnalyzer {
    static let size = 512
    static let bandCount = 32
    private let log2n: vDSP_Length = 9
    nonisolated(unsafe) private let setup: FFTSetup
    private var window = [Float](repeating: 0, count: size)
    private var windowed = [Float](repeating: 0, count: size)
    private var real = [Float](repeating: 0, count: size / 2)
    private var imag = [Float](repeating: 0, count: size / 2)
    private var mags = [Float](repeating: 0, count: size / 2)
    private var edges = [Int](repeating: 0, count: bandCount + 1)

    init() {
        setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
        let binWidth = AudioFormat.sampleRate / Double(Self.size)
        for b in 0...Self.bandCount {
            let hz = 80 * pow(7600.0 / 80, Double(b) / Double(Self.bandCount))
            edges[b] = max(Int(hz / binWidth), b == 0 ? 1 : edges[b - 1] + 1)
        }
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func bands(from samples: ArraySlice<Float>) -> [Float] {
        var out = [Float](repeating: 0, count: Self.bandCount)
        guard samples.count >= 64 else { return out }
        // Newest samples at the end of the window; shorter input is zero-padded in front.
        for i in 0..<Self.size { windowed[i] = 0 }
        let offset = Self.size - samples.count > 0 ? Self.size - samples.count : 0
        var i = offset
        for s in samples.suffix(Self.size) { windowed[i] = s; i += 1 }
        vDSP_vmul(windowed, 1, window, 1, &windowed, 1, vDSP_Length(Self.size))
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: im.baseAddress!)
                windowed.withUnsafeBufferPointer { w in
                    w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.size / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(Self.size / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                mags.withUnsafeMutableBufferPointer { vDSP_zvmags(&split, 1, $0.baseAddress!, 1, vDSP_Length(Self.size / 2)) }
            }
        }
        let norm = Float(Self.size * Self.size)
        for b in 0..<Self.bandCount {
            let hi = min(max(edges[b + 1], edges[b] + 1), Self.size / 2)
            var peak: Float = 0
            for k in edges[b]..<hi { peak = max(peak, mags[k]) }
            let db = 10 * log10(peak / norm + 1e-12)
            // Speech tilts toward the lows; lift the highs a little so the whole range shows.
            let tilt = 14 * Float(b) / Float(Self.bandCount)
            out[b] = pow(min(max((db + tilt + 80) / 70, 0), 1), 1.5)
        }
        return out
    }
}
