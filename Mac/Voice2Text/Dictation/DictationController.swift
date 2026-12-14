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
            case .idle: "waveform"
            case .recording: "waveform.circle.fill"
            case .transcribing: "text.bubble.fill"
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
        /// A queued recording that arrived later: saved and copied, not pasted.
        var sentLater = false
        /// Other "sent later" items that arrived in the same burst.
        var extraCount = 0
    }

    /// How the destination app was chosen (API.md `routedBy`).
    enum RoutedBy: String { case voice, target, frontmost, none }

    /// A finished transcript on its way to History, the clipboard and (maybe) an app.
    struct Delivery {
        var text: String
        var modelId: String
        var durationSec: Double
        var source: DictationSource
        var requestedTarget: String?
        var mode: DeliverMode = .paste
        var recordedAt: Date?
    }

    private(set) var status: Status = .idle {
        didSet { syncEscapeKey() }
    }
    /// True while a transcript is being rewritten in a style (the overlay shows "Polishing…").
    private(set) var isPolishing = false
    /// The app the last dictation was pasted into (for the watch's Enter button).
    @ObservationIgnored private var lastPasteTarget: String?

    /// `pid` picks one process when several copies of an app run (tests target a separate window this way).
    func pressReturn(target: String?, pid: Int32? = nil) async -> Bool {
        guard Accessibility.isTrusted else { return false }
        let app: NSRunningApplication?
        if let pid {
            app = NSRunningApplication(processIdentifier: pid)
        } else if let id = target ?? lastPasteTarget {
            // The frontmost copy if it's this app (where the text was just pasted), else the first one.
            let copies = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
            app = copies.first { $0.isActive } ?? copies.first
        } else {
            app = nil
        }
        guard let app else { return false }
        guard await Paster.activate(app) else { return false }
        Paster.postReturn()
        return true
    }
    let postProcessor = PostProcessor()
    private(set) var card: TranscriptCard?
    /// The latest words of the recording in progress (Mac mic or watch session), for the overlay.
    private(set) var partialText = ""

    func dismissCard() { card = nil }

    /// `-cardDemo <style>`: shows a sample card (for screenshots).
    func showDemoCard() {
        card = TranscriptCard(text: "Remind me to send the quarterly numbers to Sam before Friday, and book the dentist for next week.",
                              fromWatch: true, outcome: .noTextField)
    }
    /// Where the current (or last) dictation came from, so the overlay can say "From watch".
    private(set) var activeSource: Source = .mac {
        didSet { syncEscapeKey() }
    }
    private(set) var lastMessage: String?

    @ObservationIgnored private let models: ModelManager
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private let tracker: AppTracker
    @ObservationIgnored private let pairing: PairingStore
    @ObservationIgnored private let preferences: Preferences
    /// Claude Code replies for the watch (docs/READBACK_SPEC.md).
    let replies: ReplyCenter
    @ObservationIgnored private let recorder = MicRecorder()
    @ObservationIgnored private var recordingStartedAt: Date?
    @ObservationIgnored var sessions = SessionStore()
    @ObservationIgnored private var scheduler = PartialScheduler()
    @ObservationIgnored private var partialLoop: Task<Void, Never>?
    /// Bumped whenever a recording ends, so a late partial result is dropped.
    @ObservationIgnored private var partialGeneration = 0
    @ObservationIgnored private var watchLevels: [Float] = []
    @ObservationIgnored private var expiryWatch: Task<Void, Never>?
    @ObservationIgnored private var laterBatch = LaterBatch()
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Dictation")

    init(models: ModelManager, history: HistoryStore, tracker: AppTracker, pairing: PairingStore, preferences: Preferences) {
        self.models = models
        self.history = history
        self.tracker = tracker
        self.pairing = pairing
        self.preferences = preferences
        replies = ReplyCenter(preferences: preferences)
    }

    /// Loudness of the Mac mic right now (0 when not recording).
    var micLevel: Float {
        if activeSource == .watch { return watchLevels.isEmpty ? 0 : watchLevels.removeFirst() }
        return recorder.level
    }

    /// Coarse spectrum (32 log-spaced bands, 0…1) of the newest audio, for the terrain overlay.
    func micBands() -> [Float] {
        if activeSource == .watch {
            guard let samples = sessions.session?.samples, !samples.isEmpty else { return recorder.silentBands }
            return recorder.analyzer.bands(from: samples.suffix(SpectrumAnalyzer.size))
        }
        return recorder.spectrum()
    }

    func registerHotkey() {
        KeyboardShortcuts.onKeyDown(for: .toggleDictation) { [weak self] in self?.hotkeyDown() }
        KeyboardShortcuts.onKeyUp(for: .toggleDictation) { [weak self] in self?.hotkeyUp() }
        KeyboardShortcuts.onKeyDown(for: .cancelDictation) { [weak self] in self?.cancelFromEscape() }
        syncEscapeKey()
    }

    // MARK: - Esc to cancel

    @ObservationIgnored private var escapeRegistered = false

    /// Takes over Esc only while a Mac recording is running.
    private func syncEscapeKey() {
        let want = status == .recording && activeSource == .mac
        guard want != escapeRegistered else { return }
        escapeRegistered = want
        if want { KeyboardShortcuts.enable(.cancelDictation) } else { KeyboardShortcuts.disable(.cancelDictation) }
    }

    /// `-recordCheck <seconds>`: a real Mac recording that's then cancelled the way Esc does (nothing pasted).
    /// Used to check the overlay, target badge and outline on screen.
    func recordCheck(seconds: Double) async {
        await startRecording(locked: true)
        try? await Task.sleep(for: .seconds(seconds))
        cancelFromEscape()
    }

    private func cancelFromEscape() {
        guard status == .recording, activeSource == .mac else { return }
        log.notice("Dictation cancelled with Esc")
        awaitingSecondTap = false
        secondTapTimeout?.cancel()
        // If the shortcut is still held, its release mustn't do anything.
        ignoreComboRelease = comboPressedAt != nil
        comboPressedAt = nil
        stopOnModifierRelease = false
        cancelRecording()
        endPartials()
        lastMessage = "Cancelled."
        playSound("Funk")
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

    // Single modifier key (e.g. Option): same gestures as a key combination, recording starts on press.
    // Differences: a recording started by this press is thrown away if the key turns out to be part of a
    // combination (⌥E to type é), and while recording, the stop happens on release (so typing ⌥E while
    // locked doesn't stop it).

    @ObservationIgnored private var stopOnModifierRelease = false

    func modifierPressed() {
        if status == .recording, !awaitingSecondTap {
            stopOnModifierRelease = true
            return
        }
        hotkeyDown()
    }

    func modifierReleased() {
        if stopOnModifierRelease {
            stopOnModifierRelease = false
            Task { await stopRecordingAndPaste() }
            return
        }
        hotkeyUp()
    }

    /// The key was used in a combination, not to talk.
    func modifierChorded() {
        if stopOnModifierRelease {
            stopOnModifierRelease = false // typing while recording: keep recording
            return
        }
        if comboPressedAt != nil {
            // This press started a recording: throw it away.
            comboPressedAt = nil
            ignoreComboRelease = false
            cancelRecording()
        } else {
            // Second tap of a double-tap turned into a combination: leave the lock as it was.
            ignoreComboRelease = false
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
        guard status == .recording, activeSource == .mac else { return }
        endPartials()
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
        if preferences.anyStyleInUse { postProcessor.prewarm() }
        do {
            try recorder.start(reduceNoise: preferences.reduceNoise)
            activeSource = .mac
            recordingStartedAt = Date()
            status = .recording
            isLocked = locked
            card = nil
            lastMessage = nil
            // Wait a moment before the start sound: a press that turns out to be ⌥E is cancelled silently.
            let soundGeneration = startGeneration
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, self.status == .recording, soundGeneration == self.startGeneration else { return }
                self.playSound("Tink")
            }
            startMacPartials()
        } catch {
            report("Could not start recording: \(error.localizedDescription)")
        }
    }

    func stopRecordingAndPaste() async {
        guard status == .recording, activeSource == .mac else { return }
        isLocked = false
        awaitingSecondTap = false
        secondTapTimeout?.cancel()
        endPartials(clearText: false)
        let samples = recorder.stop()
        let duration = Double(samples.count) / AudioFormat.sampleRate
        status = .transcribing
        playSound("Pop")
        defer { status = .idle; partialText = "" }

        guard duration >= 0.3 else { report("Recording too short."); return }
        guard !SilenceDetector.isSilent(samples) else { report("No speech detected."); return }
        guard let speech = await speechOnly(samples) else { report("No speech detected."); return }
        do {
            let (text, modelId) = try await models.transcribe(speech)
            guard !text.isEmpty else { report("No speech detected."); return }
            _ = await deliver(Delivery(text: text, modelId: modelId, durationSec: duration, source: .mac))
        } catch {
            report("Transcription failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Live partial transcripts

    private func startMacPartials() {
        partialText = ""
        scheduler = PartialScheduler()
        partialGeneration += 1
        partialLoop?.cancel()
        partialLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, self.status == .recording, self.activeSource == .mac else { return }
                let audioSec = self.recorder.capturedSeconds
                guard self.scheduler.shouldStart(now: Date(), audioSec: audioSec) else { continue }
                let windowed = audioSec > PartialScheduler.longAudioSec
                let window = self.recorder.snapshot(lastSeconds: windowed ? PartialScheduler.windowSec : nil)
                self.runPartial(window) { [weak self] text in
                    self?.partialText = windowed ? PartialScheduler.cleanWindowText(text) : text
                }
            }
        }
    }

    private func endPartials(clearText: Bool = true) {
        partialLoop?.cancel()
        partialLoop = nil
        partialGeneration += 1
        if clearText { partialText = "" }
    }

    /// One throttled partial pass (the caller checked the scheduler). The result is dropped if the recording ended.
    private func runPartial(_ window: [Float], apply: @escaping (String) -> Void) {
        guard models.isSelectedInstalled, !SilenceDetector.isSilent(window) else { return }
        scheduler.didStart(now: Date())
        let generation = partialGeneration
        Task { [weak self] in
            let result = try? await self?.models.transcribe(window)
            guard let self else { return }
            self.scheduler.didFinish()
            if generation == self.partialGeneration, let text = result?.text, !text.isEmpty { apply(text) }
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

    var hookToken: String { replies.hookToken }

    func receiveHook(_ body: Data) { replies.receiveHook(body) }

    func waitForReplies(since: String?, wait: TimeInterval) async -> [ReplyItem] {
        await replies.store.wait(since: since, wait: wait)
    }

    func appList() -> AppsResponse {
        AppsResponse(apps: tracker.runningApps(), lastUsedBundleId: preferences.lastUsedBundleId)
    }

    func dictate(_ upload: DictationUpload) async throws(APIError) -> DictationResponse {
        // A watch that falls back to a plain upload has abandoned its stream.
        if status == .recording, activeSource == .watch, sessions.session?.finishing != true {
            endWatchRecording()
            sessions = SessionStore()
        }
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
        let duration = upload.durationSec.flatMap { $0 > 0 ? $0 : nil } ?? decoded.durationSec
        let (text, modelId) = try await finalText(decoded.samples)
        return await deliver(Delivery(text: text, modelId: modelId, durationSec: duration, source: .watch,
                                      requestedTarget: upload.targetBundleId, mode: upload.deliver,
                                      recordedAt: upload.recordedAt))
    }

    /// Silence check, speech trim and the final transcription, with API errors.
    private func finalText(_ samples: [Float]) async throws(APIError) -> (String, String) {
        guard !SilenceDetector.isSilent(samples) else { throw .transcriptionFailed("No speech detected.") }
        guard let speech = await speechOnly(samples) else { throw .transcriptionFailed("No speech detected.") }
        let result: (text: String, modelId: String)
        do {
            result = try await models.transcribe(speech)
        } catch let error as TranscriptionError {
            if case .modelMissing = error { throw .noModel }
            throw .transcriptionFailed(error.localizedDescription)
        } catch {
            throw .transcriptionFailed(error.localizedDescription)
        }
        guard !result.text.isEmpty else { throw .transcriptionFailed("No speech detected.") }
        return (result.text, result.modelId)
    }

    // MARK: v2 sessions

    func createSession(target: String?) async throws(APIError) -> SessionCreatedResponse {
        if preferences.anyStyleInUse { postProcessor.prewarm() }
        if sessions.expireIfNeeded() != nil { endWatchRecording() }
        let hasSession = sessions.session != nil && status == .recording && activeSource == .watch
        if !hasSession {
            guard status == .idle else { throw .busy }
        } else if sessions.session?.finishing == true {
            throw .busy
        }
        guard models.isSelectedInstalled else { throw .noModel }
        _ = sessions.create(target: target)
        activeSource = .watch
        status = .recording
        isLocked = false
        card = nil
        lastMessage = nil
        partialText = ""
        watchLevels = []
        scheduler = PartialScheduler()
        partialGeneration += 1
        startExpiryWatch()
        return SessionCreatedResponse(sessionId: sessions.session!.id.uuidString)
    }

    func appendAudio(sessionId: UUID, seq: Int, pcm: Data) async throws(APIError) -> AudioAckResponse {
        if sessions.expireIfNeeded() != nil { endWatchRecording() }
        let samples = Self.floats(fromPCM16: pcm)
        let result: SessionStore.Append
        do { result = try sessions.append(id: sessionId, seq: seq, samples: samples) } catch { throw error.apiError }
        guard let session = sessions.session else { throw SessionError.unknown.apiError }
        if result == .appended, !session.finishing {
            Self.levels(of: samples, into: &watchLevels)
            if scheduler.shouldStart(now: Date(), audioSec: session.audioSec) {
                let windowed = session.audioSec > PartialScheduler.longAudioSec
                let window = Array(PartialScheduler.window(session.samples))
                runPartial(window) { [weak self] raw in
                    guard let self, self.sessions.session?.id == sessionId else { return }
                    let text = windowed ? PartialScheduler.cleanWindowText(raw) : raw
                    self.sessions.setPartial(text, id: sessionId)
                    self.partialText = text
                }
            }
        }
        return AudioAckResponse(received: seq, partial: session.partial, audioSec: TextStats.rounded(session.audioSec, places: 2))
    }

    func finishSession(id: UUID, target: String?, deliver mode: DeliverMode) async throws(APIError) -> DictationResponse {
        if sessions.expireIfNeeded() != nil { endWatchRecording() }
        guard sessions.session?.id == id else { throw SessionError.unknown.apiError }
        if sessions.session?.finishing == true { throw .busy }
        let session: StreamSession
        do { session = try sessions.markFinishing(id: id) } catch { throw error.apiError }
        partialGeneration += 1 // late partials are dropped; the final waits for a running one
        status = .transcribing
        defer {
            _ = sessions.close(id: id)
            watchLevels = []
            partialText = ""
            status = .idle
        }
        guard session.samples.count >= 800 else { throw .badRequest("The audio is empty.") }
        let (text, modelId) = try await finalText(session.samples)
        return await deliver(Delivery(text: text, modelId: modelId, durationSec: session.audioSec, source: .watch,
                                      requestedTarget: target ?? session.target, mode: mode))
    }

    func cancelSession(id: UUID) throws(APIError) {
        if sessions.expireIfNeeded() != nil { endWatchRecording() }
        guard sessions.session?.id == id else { throw SessionError.unknown.apiError }
        if sessions.session?.finishing == true { return }
        _ = sessions.close(id: id)
        endWatchRecording()
    }

    /// The watch recording is over (cancelled, expired or replaced): back to idle.
    private func endWatchRecording() {
        guard activeSource == .watch, status == .recording else { return }
        partialGeneration += 1
        partialText = ""
        watchLevels = []
        status = .idle
    }

    /// Notices a session that went quiet for 60 s, so the overlay doesn't stay up.
    private func startExpiryWatch() {
        expiryWatch?.cancel()
        expiryWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.sessions.session != nil else { return }
                if self.sessions.expireIfNeeded() != nil { self.endWatchRecording(); return }
            }
        }
    }

    nonisolated static func floats(fromPCM16 data: Data) -> [Float] {
        let count = data.count / 2
        return data.withUnsafeBytes { raw in
            (0..<count).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
        }
    }

    /// RMS per ~33 ms, queued so the overlay's 30 Hz timer plays them back smoothly.
    nonisolated static func levels(of samples: [Float], into queue: inout [Float]) {
        let step = 528
        var i = 0
        while i < samples.count {
            let end = min(i + step, samples.count)
            var sum: Float = 0
            for j in i..<end { sum += samples[j] * samples[j] }
            queue.append((sum / Float(end - i)).squareRoot())
            i = end
        }
        if queue.count > 150 { queue.removeFirst(queue.count - 150) }
    }

    // MARK: Delivery

    /// History, clipboard, voice routing, paste and the card: one path for the hotkey, v1 and v2.
    func deliver(_ d: Delivery) async -> DictationResponse {
        let fromWatch = d.source == .watch
        var text = d.text
        var app: NSRunningApplication?
        var name: String?
        var bundleId: String?
        var routedBy = RoutedBy.none
        var requestedMissing = false
        let front = NSWorkspace.shared.frontmostApplication
        let frontOther = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front

        if d.mode == .history {
            if let requested = d.requestedTarget {
                bundleId = requested
                name = Self.runningApp(requested)?.localizedName ?? Self.installedAppName(bundleId: requested) ?? requested
            }
        } else {
            var routed = false
            if preferences.voiceRouting,
               let match = VoiceRouter.route(text, apps: routeCandidates(), aliases: preferences.voiceAliases,
                                             installed: InstalledApps.all),
               let running = await runningOrLaunch(match.app) {
                text = match.text
                app = running
                name = match.app.name
                bundleId = match.app.bundleId
                routedBy = .voice
                routed = true
            }
            if !routed {
                if let requested = d.requestedTarget {
                    app = Self.runningApp(requested)
                    requestedMissing = app == nil
                    bundleId = requested
                    name = app?.localizedName ?? Self.installedAppName(bundleId: requested) ?? requested
                    routedBy = .target
                } else {
                    name = frontOther?.localizedName
                    bundleId = frontOther?.bundleIdentifier
                    // The Mac hotkey pastes where the cursor is; the watch brings the frontmost app forward.
                    app = fromWatch ? front : nil
                    routedBy = .frontmost
                }
            }
            if fromWatch, let bundleId, bundleId != Bundle.main.bundleIdentifier {
                preferences.lastUsedBundleId = bundleId
            }
            // Starts the 10-minute window in which Claude Code replies go to the watch.
            if fromWatch { replies.noteWatchDictation(bundleId: bundleId) }
        }

        // "…, press enter": strip it and press Return after pasting. Some apps always get Return (Settings).
        let submit = SubmitCommand.extract(text)
        text = submit.text
        let pressReturn = d.mode != .history
            && (submit.pressEnter || bundleId.map { preferences.returnApps.contains($0) } ?? false)

        // Styles: rewrite for the destination app (falls back to what was said).
        let said = text
        var styleUsed: TextStyle?
        let style = preferences.style(for: bundleId)
        if style != .asIs {
            partialText = text
            isPolishing = true
            let result = await postProcessor.rewrite(text, style: style)
            isPolishing = false
            switch result {
            case .rewritten(let rewritten):
                text = rewritten
                styleUsed = style
            case .original(let reason):
                log.notice("Style \(style.rawValue) not applied: \(reason)")
            }
        }

        partialText = text
        let record = history.add(text: text, durationSec: d.durationSec, source: d.source,
                                 targetAppName: name, targetBundleId: bundleId, modelId: d.modelId,
                                 date: d.recordedAt ?? .now,
                                 originalText: styleUsed == nil ? nil : said, style: styleUsed?.rawValue)

        let outcome: PasteOutcome
        if d.mode == .history {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            outcome = .noTextField
            let extra = laterBatch.register(now: Date())
            card = TranscriptCard(text: text, fromWatch: true, outcome: outcome, targetApp: name,
                                  sentLater: true, extraCount: extra)
        } else {
            if requestedMissing {
                // A requested app that isn't running can't receive the paste; the text is still copied.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                outcome = .failed
            } else {
                outcome = await Paster.paste(text, into: app, restoreClipboardAfter: !fromWatch && preferences.restoreClipboard,
                                             onlyIntoTextField: true)
                if outcome.pasted { lastPasteTarget = bundleId ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
                if outcome.pasted, pressReturn {
                    // Let the app take the pasted text before sending it.
                    try? await Task.sleep(for: .milliseconds(180))
                    Paster.postReturn()
                }
            }
            if fromWatch {
                lastMessage = outcome.pasted ? nil : "Watch dictation copied to the clipboard (couldn't paste)."
            } else {
                switch outcome {
                case .pasted: lastMessage = nil
                case .noTextField: lastMessage = "No text field selected — copied to the clipboard."
                case .failed: lastMessage = "Copied to clipboard (allow Accessibility to paste automatically)."
                }
            }
            if !outcome.pasted || preferences.showTranscriptAfterDictation {
                card = TranscriptCard(text: text, fromWatch: fromWatch, outcome: outcome, targetApp: name)
            }
        }
        return DictationResponse(
            id: record.id.uuidString, text: text, words: record.words,
            durationSec: TextStats.rounded(d.durationSec, places: 2), wpm: TextStats.rounded(record.wpm),
            pasted: outcome.pasted, targetApp: name, routedBy: routedBy.rawValue)
    }

    // MARK: Voice routing helpers

    /// Running regular apps, plus installed apps that aliases point to.
    private func routeCandidates() -> [VoiceRouter.App] {
        var apps = tracker.runningApps().map { VoiceRouter.App(bundleId: $0.bundleId, name: $0.name, isRunning: true) }
        // Nicknames point at apps you picked: include them even when they aren't running (they're opened).
        for alias in preferences.voiceAliases {
            if let id = alias.bundleId {
                guard !apps.contains(where: { $0.bundleId.caseInsensitiveCompare(id) == .orderedSame }),
                      let name = InstalledApps.name(for: id) else { continue }
                apps.append(VoiceRouter.App(bundleId: id, name: name, isRunning: false))
            } else {
                let target = alias.appName.lowercased()
                guard !apps.contains(where: { $0.name.lowercased() == target }),
                      let installed = Self.installedApp(named: alias.appName) else { continue }
                apps.append(VoiceRouter.App(bundleId: installed, name: alias.appName, isRunning: false))
            }
        }
        return apps
    }

    /// The running app, or launches it and waits (≤ 3 s) until it is frontmost.
    private func runningOrLaunch(_ app: VoiceRouter.App) async -> NSRunningApplication? {
        if let running = Self.runningApp(app.bundleId) { return running }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleId) else { return nil }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        guard let launched = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration) else { return nil }
        for _ in 0 ..< 30 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == launched.processIdentifier { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(400)) // let its window appear
        return launched
    }
}

private extension DictationController {
    static func runningApp(_ bundleId: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first { !$0.isTerminated }
    }

    /// Bundle id of "<name>.app" in the usual application folders.
    static func installedApp(named name: String) -> String? {
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                    NSHomeDirectory() + "/Applications"]
        for dir in dirs {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).app")
            if let id = Bundle(url: url)?.bundleIdentifier { return id }
        }
        return nil
    }

    /// "TextEdit" for com.apple.TextEdit, even when it isn't running.
    static func installedAppName(bundleId: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
