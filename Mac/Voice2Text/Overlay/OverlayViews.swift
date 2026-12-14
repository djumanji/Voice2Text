import SwiftUI

/// How the floating recording indicator looks.
enum OverlayStyle: String, CaseIterable, Identifiable {
    case panel, notch, capsule, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panel: "Panel"
        case .notch: "Notch"
        case .capsule: "Capsule"
        case .none: "None"
        }
    }
}

/// What the overlay is showing right now.
enum OverlayPhase: Equatable {
    case recording
    case transcribing(fromWatch: Bool)

    var isTranscribing: Bool {
        if case .transcribing = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .recording: "Listening"
        case .transcribing(let fromWatch): fromWatch ? "Transcribing from watch" : "Transcribing"
        }
    }
}

/// Animation state shared by the overlay views: the notch opening/closing, and the lock badge.
@Observable
final class OverlayChrome {
    var expanded = true
    var locked = false
    /// The newest words of the recording in progress (empty: no text row).
    var liveText = ""
}

/// Up to three lines of live text, newest words always visible: "…and then we can review the quarter".
struct LiveTextLine: View {
    let text: String
    var color: Color = .primary
    var size: CGFloat = 12
    /// Width the text gets, to work out how much of the end fits in `lines` lines.
    var width: CGFloat = 270
    var lines = 3

    var body: some View {
        Text(Self.tail(of: text, fitting: width, lines: lines, fontSize: size))
            .font(.system(size: size))
            .foregroundStyle(color)
            .lineLimit(lines)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
            .animation(nil, value: text)
    }

    /// The end of `text` that fits in about `lines` lines, cut at a word boundary, with a leading "…".
    static func tail(of text: String, fitting width: CGFloat, lines: Int, fontSize: CGFloat) -> String {
        let charsPerLine = max(10, Int(width / (fontSize * 0.5)))
        let budget = Int(Double(charsPerLine * lines) * 0.85)
        guard text.count > budget else { return text }
        var tail = String(text.suffix(budget))
        if let space = tail.firstIndex(of: " ") { tail = String(tail[tail.index(after: space)...]) }
        return "…" + tail
    }
}

/// Rolling window of recent mic levels (0…1), newest last. Drives the waveform bars.
@Observable
final class LevelHistory {
    private(set) var values: [CGFloat]

    init(count: Int = 48) {
        values = Array(repeating: 0, count: count)
    }

    /// Takes a raw RMS level and maps it to 0…1 on a dB scale (-50 dB → 0, -10 dB → 1).
    func push(rms: Float) {
        let db = 20 * log10(max(rms, 0.000_01))
        let normalized = CGFloat(min(max((db + 50) / 40, 0), 1))
        // Rise quickly, fall gently, so bars move smoothly instead of flickering.
        let previous = values.last ?? 0
        let factor: CGFloat = normalized > previous ? 0.65 : 0.22
        values.removeFirst()
        values.append(previous + (normalized - previous) * factor)
    }

    func reset() {
        values = Array(repeating: 0, count: values.count)
    }
}

/// Vertical bars: live mic levels while recording, a travelling wave while transcribing.
struct WaveformBars: View {
    let history: LevelHistory
    let phase: OverlayPhase
    var barCount: Int
    var barWidth: CGFloat = 2.5
    var spacing: CGFloat = 2
    var minHeight: CGFloat = 3
    var color: Color = .primary

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            Canvas { canvas, size in
                let time = context.date.timeIntervalSinceReferenceDate
                let levels = Array(history.values.suffix(barCount))
                let total = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
                var x = (size.width - total) / 2
                for i in 0..<barCount {
                    let value: CGFloat
                    switch phase {
                    case .recording:
                        value = i < levels.count ? levels[i] : 0
                    case .transcribing:
                        value = 0.25 + 0.25 * CGFloat(sin(time * 6 - Double(i) * 0.45))
                    }
                    let height = max(minHeight, value * size.height)
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                    canvas.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
                    x += barWidth + spacing
                }
            }
        }
    }
}

