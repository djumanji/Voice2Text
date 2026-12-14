import AppKit
import KeyboardShortcuts
import OSLog

/// Runs dictations from the Mac hotkey and from the watch, one at a time.
@Observable
final class DictationController {
    enum Status: Equatable {
        case idle
        case recording
        case transcribing

        var symbol: String {
            switch self {
            case .idle: "mic"
            case .recording: "mic.fill"
            case .transcribing: "ellipsis.circle"
            }
        }

        var label: String {
            switch self {
            case .idle: "Ready"
            case .recording: "Recording…"
            case .transcribing: "Transcribing…"
            }
        }
    }

    enum Source: Equatable { case mac, watch }

    /// A transcript that wasn't pasted, shown in the overlay with a Copy button.
    struct TranscriptCard: Equatable, Identifiable {
        let id = UUID()
        let text: String
        let fromWatch: Bool
        let outcome: PasteOutcome
    }

    private(set) var status: Status = .idle
    private(set) var card: TranscriptCard?

    func dismissCard() { card = nil }

    /// `-cardDemo <style>`: shows a sample card (for screenshots).
    func showDemoCard() {
        card = TranscriptCard(text: "Remind me to send the quarterly numbers to Sam before Friday, and book the dentist for next week.",
                              fromWatch: true, outcome: .noTextField)
    }
    /// Where the current (or last) dictation came from, so the overlay can say "From watch".
    private(set) var activeSource: Source = .mac
    private(set) var lastMessage: String?

    @ObservationIgnored private let models: ModelManager
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private let tracker: AppTracker
    @ObservationIgnored private let pairing: PairingStore
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let recorder = MicRecorder()
    @ObservationIgnored private var recordingStartedAt: Date?
    @ObservationIgnored private var keyDownAt: Date?
    @ObservationIgnored private var keyDownStartedRecording = false
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Dictation")

    /// Holding the hotkey longer than this means push-to-talk: releasing it stops.
    private static let holdThreshold: TimeInterval = 0.4

    init(models: ModelManager, history: HistoryStore, tracker: AppTracker, pairing: PairingStore, preferences: Preferences) {
        self.models = models
        self.history = history
        self.tracker = tracker
        self.pairing = pairing
        self.preferences = preferences
    }

    /// Loudness of the Mac mic right now (0 when not recording).
    var micLevel: Float { recorder.level }

    func registerHotkey() {
        KeyboardShortcuts.onKeyDown(for: .toggleDictation) { [weak self] in self?.hotkeyDown() }
        KeyboardShortcuts.onKeyUp(for: .toggleDictation) { [weak self] in self?.hotkeyUp() }
    }

    // MARK: - Push-to-talk (hold right ⌥)

    @ObservationIgnored private var pushToTalkActive = false

    func pushToTalkDown() {
        guard status == .idle else { return }
        pushToTalkActive = true
        Task { await startRecording() }
    }

    func pushToTalkUp() {
        guard pushToTalkActive else { return }
        pushToTalkActive = false
        Task { await stopRecordingAndPaste() }
    }

    /// The right ⌥ key was used to type a character (e.g. ⌥E), not to talk: throw the recording away.
    func pushToTalkCancelled() {
        guard pushToTalkActive else { return }
        pushToTalkActive = false
        cancelRecording()
    }

    func cancelRecording() {
        guard status == .recording else { return }
        _ = recorder.stop()
        status = .idle
    }

    // MARK: - Mac (hotkey) dictation

    private func hotkeyDown() {
        log.debug("Hotkey down (status: \(self.status.label))")
        keyDownAt = Date()
        switch status {
        case .idle:
            keyDownStartedRecording = true
            Task { await startRecording() }
        case .recording:
            keyDownStartedRecording = false
            Task { await stopRecordingAndPaste() }
        case .transcribing:
            keyDownStartedRecording = false
        }
    }

    private func hotkeyUp() {
        defer { keyDownAt = nil }
        guard keyDownStartedRecording, status == .recording, let keyDownAt,
              Date().timeIntervalSince(keyDownAt) >= Self.holdThreshold else { return }
        Task { await stopRecordingAndPaste() }
    }

    func toggle() {
        switch status {
        case .idle: Task { await startRecording() }
        case .recording: Task { await stopRecordingAndPaste() }
        case .transcribing: break
        }
    }

    func startRecording() async {
        guard status == .idle else { return }
        guard await MicRecorder.requestPermission() else {
            report(AudioError.microphoneDenied.localizedDescription)
            return
        }
        guard status == .idle else { return }
        do {
            try recorder.start()
            activeSource = .mac
            recordingStartedAt = Date()
            status = .recording
            card = nil
            lastMessage = nil
            playSound("Tink")
        } catch {
            report("Could not start recording: \(error.localizedDescription)")
        }
    }

