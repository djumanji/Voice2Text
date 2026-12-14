import AVFoundation
import Observation

/// A finished recording (16 kHz mono Int16 `.wav`) waiting to be (re)sent.
struct Recording: Equatable, Sendable {
    let url: URL
    let duration: TimeInterval

    func delete() { try? FileManager.default.removeItem(at: url) }
}

enum RecorderError: LocalizedError {
    case permissionDenied
    case couldNotStart

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Microphone access is off. Turn it on in the watch's Settings ▸ Privacy ▸ Microphone."
        case .couldNotStart:
            return "Couldn't start recording. Try again."
        }
    }
}

/// Records with `AVAudioEngine`: mic → 16 kHz mono Int16 → local `.wav` + ~1 s chunks for streaming.
@MainActor
@Observable
final class AudioRecorder {
    private(set) var isRecording = false
    private(set) var elapsed: TimeInterval = 0
    /// 0...1
    private(set) var level: Float = 0

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var pipeline: PCMPipeline?
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var toneTimer: Timer?

    func ensurePermission() async throws {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return
        case .denied:
            throw RecorderError.permissionDenied
        default:
            let granted = await AVAudioApplication.requestRecordPermission()
            if !granted { throw RecorderError.permissionDenied }
        }
    }

    /// `onChunk` is called from the audio thread with ~1 s of PCM, in order, plus the final remainder on `stop()`.
    func start(onChunk: @escaping @Sendable (Data) -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString).wav")
        let pipeline = try PCMPipeline(url: url, onChunk: onChunk)

        #if DEBUG
        if UserDefaults.standard.bool(forKey: "V2TToneInput") {
            // Deterministic fake microphone for the simulator: a pulsing 220 Hz tone.
            self.pipeline = pipeline
            var phase = 0.0
            var t = 0.0
            toneTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                var samples = [Int16](); samples.reserveCapacity(1600)
                for _ in 0..<1600 {
                    let amp = 0.15 + 0.2 * abs(sin(t * 2))
                    samples.append(Int16(sin(phase) * amp * 32767))
                    phase += 2 * .pi * 220 / 16_000
                    t += 1.0 / 16_000
                }
                pipeline.ingest(samples)
            }
            begin()
            return
        }
        #endif

        try await ensurePermission()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(PCMFormat.sampleRate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            try? session.setActive(false)
            throw RecorderError.couldNotStart
        }
        let ratio = outFormat.sampleRate / inFormat.sampleRate
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            var supplied = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, out.frameLength > 0, let channel = out.int16ChannelData?[0] else { return }
            pipeline.ingest(Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength))))
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            try? session.setActive(false)
            throw RecorderError.couldNotStart
        }
        self.engine = engine
        self.pipeline = pipeline
        begin()
    }

    private func begin() {
        isRecording = true
        elapsed = 0
        level = 0
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Stops and returns the finished wav, or nil if nothing was recording.
    func stop() -> Recording? {
        guard let pipeline else { return nil }
        teardown()
        let duration = pipeline.finish()
        self.pipeline = nil
        return Recording(url: pipeline.url, duration: duration)
    }

    /// Stops and throws the audio away.
    func cancel() {
        guard let pipeline else { return }
        teardown()
        _ = pipeline.finish()
        try? FileManager.default.removeItem(at: pipeline.url)
        self.pipeline = nil
    }

    private func teardown() {
        meterTimer?.invalidate(); meterTimer = nil
        toneTimer?.invalidate(); toneTimer = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        isRecording = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tick() {
        guard let pipeline else { return }
        elapsed = pipeline.seconds
        level = pipeline.level
    }
}