// MARK: - Styles

/// A card near the bottom of the screen with the app name, state and a wide waveform.
struct PanelOverlay: View {
    let history: LevelHistory
    let phase: OverlayPhase
    var chrome = OverlayChrome()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.black))
                Text("Voice2Text").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(phase.title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if phase == .recording {
                    if chrome.locked {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    PulsingDot()
                }
            }
            WaveformBars(history: history, phase: phase, barCount: 48, barWidth: 2.5, spacing: 2.2, minHeight: 2.5)
                .frame(height: 22)
            if phase == .recording || phase.isTranscribing, !chrome.liveText.isEmpty {
                LiveTextLine(text: chrome.liveText, color: .primary.opacity(0.85), size: 12, width: 272)
            }
        }
        .animation(.easeOut(duration: 0.15), value: chrome.liveText.isEmpty)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.25)))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .padding(16) // room for the shadow inside the window
    }
}

/// A black island that grows out of the camera notch (or a notch-sized gap on other screens):
/// a status dot on the left, live bars on the right. Springs open on show and folds back into the notch on hide.
struct NotchOverlay: View {
    let history: LevelHistory
    let phase: OverlayPhase
    /// Width of the camera notch; the island extends past it on both sides.
    let notchWidth: CGFloat
    let height: CGFloat
    var chrome = OverlayChrome()

    static let wing: CGFloat = 64
    /// Room below the notch for up to three lines of live text.
    static let textRow: CGFloat = 58

    var body: some View {
        let width = chrome.expanded ? notchWidth + Self.wing * 2 : notchWidth
        let hasText = chrome.expanded && !chrome.liveText.isEmpty
        let textWidth = width - 28
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                leading.frame(width: Self.wing)
                Spacer(minLength: 0)
                WaveformBars(history: history, phase: phase, barCount: 9, barWidth: 2.5, spacing: 2, minHeight: 2.5, color: .white)
                    .frame(width: 38, height: height * 0.5)
                    .frame(width: Self.wing)
            }
            .frame(height: height)
            if hasText {
                LiveTextLine(text: chrome.liveText, color: .white.opacity(0.85), size: 11, width: textWidth)
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            }
        }
        .opacity(chrome.expanded ? 1 : 0)
        .frame(width: width, alignment: .top)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: height * 0.45, bottomTrailingRadius: height * 0.45, style: .continuous)
                .fill(.black)
        )
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hasText)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var leading: some View {
        switch phase {
        case .recording:
            HStack(spacing: 5) {
                PulsingDot()
                if chrome.locked {
                    Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                }
            }
        case .transcribing(let fromWatch):
            Image(systemName: fromWatch ? "applewatch" : "text.bubble")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .symbolEffect(.pulse)
        }
    }
}

/// A red recording dot that gently breathes.
struct PulsingDot: View {
    @State private var on = false

    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: 8, height: 8)
            .scaleEffect(on ? 1 : 0.7)
            .opacity(on ? 1 : 0.6)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

/// A compact black capsule near the bottom of the screen.
struct CapsuleOverlay: View {
    let history: LevelHistory
    let phase: OverlayPhase
    var chrome = OverlayChrome()

    var body: some View {
        let hasText = !chrome.liveText.isEmpty
        // A pill while it's just bars; a rounded card once there are lines of text.
        let shape = RoundedRectangle(cornerRadius: hasText ? 18 : 25, style: .continuous)
        HStack(alignment: .center, spacing: 10) {
            if chrome.locked, phase == .recording {
                Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8))
            }
            WaveformBars(history: history, phase: phase, barCount: hasText ? 8 : 14, barWidth: 3, spacing: 2.5, minHeight: 3, color: .white)
                .frame(width: hasText ? 48 : 84, height: 22)
            if hasText {
                LiveTextLine(text: chrome.liveText, color: .white.opacity(0.9), size: 12, width: 270)
            }
        }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hasText)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(shape.fill(.black))
            .overlay(shape.strokeBorder(phase == .recording ? Color.red.opacity(0.7) : .white.opacity(0.2), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
            .padding(16)
    }
}

