import SwiftUI

/// How the floating recording indicator looks.
enum OverlayStyle: String, CaseIterable, Identifiable {
    case panel, notch, capsule, terrain, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panel: "Panel"
        case .notch: "Notch"
        case .capsule: "Capsule"
        case .terrain: "Terrain"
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
    /// The style this dictation will be rewritten in, and whether it comes from Automatic (per app).
    var style: TextStyle = .asIs
    var styleIsAuto = true
    /// True while the transcript is being rewritten ("Polishing · Formal").
    var polishing = false
    /// Quick switch: tapping the style chip cycles Automatic → As is → Clean → …
    var onCycleStyle: () -> Void = {}
    /// Where a Mac dictation will paste (nil: unknown / not shown).
    var target: PasteTargetTracker.Target?
}

/// "→ [icon] Slack" — where the text will go; orange "No text field" when nothing focused can take text.
struct TargetBadge: View {
    let chrome: OverlayChrome
    var dark = true
    var compact = false

    var body: some View {
        if let target = chrome.target {
            let noField = target.focus == .notEditable
            HStack(spacing: 4) {
                if let id = target.bundleId, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 14, height: 14)
                }
                if !compact {
                    Text(noField ? "No text field · will copy" : (target.appName ?? "Clipboard"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(noField ? Color.orange : (dark ? Color.white.opacity(0.75) : Color.secondary))
                } else if noField {
                    Circle().fill(.orange).frame(width: 5, height: 5)
                }
            }
            .help(noField ? "Nothing that takes text is selected — the text will be copied, not pasted."
                          : "Pasting into \(target.appName ?? "the app in front")")
            .animation(.easeOut(duration: 0.15), value: target)
        }
    }
}

/// The style chip in the overlay: "Auto · Formal" while recording (click to switch), "Polishing · Formal" after.
struct StyleChip: View {
    let chrome: OverlayChrome
    var dark = true

