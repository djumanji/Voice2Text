import SwiftUI

/// Full-screen listening animation: rings that breathe and swell with the voice level.
struct ListeningRings: View {
    let level: Float

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let base = min(geo.size.width, geo.size.height)
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        let breathe = 0.04 * sin(t * 2.0 - Double(i) * 0.9)
                        let swell = Double(level) * (0.18 + 0.1 * Double(i))
                        let scale = 0.42 + 0.17 * Double(i) + breathe + swell
                        Circle()
                            .strokeBorder(Color.red.opacity(0.55 - 0.11 * Double(i)), lineWidth: 2.5)
                            .background(Circle().fill(Color.red.opacity(i == 0 ? 0.18 : 0.04)))
                            .frame(width: base * scale, height: base * scale)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .animation(.linear(duration: 0.1), value: level)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Recording: rings with the stop button exactly in their centre, timer on top, and a compact app strip
/// at the bottom so the target can still be changed (it's read when you stop). Tap anywhere to send; X cancels.
struct RecordingView: View {
    let dictation: DictationController
    let items: [TargetChoice]
    @Binding var index: Int

    var body: some View {
        ZStack {
            // Rings and stop button share one full-screen frame, so they're concentric.
            ListeningRings(level: dictation.recorder.level)
            ZStack {
                Circle().fill(Color.red)
                Image(systemName: "stop.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 58, height: 58)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { dictation.stopAndSend() }
        .overlay(alignment: .top) {
            Text(RecordingMath.elapsedString(dictation.recorder.elapsed))
                .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
                .padding(.top, 2)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            AppStripView(items: items, index: $index, compact: true)
                .frame(height: 44)
                .padding(.bottom, 2)
        }
        .overlay(alignment: .topLeading) {
            Button(role: .destructive) {
                dictation.cancelRecording()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.2)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel recording")
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Stop and send") { dictation.stopAndSend() }
    }
}
