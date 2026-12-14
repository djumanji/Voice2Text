import SwiftUI

/// What the morphing indicator shows after you stop recording.
enum OutcomeStage: Equatable {
    case working
    case success
    case saved
    case warning
}

/// Draws a check mark with a stroke that grows from 0 to 1.
struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.54))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.43, y: rect.minY + rect.height * 0.74))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.78, y: rect.minY + rect.height * 0.30))
        return p
    }
}

/// One indicator that morphs: rings contract into a spinner, the spinner becomes a check or a warning.
struct OutcomeIndicator: View {
    let stage: OutcomeStage
    var size: CGFloat = 84

    @State private var contracted = false

    private var tint: Color {
        switch stage {
        case .working: return .red
        case .success: return .green
        case .saved: return .orange
        case .warning: return .yellow
        }
    }

    var body: some View {
        ZStack {
            // Rings from the listening screen, contracting into the indicator.
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .strokeBorder(Color.red.opacity(0.4 - 0.1 * Double(i)), lineWidth: 2)
                    .frame(width: size, height: size)
                    .scaleEffect(contracted ? 0.9 : 1.5 + 0.35 * CGFloat(i))
                    .opacity(contracted ? 0 : 1)
            }

            // Soft track.
            Circle()
                .stroke(tint.opacity(0.22), lineWidth: 6)
                .frame(width: size * 0.78, height: size * 0.78)

            // Rotating arc while the Mac works.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: stage != .working)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: size * 0.78, height: size * 0.78)
                    .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
            }
            .opacity(stage == .working ? 1 : 0)
            .scaleEffect(stage == .working ? 1 : 0.6)

            // Pulsing core while working.
            if stage == .working {
                PulsingDot(size: size * 0.26)
            }

            // Filled badge for the end states.
            Circle()
                .fill(tint)
                .frame(width: size * 0.78, height: size * 0.78)
                .scaleEffect(stage == .working ? 0.3 : 1)
                .opacity(stage == .working ? 0 : 1)

            glyph
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.45, dampingFraction: 0.62), value: stage)
        .onAppear {
            withAnimation(.easeOut(duration: 0.55)) { contracted = true }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        let s = size * 0.78
        switch stage {
        case .success:
            CheckShape()
                .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .frame(width: s, height: s)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        case .saved:
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: s * 0.42, weight: .bold))
                .foregroundStyle(.white)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        case .warning:
            Image(systemName: "exclamationmark")
                .font(.system(size: s * 0.55, weight: .heavy))
                .foregroundStyle(.black.opacity(0.8))
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        case .working:
            EmptyView()
        }
    }
}

private struct PulsingDot: View {
    let size: CGFloat
    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: size, height: size)
            .phaseAnimator([0.7, 1.0]) { content, scale in
                content.scaleEffect(scale).opacity(0.6 + 0.4 * (scale - 0.7) / 0.3)
            } animation: { _ in .easeInOut(duration: 0.6) }
    }
}

/// The whole after-stop screen: indicator, one short line, optional buttons.
struct OutcomeView<Buttons: View>: View {
    let stage: OutcomeStage
    let title: String?
    let caption: String?
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            OutcomeIndicator(stage: stage, size: stage == .warning ? 52 : 84)
            if let title {
                Text(title)
                    .font(.title3.weight(.bold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.75)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if let caption {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(stage == .warning ? 4 : 1)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttons()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: stage)
        .animation(.easeInOut(duration: 0.2), value: title)
    }
}