    var body: some View {
        let text = chrome.polishing
            ? "Polishing · \(chrome.style.title)"
            : (chrome.styleIsAuto ? "Auto · \(chrome.style.title)" : chrome.style.title)
        Button(action: chrome.onCycleStyle) {
            HStack(spacing: 4) {
                Image(systemName: chrome.polishing ? "sparkles" : chrome.style.symbol)
                    .font(.system(size: 9, weight: .bold))
                    .symbolEffect(.pulse, isActive: chrome.polishing)
                Text(text)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                if !chrome.polishing {
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.6)
                }
            }
            .foregroundStyle(dark ? Color.white.opacity(0.85) : Color.primary.opacity(0.8))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background((dark ? Color.white : Color.black).opacity(0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(chrome.polishing)
        .help("Style for this dictation — click to switch")
        .animation(.easeOut(duration: 0.15), value: text)
    }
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
        terrain = Array(repeating: 0, count: Self.terrainRows * Self.terrainCols)
        pending = Array(repeating: 0, count: Self.terrainCols)
        ticks = 0
    }

    // MARK: Terrain

    static let terrainRows = 36
    static let terrainCols = 32
    /// Seconds between two terrain rows (a row is pushed every third level tick).
    static let rowInterval = 0.1

    /// Row heights 0…1, row 0 (the front) newest. Columns are frequency bands, low to high.
    private(set) var terrain = [Float](repeating: 0, count: terrainRows * terrainCols)
    @ObservationIgnored private(set) var lastRowTime = Date.timeIntervalSinceReferenceDate
    @ObservationIgnored private var pending = [Float](repeating: 0, count: terrainCols)
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var serial = 0

    /// Called every level tick (about 30 Hz) with fresh band levels; every third call a new row is committed.
    func pushBands(_ bands: [Float]) {
        for c in 0..<min(bands.count, pending.count) { pending[c] = max(pending[c], bands[c]) }
        ticks += 1
        guard ticks >= 3 else { return }
        ticks = 0
        pushRow(pending)
        for c in 0..<pending.count { pending[c] = 0 }
    }

    /// Adds a row at the front: smoothed against the previous one, shaped into a ridge (mountains in the middle,
    /// calm at the edges) with a little smooth noise so silence is a gentle low terrain rather than a flat sheet.
    func pushRow(_ bands: [Float]) {
        let cols = Self.terrainCols
        serial += 1
        var row = [Float](repeating: 0, count: cols)
        for c in 0..<cols {
            let previous = terrain[c]
            let target = c < bands.count ? bands[c] : 0
            let neighbours = (c > 0 ? bands[min(c - 1, bands.count - 1)] : target) * 0.25
                + target * 0.5 + (c + 1 < bands.count ? bands[c + 1] : target) * 0.25
            row[c] = previous + (neighbours - previous) * (neighbours > previous ? 0.75 : 0.4)
        }
        let s = Float(serial)
        for c in 0..<cols {
            let x = Float(c) / Float(cols - 1)
            let envelope = pow(sin(.pi * x), 0.7)                 // 0 at both edges
            let noise = 0.045 * (sin(x * 9 + s * 0.11) + sin(x * 23 - s * 0.07) * 0.7 + sin(x * 47 + s * 0.31) * 0.5) + 0.075
            row[c] = min(1, max(0, row[c] * 0.95 + noise) * (0.25 + 0.75 * envelope))
        }
        terrain.removeLast(cols)
        terrain.insert(contentsOf: row, at: 0)
        lastRowTime = Date.timeIntervalSinceReferenceDate
    }

    /// A fake voice spectrum for demos and previews: formant-like bumps that drift with time.
    static func demoBands(time t: Double) -> [Float] {
        let level = 0.5 + 0.5 * sin(t * 2.3)
        let burst = abs(sin(t * 5.5)) * level
        return (0..<terrainCols).map { c in
            let x = Double(c) / Double(terrainCols - 1)
            let f1 = exp(-pow((x - (0.25 + 0.08 * sin(t * 1.3))) / 0.12, 2))
            let f2 = exp(-pow((x - (0.55 + 0.1 * sin(t * 0.9 + 1))) / 0.1, 2)) * 0.8
            let f3 = exp(-pow((x - 0.8) / 0.08, 2)) * 0.45 * burst
            return Float(min(1, (f1 + f2 + f3) * (0.15 + 0.85 * burst)))
        }
    }
}

/// Vertical bars: live mic levels while recording, a travelling wave while transcribing.
/// False for static previews (Settings tiles): stops the 30 fps redraw loops, which otherwise run
/// whenever the view exists — even when nobody is dictating.
extension EnvironmentValues {
    @Entry var overlayAnimating: Bool = true
}

struct WaveformBars: View {
    @Environment(\.overlayAnimating) private var animating
    let history: LevelHistory
    let phase: OverlayPhase
    var barCount: Int
    var barWidth: CGFloat = 2.5
    var spacing: CGFloat = 2
    var minHeight: CGFloat = 3
    var color: Color = .primary

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animating)) { context in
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
                StyleChip(chrome: chrome, dark: false)
                Spacer()
                if phase == .recording, chrome.target != nil {
                    TargetBadge(chrome: chrome, dark: false)
                } else {
                    Text(chrome.polishing ? "Polishing" : phase.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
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
    static let textRow: CGFloat = 82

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
            if hasText || (chrome.expanded && chrome.polishing) {
                VStack(alignment: .leading, spacing: 5) {
                    StyleChip(chrome: chrome)
                    if hasText {
                        LiveTextLine(text: chrome.liveText, color: .white.opacity(0.85), size: 11, width: textWidth)
                    }
                }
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
                TargetBadge(chrome: chrome, compact: true)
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
    @Environment(\.overlayAnimating) private var animating
    @State private var on = false

    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: 8, height: 8)
            .scaleEffect(on ? 1 : 0.7)
            .opacity(on ? 1 : 0.6)
            .onAppear {
                guard animating else { on = true; return }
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
            if phase == .recording { TargetBadge(chrome: chrome, compact: true) }
            StyleChip(chrome: chrome)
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

/// A topographic wireframe: a block of terrain made of thin teal ridge lines on a near-black slab.
/// The front row is the voice right now (columns = frequency bands); older rows recede into the distance.
struct TerrainOverlay: View {
    let history: LevelHistory
    let phase: OverlayPhase
    var chrome = OverlayChrome()

    static let background = Color(red: 0.043, green: 0.059, blue: 0.071)
    static let mint = Color(red: 0.37, green: 0.83, blue: 0.70)

    var body: some View {
        let hasText = !chrome.liveText.isEmpty
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                if phase == .recording {
                    PulsingDot()
                } else {
                    Image(systemName: fromWatchSymbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Self.mint)
                        .symbolEffect(.pulse)
                }
                Text((chrome.polishing ? "Polishing" : phase.title).uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(Self.mint.opacity(0.75))
                Spacer()
                if phase == .recording { TargetBadge(chrome: chrome) }
                StyleChip(chrome: chrome)
                if chrome.locked, phase == .recording {
                    Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Self.mint.opacity(0.85))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            TerrainCanvas(history: history, phase: phase)
                .frame(width: 400, height: 196)
            if hasText {
                LiveTextLine(text: chrome.liveText, color: .white.opacity(0.9), size: 12, width: 368)
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hasText)
        .frame(width: 400)
        .background(shape.fill(Self.background))
        .overlay(shape.strokeBorder(Self.mint.opacity(0.28), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
        .padding(20)
    }

    private var fromWatchSymbol: String {
        if case .transcribing(let fromWatch) = phase, fromWatch { return "applewatch" }
        return "text.bubble"
    }
}

/// Draws the terrain back to front: each row fills the area under its ridge with the background colour
/// (so nearer rows hide the ones behind), then strokes the ridge.
private struct TerrainCanvas: View {
    let history: LevelHistory
    let phase: OverlayPhase
    @Environment(\.overlayAnimating) private var animating

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animating)) { context in
            Canvas { canvas, size in
                draw(canvas: &canvas, size: size, time: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func draw(canvas: inout GraphicsContext, size: CGSize, time t: Double) {
        let rows = LevelHistory.terrainRows, cols = LevelHistory.terrainCols
        let terrain = history.terrain
        let transcribing = phase.isTranscribing
        let mint = TerrainOverlay.mint
        let bg = TerrainOverlay.background

        let skew: CGFloat = 1.3, dy: CGFloat = 2.1, thickness: CGFloat = 8, maxHeight: CGFloat = 104
        let left: CGFloat = 20
        let frontWidth = size.width - left * 2 - CGFloat(rows) * skew
        let dx = frontWidth / CGFloat(cols - 1)
        let yFront = size.height - thickness - 6
        let depthShift = CGFloat(rows) * skew, depthRise = CGFloat(rows) * dy

        // The slab: top outline, front face and right face.
        var slab = Path()
        let fl = CGPoint(x: left, y: yFront), fr = CGPoint(x: left + frontWidth, y: yFront)
        let br = CGPoint(x: fr.x + depthShift, y: yFront - depthRise), bl = CGPoint(x: fl.x + depthShift, y: yFront - depthRise)
        slab.move(to: fl); slab.addLine(to: fr); slab.addLine(to: br); slab.addLine(to: bl); slab.closeSubpath()
        slab.move(to: fl); slab.addLine(to: CGPoint(x: fl.x, y: fl.y + thickness))
        slab.addLine(to: CGPoint(x: fr.x, y: fr.y + thickness)); slab.addLine(to: CGPoint(x: br.x, y: br.y + thickness))
        slab.addLine(to: br)
        slab.move(to: fr); slab.addLine(to: CGPoint(x: fr.x, y: fr.y + thickness))
        canvas.stroke(slab, with: .color(mint.opacity(0.4)), style: StrokeStyle(lineWidth: 0.8, lineJoin: .round))

        // Rows scroll back smoothly between two row pushes.
        let f = CGFloat(min(max((t - history.lastRowTime) / LevelHistory.rowInterval, 0), 1))
        let scan = transcribing ? CGFloat((t * 0.55).truncatingRemainder(dividingBy: 1.4)) * CGFloat(cols) / 1.0 - 4 : -100

        var points = [CGPoint](repeating: .zero, count: cols)
        for r in stride(from: rows - 1, through: 0, by: -1) {
            let d = CGFloat(r) + f
            let perspective = 1 - 0.011 * d
            let base = yFront - d * dy
            let x0 = left + d * skew
            var ridge = Path()
            var fill = Path()
            for c in 0..<cols {
                var h = CGFloat(terrain[r * cols + c]) * maxHeight * perspective
                if transcribing { h *= 1 + 0.07 * CGFloat(sin(t * 2.2 + Double(c) * 0.5 - Double(d) * 0.3)) }
                let p = CGPoint(x: x0 + CGFloat(c) * dx, y: base - h)
                if c == 0 { ridge.move(to: p); fill.move(to: CGPoint(x: p.x, y: base)); fill.addLine(to: p) }
                else { ridge.addLine(to: p); fill.addLine(to: p) }
                points[c] = p
            }
            fill.addLine(to: CGPoint(x: x0 + CGFloat(cols - 1) * dx, y: base))
            fill.closeSubpath()
            canvas.fill(fill, with: .color(bg))
            let near = 1 - CGFloat(r) / CGFloat(rows)
            if r < 14 {
                canvas.stroke(ridge, with: .color(mint.opacity(0.10 * Double(near))), style: StrokeStyle(lineWidth: 3.2, lineJoin: .round))
            }
            canvas.stroke(ridge, with: .color(mint.opacity(0.28 + 0.67 * Double(near))), style: StrokeStyle(lineWidth: 0.9, lineJoin: .round))
            if transcribing {
                // A soft bright band sweeping across the frozen terrain.
                for c in 0..<(cols - 1) {
                    let weight = 1 - abs(CGFloat(c) + 0.5 - scan) / 4
                    guard weight > 0.05 else { continue }
                    var seg = Path()
                    seg.move(to: points[c]); seg.addLine(to: points[c + 1])
                    canvas.stroke(seg, with: .color(Color(red: 0.8, green: 1, blue: 0.93).opacity(Double(weight) * 0.9 * (0.4 + 0.6 * Double(near)))),
                                  style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                }
            }
        }
    }
}

/// Small static previews for the Settings picker.
struct OverlayStylePreview: View {
    let style: OverlayStyle
    @State private var history: LevelHistory = {
        let h = LevelHistory()
        for i in 0..<48 { h.push(rms: Float(0.02 + 0.12 * abs(sin(Double(i) * 0.5)))) }
        for r in 0..<LevelHistory.terrainRows { h.pushRow(LevelHistory.demoBands(time: Double(LevelHistory.terrainRows - r) * 0.1)) }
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
            case .terrain:
                TerrainOverlay(history: history, phase: .recording)
                    .scaleEffect(0.3)
            case .none:
                Image(systemName: "eye.slash").font(.title2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 150, height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        // Static picture: no redraw loops, and clicks go to the tile (not the chip inside the preview).
        .environment(\.overlayAnimating, false)
        .allowsHitTesting(false)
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
    private var dark: Bool { style == .capsule || style == .notch || style == .terrain }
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
