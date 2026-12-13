import Foundation
import Observation
import WatchKit

/// Record → send → show result. Keeps the last failed recording for Retry.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case recording
        case sending
        case transcribing
        case done(DictationResult)
        case failed(message: String, canRetry: Bool, needsSettings: Bool)
    }

    private(set) var phase: Phase = .idle
    let recorder = AudioRecorder()

    @ObservationIgnored private let store: PairingStore
    /// The recording that hasn't been delivered yet (kept for Retry).
    @ObservationIgnored private var pending: Recording?
    @ObservationIgnored private var sendTask: Task<Void, Never>?

    init(store: PairingStore) {
        self.store = store
        Self.removeStaleRecordings()
    }

    /// A failed recording is only kept for Retry while the app runs; clear leftovers on launch.
    private static func removeStaleRecordings() {
        let tmp = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "m4a" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    var isBusy: Bool { phase == .sending || phase == .transcribing }

    func toggleRecording() {
        if recorder.isRecording {
            stopAndSend()
        } else if !isBusy {
            Task { await startRecording() }
        }
    }

    func startRecording() async {
        guard !recorder.isRecording, !isBusy else { return }
        pending?.delete()
        pending = nil
        do {
            try await recorder.start()
            phase = .recording
            WKInterfaceDevice.current().play(.start)
        } catch {
            fail(message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                 canRetry: false, needsSettings: false)
        }
    }

    func stopAndSend() {
        guard let recording = recorder.stop() else { return }
        WKInterfaceDevice.current().play(.stop)
        guard recording.duration >= 0.3 else {
            recording.delete()
            phase = .idle
            return
        }
        send(recording)
    }

    func retry() {
        guard let pending, !isBusy else { return }
        send(pending)
    }

    func discard() {
        sendTask?.cancel()
        pending?.delete()
        pending = nil
        phase = .idle
    }

    func send(_ recording: Recording) {
        pending = recording
        guard let client = store.makeClient() else {
            fail(.notPaired)
            return
        }
        phase = .sending
        let target = store.target?.bundleId
        sendTask = Task {
            do {
                let result = try await client.sendDictation(
                    fileURL: recording.url,
                    duration: recording.duration,
                    target: target
                ) {
                    Task { @MainActor in
                        if self.phase == .sending { self.phase = .transcribing }
                    }
                }
                recording.delete()
                if pending == recording { pending = nil }
                phase = .done(result)
                WKInterfaceDevice.current().play(.success)
            } catch {
                let error = MacClientError.from(error)
                if error == .cancelled { return }
                fail(error)
            }
        }
    }

    private func fail(_ error: MacClientError) {
        fail(message: error.userMessage, canRetry: pending != nil && (error.isRetryable || error.needsSettings), needsSettings: error.needsSettings)
    }

    private func fail(message: String, canRetry: Bool, needsSettings: Bool) {
        phase = .failed(message: message, canRetry: canRetry, needsSettings: needsSettings)
        WKInterfaceDevice.current().play(.failure)
    }
}
