import Foundation
import Observation
import WatchKit

/// Record → stream live words → finish → show result. Falls back to a wav upload, then to the offline queue.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case recording
        case sending
        case transcribing
        case done(DictationResult)
        /// Stored in the offline queue; `count` items are waiting.
        case saved(count: Int, reason: String?)
        case failed(message: String, canRetry: Bool, needsSettings: Bool)
    }

    private(set) var phase: Phase = .idle
    /// Latest live transcript while recording.
    private(set) var partial = ""
    let recorder = AudioRecorder()
    let queue: QueueModel

    @ObservationIgnored private let store: PairingStore
    /// The recording that hasn't been delivered or queued yet (kept for Retry).
    @ObservationIgnored private var pending: Recording?
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var uploader: StreamUploader?
    @ObservationIgnored private var chunkContinuation: AsyncStream<Data>.Continuation?
    @ObservationIgnored private var chunkConsumer: Task<Void, Never>?

    init(store: PairingStore, queue: QueueModel) {
        self.store = store
        self.queue = queue
        queue.isBusy = { [weak self] in
            guard let self else { return false }
            return self.recorder.isRecording || self.isBusy
        }
        Self.removeStaleRecordings()
    }

    /// Unsent recordings live in the queue; anything left in tmp is garbage from a previous run.
    private static func removeStaleRecordings() {
        let tmp = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        for file in files where ["m4a", "wav"].contains(file.pathExtension) {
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
        partial = ""

        if let client = store.makeClient() {
            let up = StreamUploader(transport: client, target: store.target?.bundleId) { [weak self] text in
                Task { @MainActor in self?.partial = text }
            }
            uploader = up
            let (s, continuation) = AsyncStream.makeStream(of: Data.self)
            chunkContinuation = continuation
            // One consumer keeps chunks in order.
            chunkConsumer = Task { for await chunk in s { await up.append(chunk) } }
            await up.start()
        }
        do {
            let continuation = chunkContinuation
            try await recorder.start { chunk in continuation?.yield(chunk) }
            phase = .recording
            WKInterfaceDevice.current().play(.start)
            armLimit()
        } catch {
            await abandonStream()
            fail(message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                 canRetry: false, needsSettings: false)
        }
    }

    /// Haptic 10 s before the safety limit, then stop and send.
    private func armLimit() {
        limitTask?.cancel()
        let limit = TimeInterval(store.maxRecordingMinutes * 60)
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, limit - 10)))
            guard !Task.isCancelled, let self, self.recorder.isRecording else { return }
            WKInterfaceDevice.current().play(.notification)
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, self.recorder.isRecording else { return }
            self.stopAndSend()
        }
    }

    func stopAndSend() {
        limitTask?.cancel()
        guard let recording = recorder.stop() else { return }
        chunkContinuation?.finish()
        chunkContinuation = nil
        WKInterfaceDevice.current().play(.stop)
        guard recording.duration >= 0.3 else {
            recording.delete()
            Task { await abandonStream() }
            phase = .idle
            return
        }
        phase = .sending
        run(recording)
    }

    /// Stop and throw the audio away; the Mac session is deleted.
    func cancelRecording() {
        limitTask?.cancel()
        recorder.cancel()
        chunkContinuation?.finish()
        chunkContinuation = nil
        Task { await abandonStream() }
        phase = .idle
    }

    /// Leave the result / saved / error screen and go back to the idle screen.
    /// The watch's Enter button after a dictation: presses Return in the Mac app the text went to.
    /// Returns true when the Mac pressed it.
    func pressEnter() async -> Bool {
        guard let client = store.makeClient() else { return false }
        let pressed = await client.pressReturn(target: nil) // nil: the app the last dictation was pasted into
        WKInterfaceDevice.current().play(pressed ? .click : .failure)
        return pressed
    }

    func acknowledge() {
        switch phase {
        case .done, .saved, .failed: phase = .idle
        default: break
        }
    }

    func retry() {
        guard let pending, !isBusy else { return }
        phase = .sending
        run(pending)
    }

    func discard() {
        sendTask?.cancel()
        pending?.delete()
        pending = nil
        Task { await abandonStream() }
        phase = .idle
    }

    /// Debug hook and Retry: send a finished wav with no live session.
    func send(_ recording: Recording) {
        Task { await abandonStream() }
        phase = .sending
        run(recording)
    }

    private func abandonStream() async {
        chunkConsumer?.cancel()
        chunkConsumer = nil
        let up = uploader
        uploader = nil
        await up?.cancel()
    }

    private func run(_ recording: Recording) {
        pending = recording
        sendTask = Task { await deliver(recording) }
    }

    // MARK: delivery

    private func deliver(_ recording: Recording) async {
        let target = store.target?.bundleId
        guard let client = store.makeClient() else {
            enqueue(recording, reason: nil)
            return
        }
        await chunkConsumer?.value
        chunkConsumer = nil
        let up = uploader
        uploader = nil

        // 1. Live session: everything was already uploaded, finishing is quick.
        if let up {
            phase = .transcribing
            do {
                let result = try await up.finish(target: target, deliver: .paste)
                succeed(result, recording)
                return
            } catch StreamError.notLive {
                // v1 Mac or the stream broke: fall through to the file upload.
            } catch {
                let error = MacClientError.from(error)
                if error == .cancelled { return }
                if handleTerminal(error, recording) { return }
            }
            await up.cancel()
            phase = .sending
        }

        // 2. v1 upload of the local wav.
        do {
            let result = try await client.sendDictation(
                fileURL: recording.url, duration: recording.duration, target: target, contentType: "audio/wav"
            ) {
                Task { @MainActor in
                    if self.phase == .sending { self.phase = .transcribing }
                }
            }
            succeed(result, recording)
        } catch {
            let error = MacClientError.from(error)
            if error == .cancelled { return }
            if handleTerminal(error, recording) { return }
            enqueue(recording, reason: error.userMessage)
        }
    }

    /// Returns true if the error ended the flow (dropped, or queued for re-pairing).
    private func handleTerminal(_ error: MacClientError, _ recording: Recording) -> Bool {
        switch SendDisposition.forError(error) {
        case .drop:
            recording.delete()
            pending = nil
            fail(message: error.userMessage, canRetry: false, needsSettings: false)
            return true
        case .rePair:
            if (try? queue.enqueue(recording, target: store.target)) != nil {
                pending = nil
                fail(message: error.userMessage + " Your recording is saved.", canRetry: false, needsSettings: true)
            } else {
                fail(error)
            }
            return true
        case .keep:
            return false
        }
    }

    private func enqueue(_ recording: Recording, reason: String?) {
        do {
            let count = try queue.enqueue(recording, target: store.target)
            pending = nil
            phase = .saved(count: count, reason: reason)
            WKInterfaceDevice.current().play(.directionDown)
        } catch {
            fail(message: "Couldn't save the recording. \(error.localizedDescription)", canRetry: true, needsSettings: false)
        }
    }

    private func succeed(_ result: DictationResult, _ recording: Recording) {
        recording.delete()
        if pending == recording { pending = nil }
        partial = ""
        phase = .done(result)
        WKInterfaceDevice.current().play(.success)
        Task { await queue.flush() } // the Mac just answered: send anything that's waiting
    }

    private func fail(_ error: MacClientError) {
        fail(message: error.userMessage, canRetry: pending != nil && (error.isRetryable || error.needsSettings), needsSettings: error.needsSettings)
    }

    private func fail(message: String, canRetry: Bool, needsSettings: Bool) {
        phase = .failed(message: message, canRetry: canRetry, needsSettings: needsSettings)
        WKInterfaceDevice.current().play(.failure)
    }
}
