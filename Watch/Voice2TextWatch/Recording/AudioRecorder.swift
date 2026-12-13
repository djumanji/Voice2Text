import AVFoundation
import Observation

/// A finished recording waiting to be (re)sent.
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

/// Records AAC, 16 kHz, mono `.m4a` into the temp directory, with a live level meter.
@MainActor
@Observable
final class AudioRecorder {
    nonisolated(unsafe) static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 32_000,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]

    private(set) var isRecording = false
    private(set) var elapsed: TimeInterval = 0
    /// 0...1
    private(set) var level: Float = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTimer: Timer?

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

    func start() async throws {
        try await ensurePermission()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictation-\(UUID().uuidString).m4a")
        let recorder = try AVAudioRecorder(url: url, settings: Self.settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            try? session.setActive(false)
            throw RecorderError.couldNotStart
        }
        self.recorder = recorder
        isRecording = true
        elapsed = 0
        level = 0
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Stops and returns the finished file, or nil if nothing was recording.
    func stop() -> Recording? {
        guard let recorder else { return nil }
        let duration = recorder.currentTime
        recorder.stop()
        finish()
        return Recording(url: recorder.url, duration: duration)
    }

    /// Stops and throws the audio away.
    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        finish()
    }

    private func finish() {
        meterTimer?.invalidate()
        meterTimer = nil
        recorder = nil
        isRecording = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tick() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        elapsed = recorder.currentTime
        level = RecordingMath.normalizedLevel(decibels: recorder.averagePower(forChannel: 0))
    }
}
