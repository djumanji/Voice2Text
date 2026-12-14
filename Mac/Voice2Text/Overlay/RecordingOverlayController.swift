import AppKit
import SwiftUI

/// Shows the floating recording indicator while dictating (from the Mac or the watch).
///
/// The window never takes focus or clicks, so pasting into the app underneath keeps working.
final class RecordingOverlayController {
    private let dictation: DictationController
    private let preferences: Preferences
    private let history = LevelHistory()
    private let chrome = OverlayChrome()
    private let targets = PasteTargetTracker()
    private var panel: OverlayPanel?
    private var levelTimer: Timer?
    private var shownPhase: OverlayPhase?
    private var shownStyle: OverlayStyle?

    init(dictation: DictationController, preferences: Preferences) {
        self.dictation = dictation
        self.preferences = preferences
    }

    func start() {
        targets.onChange = { [weak self] target in
            self?.chrome.target = target
            self?.syncStyle()
        }
        observe()
    }

    /// Re-runs `update()` every time the dictation status, source or overlay style changes.
    private func observe() {
        withObservationTracking {
            _ = dictation.status
            _ = dictation.activeSource
            _ = dictation.card
            _ = dictation.isLocked
            _ = dictation.isPolishing
            _ = preferences.styleOverride
            _ = dictation.partialText
            _ = preferences.overlayStyle
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.update()
                self?.observe()
            }
        }
    }

    // MARK: - Preview

    @ObservationIgnored private var previewTask: Task<Void, Never>?

    /// Shows `style` for a few seconds with a simulated voice, then a moment of "Transcribing".
    /// Used when picking a style in Settings (and by `-overlayDemo <style>` for screenshots).
    func preview(_ style: OverlayStyle, seconds: Double = 2.5) {
        guard style != .none, dictation.status == .idle else { return }
        previewTask?.cancel()
        stopLevelTimer()
        shownPhase = nil
        show(.recording, style: style)
        stopLevelTimer()
        previewTask = Task { @MainActor [weak self] in
            let start = Date()
            while let self, !Task.isCancelled, Date().timeIntervalSince(start) < seconds {
                let t = Date().timeIntervalSince(start)
                // Syllable-like bursts: fast wobble under a slower envelope.
                let rms = 0.004 + 0.12 * abs(sin(t * 9)) * (0.5 + 0.5 * sin(t * 2.3))
                self.history.push(rms: Float(rms))
                self.history.pushBands(LevelHistory.demoBands(time: t))
                try? await Task.sleep(for: .milliseconds(33))
            }
            guard let self, !Task.isCancelled, self.dictation.status == .idle else { return }
            self.show(.transcribing(fromWatch: false), style: style)
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, self.dictation.status == .idle else { return }
            self.hide()
        }
    }

    @ObservationIgnored private var appearTask: Task<Void, Never>?

    /// The style chip: which style this dictation gets, and the quick switch.
    private func syncStyle() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let target = chrome.target?.bundleId ?? (front == Bundle.main.bundleIdentifier ? nil : front)
        chrome.style = preferences.style(for: target)
        chrome.styleIsAuto = preferences.styleOverride == nil
        chrome.polishing = dictation.isPolishing
        chrome.onCycleStyle = { [weak self] in self?.cycleStyle() }
    }

    /// Automatic → As is → Clean → Concise → Bullets → Formal → Friendly → Automatic.
    private func cycleStyle() {
        let order: [TextStyle?] = [nil] + TextStyle.allCases.map { Optional($0) }
        let index = order.firstIndex(of: preferences.styleOverride) ?? 0
        preferences.styleOverride = order[(index + 1) % order.count]
        syncStyle()
    }

    private func update() {
        previewTask?.cancel()
        previewTask = nil
        let phase: OverlayPhase? = switch dictation.status {
        case .idle: nil
        case .recording: .recording
        case .transcribing: .transcribing(fromWatch: dictation.activeSource == .watch)
        }
        let style = preferences.overlayStyle
        chrome.locked = dictation.isLocked
        // Track where the text will paste while a Mac recording runs.
        if dictation.status == .recording, dictation.activeSource == .mac { targets.start() } else { targets.stop() }
        syncStyle()
        chrome.liveText = phase == nil ? "" : dictation.partialText
        if phase == nil, let card = dictation.card {
            showCard(card, style: style)
            return
        }
        guard let phase, style != .none else { hide(); return }
        guard phase != shownPhase || style != shownStyle else { return }
        if phase == .recording, shownPhase == nil, dictation.activeSource == .mac {
            // Appear after a beat, so pressing Option to type é (cancelled at once) doesn't flash the overlay.
            appearTask?.cancel()
            appearTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, !Task.isCancelled, self.dictation.status == .recording, self.shownPhase == nil else { return }
                self.show(.recording, style: self.preferences.overlayStyle)
            }
            return
        }
        show(phase, style: style)
    }

    private func show(_ phase: OverlayPhase, style: OverlayStyle) {
        let screen = Self.activeScreen()
        if shownPhase == nil { history.reset() }
        shownPhase = phase
        shownStyle = style

        let content: AnyView
        let size: CGSize
        let origin: CGPoint
        let frame = screen.frame
        switch style {
        case .notch:
            let notch = Self.notchWidth(of: screen)
            let height = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
            content = AnyView(NotchOverlay(history: history, phase: phase, notchWidth: notch, height: height, chrome: chrome))
            size = CGSize(width: notch + NotchOverlay.wing * 2, height: height + NotchOverlay.textRow)
            origin = CGPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height)
        case .panel:
            content = AnyView(PanelOverlay(history: history, phase: phase, chrome: chrome)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom))
            size = CGSize(width: 332, height: 170)
            origin = CGPoint(x: frame.midX - size.width / 2, y: screen.visibleFrame.minY + 24)
        case .terrain:
            content = AnyView(TerrainOverlay(history: history, phase: phase, chrome: chrome)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom))
            size = CGSize(width: 440, height: 380)
            origin = CGPoint(x: frame.midX - size.width / 2, y: screen.visibleFrame.minY + 4)
        case .capsule, .none:
            content = AnyView(CapsuleOverlay(history: history, phase: phase, chrome: chrome)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom))
            size = CGSize(width: 420, height: 120)
            origin = CGPoint(x: frame.midX - size.width / 2, y: screen.visibleFrame.minY + 24)
        }

        shownCard = nil
        cardTimer?.cancel()
        let panel = self.panel ?? OverlayPanel()
        // Clickable while showing, so the style chip works (the panel never activates the app).
        panel.setInteractive(true)
        panel.setContent(content, size: size)
        panel.setFrameOrigin(origin)
        panel.level = style == .notch ? .statusBar + 1 : .statusBar
        let appearing = self.panel == nil || !panel.isVisible || isHiding
        isHiding = false
        if appearing {
            if style == .notch {
                // Grow out of the notch: start notch-sized, then spring open.
                chrome.expanded = false
                panel.alphaValue = 1
                panel.orderFrontRegardless()
                DispatchQueue.main.async { [chrome] in
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.72)) { chrome.expanded = true }
                }
            } else {
                chrome.expanded = true
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
            }
        } else {
            chrome.expanded = true
        }
        self.panel = panel

        if phase == .recording { startLevelTimer() } else { stopLevelTimer() }
    }

    // MARK: - Transcript card

    @ObservationIgnored private var shownCard: DictationController.TranscriptCard.ID?
    @ObservationIgnored private var cardTimer: Task<Void, Never>?
    @ObservationIgnored private var cardHovered = false
    /// The card goes away on its own after this long (the countdown pauses while the mouse is over it).
    private static let cardLifetime: Duration = .seconds(15)
    /// A card for a transcript that was pasted fine is just a confirmation: shorter.
    private static let pastedCardLifetime: Duration = .seconds(4)
    @ObservationIgnored private var cardIsConfirmation = false

    private func showCard(_ card: DictationController.TranscriptCard, style: OverlayStyle) {
        guard shownCard != card.id else { return }
        stopLevelTimer()
        shownPhase = nil
        shownStyle = nil
        shownCard = card.id
        cardHovered = false
        cardIsConfirmation = card.outcome == .pasted
        isHiding = false

        let screen = Self.activeScreen()
        let view = TranscriptCardView(
            card: card, style: style,
            onClose: { [weak self] in self?.dictation.dismissCard() },
            onHover: { [weak self] hovering in
                self?.cardHovered = hovering
                if !hovering { self?.startCardTimer() }
            })
        let panel = self.panel ?? OverlayPanel()
        panel.setInteractive(true)
        let size = panel.setFittingContent(AnyView(view))
        let frame = screen.frame
        // Notch: a floating card just below the menu bar (the window's shadow margin gives the gap).
        let menuBar = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let origin = style == .notch
            ? CGPoint(x: frame.midX - size.width / 2, y: frame.maxY - menuBar - size.height + 14)
            : CGPoint(x: frame.midX - size.width / 2, y: screen.visibleFrame.minY + 24)
        panel.setFrameOrigin(origin)
        panel.level = style == .notch ? .statusBar + 1 : .statusBar
        if !panel.isVisible || panel.alphaValue < 1 {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        }
        self.panel = panel
        startCardTimer()
    }

    private func startCardTimer() {
        cardTimer?.cancel()
        cardTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.cardIsConfirmation == true ? Self.pastedCardLifetime : Self.cardLifetime)
            guard let self, !Task.isCancelled, !self.cardHovered else { return }
            self.dictation.dismissCard()
        }
    }

    /// True while the panel is fading / folding away (a new dictation can interrupt it).
    @ObservationIgnored private var isHiding = false

    private func hide() {
        cardTimer?.cancel()
        let wasNotchIsland = shownStyle == .notch && shownPhase != nil
        shownCard = nil
        stopLevelTimer()
        shownPhase = nil
        shownStyle = nil
        guard let panel, panel.isVisible else { return }
        isHiding = true
        if wasNotchIsland {
            // Fold back into the notch, then disappear.
            withAnimation(.easeIn(duration: 0.22)) { chrome.expanded = false }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(260))
                self.finishHiding()
            }
        } else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 }) { [weak self] in
                Task { @MainActor in self?.finishHiding() }
            }
        }
    }

    private func finishHiding() {
        // A new dictation may have started meanwhile.
        guard isHiding, shownPhase == nil, shownCard == nil else { return }
        isHiding = false
        panel?.orderOut(nil)
        // Drop the SwiftUI content: hidden views with redraw loops would keep using CPU.
        panel?.contentView = nil
    }

    private func startLevelTimer() {
        guard levelTimer == nil else { return }
        levelTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.history.push(rms: self.dictation.micLevel)
                if self.shownStyle == .terrain { self.history.pushBands(self.dictation.micBands()) }
            }
        }
    }

    private func stopLevelTimer() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    /// The screen with the mouse pointer: that's where the user is looking.
    private static func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Width of the camera notch, or a notch-sized gap on screens without one.
    private static func notchWidth(of screen: NSScreen) -> CGFloat {
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return screen.frame.width - left.width - right.width
        }
        return 180
    }
}

/// Borderless, click-through panel that floats above everything on every Space and never becomes key.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    private var interactive = false

    // Becoming key in a non-activating panel doesn't activate Voice2Text, so the app underneath
    // stays in front; it just lets the card's buttons take clicks.
    override var canBecomeKey: Bool { interactive }
    override var canBecomeMain: Bool { false }

    /// Click-through while recording; clickable for the transcript card.
    func setInteractive(_ on: Bool) {
        interactive = on
        ignoresMouseEvents = !on
    }

    /// Sizes the panel to the view's natural size and returns it.
    func setFittingContent(_ view: AnyView) -> CGSize {
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        contentView = hosting
        setContentSize(size)
        return size
    }

    func setContent(_ view: AnyView, size: CGSize) {
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        contentView = hosting
        setContentSize(size)
    }
}