    func stopRecordingAndPaste() async {
        guard status == .recording else { return }
        let samples = recorder.stop()
        let duration = Double(samples.count) / AudioFormat.sampleRate
        status = .transcribing
        playSound("Pop")
        defer { status = .idle }

        guard duration >= 0.3 else { report("Recording too short."); return }
        guard !SilenceDetector.isSilent(samples) else { report("No speech detected."); return }
        do {
            let (text, modelId) = try await models.transcribe(samples)
            guard !text.isEmpty else { report("No speech detected."); return }
            let front = NSWorkspace.shared.frontmostApplication
            let target = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front
            history.add(text: text, durationSec: duration, source: .mac,
                        targetAppName: target?.localizedName, targetBundleId: target?.bundleIdentifier, modelId: modelId)
            let outcome = await Paster.paste(text, into: nil, restoreClipboardAfter: preferences.restoreClipboard,
                                             onlyIntoTextField: true)
            switch outcome {
            case .pasted: lastMessage = nil
            case .noTextField: lastMessage = "No text field selected — copied to the clipboard."
            case .failed: lastMessage = "Copied to clipboard (allow Accessibility to paste automatically)."
            }
            if outcome != .pasted { card = TranscriptCard(text: text, fromWatch: false, outcome: outcome) }
        } catch {
            report("Transcription failed: \(error.localizedDescription)")
        }
    }

    private func report(_ message: String) {
        log.notice("\(message)")
        lastMessage = message
        if status != .transcribing { status = .idle }
    }

    private func playSound(_ name: String) {
        guard preferences.playSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    // MARK: - Re-paste from history

    func repaste(_ record: DictationRecord) async -> Bool {
        let front = NSWorkspace.shared.frontmostApplication
        let target = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front
        // Our own window is in front when the user clicks the button; hide it so the previous app gets focus.
        if target == nil { NSApp.hide(nil) }
        try? await Task.sleep(for: .milliseconds(200))
        return await Paster.paste(record.text, into: target).pasted
    }
}

// MARK: - Watch API

extension DictationController: APIBackend {
    var pairingCode: String { pairing.code }

    func serverStatus() -> StatusResponse {
        StatusResponse(name: NetworkInfo.computerName, model: models.selectedModel?.name, ready: models.isSelectedInstalled)
    }

    func appList() -> AppsResponse {
        AppsResponse(apps: tracker.runningApps(), lastUsedBundleId: preferences.lastUsedBundleId)
    }

    func dictate(_ upload: DictationUpload) async throws(APIError) -> DictationResponse {
        guard status == .idle else { throw .busy }
        guard models.isSelectedInstalled else { throw .noModel }
        activeSource = .watch
        card = nil
        status = .transcribing
        defer { status = .idle }

        let decoded: AudioFileDecoder.Decoded
        do {
            decoded = try await AudioFileDecoder.decode(upload.audio, contentType: upload.contentType)
        } catch {
            throw .badRequest("Could not decode the audio: \(error.localizedDescription)")
        }
        guard !decoded.samples.isEmpty else { throw .badRequest("The audio is empty.") }
        guard !SilenceDetector.isSilent(decoded.samples) else { throw .transcriptionFailed("No speech detected.") }
        let duration = upload.durationSec.flatMap { $0 > 0 ? $0 : nil } ?? decoded.durationSec

        let text: String, modelId: String
        do {
            (text, modelId) = try await models.transcribe(decoded.samples)
        } catch let error as TranscriptionError {
            if case .modelMissing = error { throw .noModel }
            throw .transcriptionFailed(error.localizedDescription)
        } catch {
            throw .transcriptionFailed(error.localizedDescription)
        }
        guard !text.isEmpty else { throw .transcriptionFailed("No speech detected.") }

        // Resolve the target: the requested app, or whatever is in front.
        let app: NSRunningApplication?
        let targetName: String?
        let targetBundleId: String?
        if let requested = upload.targetBundleId {
            app = NSRunningApplication.runningApplications(withBundleIdentifier: requested).first { !$0.isTerminated }
            targetBundleId = requested
            targetName = app?.localizedName ?? Self.installedAppName(bundleId: requested) ?? requested
        } else {
            let front = NSWorkspace.shared.frontmostApplication
            app = front
            targetBundleId = front?.bundleIdentifier
            targetName = front?.localizedName
        }
        if let targetBundleId, targetBundleId != Bundle.main.bundleIdentifier {
            preferences.lastUsedBundleId = targetBundleId
        }

        let record = history.add(text: text, durationSec: duration, source: .watch,
                                 targetAppName: targetName, targetBundleId: targetBundleId, modelId: modelId)

        // A requested app that isn't running can't receive the paste; the text is still copied.
        let outcome: PasteOutcome
        if upload.targetBundleId != nil, app == nil {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            outcome = .failed
        } else {
            outcome = await Paster.paste(text, into: app, onlyIntoTextField: true)
        }
        let pasted = outcome.pasted

        if !pasted {
            lastMessage = "Watch dictation copied to the clipboard (couldn't paste)."
            card = TranscriptCard(text: text, fromWatch: true, outcome: outcome)
        }
        return DictationResponse(
            id: record.id.uuidString, text: text, words: record.words,
            durationSec: TextStats.rounded(duration, places: 2), wpm: TextStats.rounded(record.wpm),
            pasted: pasted, targetApp: targetName)
    }
}

private extension DictationController {
    /// "TextEdit" for com.apple.TextEdit, even when it isn't running.
    static func installedAppName(bundleId: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
