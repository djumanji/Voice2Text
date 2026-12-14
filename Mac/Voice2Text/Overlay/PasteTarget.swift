import AppKit
import SwiftUI

/// Where a Mac dictation will paste: the app in front and whether its focused element takes text.
/// Polled while recording, so clicking into another app or field updates the overlay straight away.
@MainActor
final class PasteTargetTracker {
    struct Target: Equatable {
        var appName: String?
        var bundleId: String?
        var focus: FocusInspector.Focus
        var frame: CGRect?
    }

    var onChange: (Target?) -> Void = { _ in }

    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var inFlight = false
    private var last: Target?
    private let highlight = PasteHighlight()

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        last = nil
        highlight.hide()
        onChange(nil)
    }

    private func refresh() {
        guard timer != nil || last == nil, !inFlight else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let isSelf = front?.bundleIdentifier == Bundle.main.bundleIdentifier
        let name = isSelf ? nil : front?.localizedName
        let bundleId = isSelf ? nil : front?.bundleIdentifier
        inFlight = true
        // Accessibility calls are IPC to the other app: keep them off the main thread.
        Task.detached(priority: .userInitiated) {
            let result = FocusInspector.inspect()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inFlight = false
                guard self.timer != nil else { return }
                let target = Target(appName: name, bundleId: bundleId, focus: isSelf ? .notEditable : result.focus, frame: result.frame)
                guard target != self.last else { return }
                self.last = target
                self.onChange(target)
                if let frame = target.frame { self.highlight.show(around: frame) } else { self.highlight.hide() }
            }
        }
    }
}

/// A soft glowing outline around the text field the dictation will paste into. Click-through.
@MainActor
final class PasteHighlight {
    private var window: NSPanel?
    private static let inset: CGFloat = -4

    func show(around frame: CGRect) {
        let rect = frame.insetBy(dx: Self.inset, dy: Self.inset)
        let window = self.window ?? Self.makeWindow()
        if window.contentView == nil {
            window.contentView = NSHostingView(rootView: PasteHighlightView())
        }
        let animate = window.isVisible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.18 : 0
            window.animator().setFrame(rect, display: true)
        }
        if !window.isVisible {
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; window.animator().alphaValue = 1 }
        }
        self.window = window
    }

    func hide() {
        guard let window, window.isVisible else { return }
        window.orderOut(nil)
        window.contentView = nil
    }

    private static func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        return panel
    }
}

private struct PasteHighlightView: View {
    @State private var glow = false

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(glow ? 0.95 : 0.55), lineWidth: 2)
            .shadow(color: Color.accentColor.opacity(glow ? 0.7 : 0.3), radius: glow ? 7 : 3)
            .padding(1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { glow = true }
            }
    }
}