/// Small static previews for the Settings picker.
struct OverlayStylePreview: View {
    let style: OverlayStyle
    @State private var history: LevelHistory = {
        let h = LevelHistory()
        for i in 0..<48 { h.push(rms: Float(0.02 + 0.12 * abs(sin(Double(i) * 0.5)))) }
        return h
    }()

    var body: some View {
        ZStack {
            LinearGradient(colors: [.pink.opacity(0.5), .purple.opacity(0.5), .blue.opacity(0.5)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            switch style {
            case .panel:
                PanelOverlay(history: history, phase: .recording)
                    .scaleEffect(0.42)
            case .notch:
                VStack(spacing: 0) {
                    Rectangle().fill(.black.opacity(0.85)).frame(height: 6)
                    NotchOverlay(history: history, phase: .recording, notchWidth: 40, height: 18)
                        .scaleEffect(0.8, anchor: .top)
                    Spacer()
                }
            case .capsule:
                CapsuleOverlay(history: history, phase: .recording)
                    .scaleEffect(0.7)
            case .none:
                Image(systemName: "eye.slash").font(.title2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 150, height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Transcript card

/// Shown when a transcript couldn't be pasted (no text field selected, no permission…):
/// the text, plus Copy and close. Styled to match the chosen recording display.
struct TranscriptCardView: View {
    let card: DictationController.TranscriptCard
    let style: OverlayStyle
    var onClose: () -> Void
    var onHover: (Bool) -> Void

    @State private var copied = false
    @State private var appeared = false

    /// Capsule and Notch get dark glass; Panel gets the light material it uses while recording.
    private var dark: Bool { style == .capsule || style == .notch }
    private static let radius: CGFloat = 24

    private var title: String {
        if card.sentLater { return "From watch · sent later" }
        let reason = switch card.outcome {
        case .noTextField: "No text field selected"
        case .failed: "Couldn't paste"
        case .pasted: card.targetApp.map { "Pasted into \($0)" } ?? "Pasted"
        }
        return card.fromWatch ? "From watch · \(reason)" : reason
    }

    private var badge: (symbol: String, color: Color) {
        if card.sentLater { return ("applewatch", .purple) }
        switch card.outcome {
        case .pasted: return ("checkmark", .green)
        case .noTextField: return ("text.cursor", .orange)
        case .failed: return ("exclamationmark", .red)
        }
    }

    private var primary: Color { dark ? .white : .primary }
    private var secondary: Color { dark ? .white.opacity(0.6) : .secondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: badge.symbol)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(badge.color.gradient, in: Circle())
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(secondary)
                        .frame(width: 22, height: 22)
                        .background(primary.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }

            Text(card.text)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(primary)
                .lineSpacing(2)
                .lineLimit(8)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(TextStats.wordCount(card.text)) words")
                    if card.extraCount > 0 {
                        Text("+\(card.extraCount) more in History")
                    } else if card.outcome != .pasted {
                        Text("Also on your clipboard")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(card.text, forType: .string)
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(0.8))
                        onClose()
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .foregroundStyle(.white)
                        .background((copied ? Color.green : Color.accentColor).gradient, in: Capsule())
                        .shadow(color: (copied ? Color.green : Color.accentColor).opacity(0.4), radius: 6, y: 2)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("c", modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 380)
        .background { background }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.22 : 0.5), .white.opacity(dark ? 0.04 : 0.1)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .onHover(perform: onHover)
        // Notch: slides down from under the menu bar; others rise into place.
        .offset(y: appeared ? 0 : (style == .notch ? -18 : 14))
        .scaleEffect(appeared ? 1 : 0.96)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { appeared = true }
        }
        .padding(22) // room for the shadow inside the window
    }

    @ViewBuilder
    private var background: some View {
        if dark {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [Color(white: 0.13).opacity(0.92), Color(white: 0.04).opacity(0.95)],
                               startPoint: .top, endPoint: .bottom)
            }
            .environment(\.colorScheme, .dark)
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }
}
