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
        var targetApp: String?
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
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Dictation")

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

    // MARK: - Shortcut gestures
    //
    // Hold the shortcut: push-to-talk (release to paste).
    // Double-tap it: recording locks on, hands-free. Tap once more to stop and paste.
    // A single stray tap does nothing.

    /// True while recording is locked on (double-tap or the menu), until the next tap.
    private(set) var isLocked = false

    /// A press shorter than this is a tap; longer is push-to-talk.
    static let tapMaxDuration: TimeInterval = 0.3
    /// Two taps closer together than this are a double-tap.
    static let doubleTapWindow: TimeInterval = 0.4

    @ObservationIgnored private var pushToTalkActive = false
    @ObservationIgnored private var lastTapAt: Date?

    // Single modifier key (e.g. Option): the monitor reports taps and holds.

    func modifierHoldStarted() {
        guard status == .idle else { return } // while locked, the release below stops it
        pushToTalkActive = true
        Task { await startRecording() }
    }

    func modifierHoldEnded() {
        if pushToTalkActive {
            pushToTalkActive = false
            Task { await stopRecordingAndPaste() }
        } else if status == .recording {
            Task { await stopRecordingAndPaste() }
        }
    }

    /// The key was used in a combination (e.g. ⌥E to type é), not to talk: throw the recording away.
    func modifierHoldCancelled() {
        guard pushToTalkActive else { return }
        pushToTalkActive = false
        cancelRecording()
    }

    func modifierTapped() {
        if status == .recording {
            Task { await stopRecordingAndPaste() }
            return
        }
        guard status == .idle else { return }
        if let lastTapAt, Date().timeIntervalSince(lastTapAt) <= Self.doubleTapWindow {
            self.lastTapAt = nil
            Task { await startRecording(locked: true) }
        } else {
            lastTapAt = Date()
        }
    }

    // Key combination (e.g. ⌥Space): recording starts on press, so push-to-talk catches the first word.

    @ObservationIgnored private var comboPressedAt: Date?
    @ObservationIgnored private var awaitingSecondTap = false
    @ObservationIgnored private var secondTapTimeout: Task<Void, Never>?
    @ObservationIgnored private var ignoreComboRelease = false

    private func hotkeyDown() {
        log.debug("Hotkey down (status: \(self.status.label))")
        switch status {
        case .transcribing:
            ignoreComboRelease = true
        case .recording where awaitingSecondTap:
            // Second tap of a double-tap: keep recording, hands-free.
            secondTapTimeout?.cancel()
            awaitingSecondTap = false
            isLocked = true
            ignoreComboRelease = true
        case .recording:
            ignoreComboRelease = true
            Task { await stopRecordingAndPaste() }
        case .idle:
            comboPressedAt = Date()
            Task { await startRecording() }
        }
    }

    private func hotkeyUp() {
        defer { comboPressedAt = nil }
        if ignoreComboRelease { ignoreComboRelease = false; return }
        guard comboPressedAt != nil else { return }
        if Date().timeIntervalSince(comboPressedAt!) >= Self.tapMaxDuration {
            Task { await stopRecordingAndPaste() } // push-to-talk
            return
        }
        // A quick tap: wait briefly for a second tap; otherwise it was a stray tap.
        awaitingSecondTap = true
        secondTapTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.doubleTapWindow))
            guard let self, !Task.isCancelled, self.awaitingSecondTap else { return }
            self.awaitingSecondTap = false
            self.cancelRecording()
        }
    }

    /// Bumped on cancel, so a recording that was still starting up (mic permission check) doesn't begin afterwards.
    @ObservationIgnored private var startGeneration = 0

    func cancelRecording() {
        isLocked = false
        startGeneration += 1
        guard status == .recording else { return }
        _ = recorder.stop()
        status = .idle
    }

    func toggle() {
        switch status {
        case .idle: Task { await startRecording(locked: true) } // from the menu: hands-free
        case .recording: Task { await stopRecordingAndPaste() }
        case .transcribing: break
        }
    }

    func startRecording(locked: Bool = false) async {
        guard status == .idle else { return }
        let generation = startGeneration
        guard await MicRecorder.requestPermission() else {
            report(AudioError.microphoneDenied.localizedDescription)
            return
        }
        guard status == .idle, generation == startGeneration else { return }
        do {
            try recorder.start(reduceNoise: preferences.reduceNoise)
            activeSource = .mac
            recordingStartedAt = Date()
            status = .recording
            isLocked = locked
            card = nil
            lastMessage = nil
            playSound("Tink")
        } catch {
            report("Could not start recording: \(error.localizedDescription)")
        }
    }

    func stopRecordingAndPaste() async {
        guard status == .recording else { return }
        isLocked = false
        awaitingSecondTap = false
        secondTapTimeout?.cancel()
        let samples = recorder.stop()
        let duration = Double(samples.count) / AudioFormat.sampleRate
        status = .transcribing
        playSound("Pop")
        defer { status = .idle }

        guard duration >= 0.3 else { report("Recording too short."); return }
        guard !SilenceDetector.isSilent(samples) else { report("No speech detected."); return }
        guard let speech = await speechOnly(samples) else { report("No speech detected."); return }
        do {
            let (text, modelId) = try await models.transcribe(speech)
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
            if outcome != .pasted || preferences.showTranscriptAfterDictation {
                card = TranscriptCard(text: text, fromWatch: false, outcome: outcome, targetApp: target?.localizedName)
            }
        } catch {
            report("Transcription failed: \(error.localizedDescription)")
        }
    }

    /// The recording with non-speech parts removed (if that's on), or nil when it holds no speech at all.
    private func speechOnly(_ samples: [Float]) async -> [Float]? {
        guard preferences.trimNonSpeech else { return samples }
        switch await SpeechTrimmer.shared.trim(samples) {
        case .speech(let speech): return speech
        case .noSpeech: return nil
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
        guard let speech = await speechOnly(decoded.samples) else { throw .transcriptionFailed("No speech detected.") }
        let duration = upload.durationSec.flatMap { $0 > 0 ? $0 : nil } ?? decoded.durationSec

        let text: String, modelId: String
        do {
            (text, modelId) = try await models.transcribe(speech)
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

        if !pasted { lastMessage = "Watch dictation copied to the clipboard (couldn't paste)." }
        if !pasted || preferences.showTranscriptAfterDictation {
            card = TranscriptCard(text: text, fromWatch: true, outcome: outcome, targetApp: targetName)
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
