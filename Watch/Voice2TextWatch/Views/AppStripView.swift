import SwiftUI

/// Coloured monogram circle standing in for an app icon (the API has no icons).
struct MonogramView: View {
    let choice: TargetChoice
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            switch choice {
            case .frontmost:
                Circle().fill(Color.gray.opacity(0.45))
                Image(systemName: "macwindow")
                    .font(.system(size: size * 0.46, weight: .semibold))
            case .app(let app):
                Circle().fill(Color(hue: AppStrip.hue(forBundleId: app.bundleId), saturation: 0.55, brightness: 0.78))
                Text(AppStrip.monogram(choice))
                    .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Swipe left/right or turn the Digital Crown to pick the Mac app that receives the text.
struct AppStripView: View {
    let items: [TargetChoice]
    @Binding var index: Int

    @State private var crown = 0.0

    private var count: Int { items.count }
    private func item(offset: Int) -> TargetChoice {
        items[AppStrip.wrapped(index, by: offset, count: count)]
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                neighbour(offset: -1)
                VStack(spacing: 2) {
                    MonogramView(choice: item(offset: 0), size: 30)
                    Text(AppStrip.title(item(offset: 0)))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity)
                neighbour(offset: 1)
            }
            dots
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 14).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                move(value.translation.width < 0 ? 1 : -1)
            }
        )
        .focusable()
        .digitalCrownRotation(
            $crown, from: 0, through: Double(max(count - 1, 1)), by: 1,
            sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true
        )
        .onChange(of: crown) { _, value in
            let i = min(max(Int(value.rounded()), 0), count - 1)
            if i != index { index = i }
        }
        .onChange(of: index) { _, value in
            if Int(crown.rounded()) != value { crown = Double(value) }
        }
        .onAppear { crown = Double(index) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Send to \(AppStrip.title(item(offset: 0)))")
        .accessibilityHint("Swipe to change app")
        .accessibilityAdjustableAction { direction in
            move(direction == .increment ? 1 : -1)
        }
    }

    private func move(_ delta: Int) {
        guard count > 1 else { return }
        withAnimation(.snappy(duration: 0.2)) {
            index = AppStrip.wrapped(index, by: delta, count: count)
        }
    }

    @ViewBuilder private func neighbour(offset: Int) -> some View {
        if count > 1 {
            Button { move(offset) } label: {
                MonogramView(choice: item(offset: offset), size: 22)
                    .opacity(0.4)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
                    .offset(y: 16) // clear of the clock
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: 34, height: 40)
        }
    }

    /// Page dots (only when there are few enough to fit).
    @ViewBuilder private var dots: some View {
        if count > 1 && count <= 9 {
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(i == index ? Color.white : Color.white.opacity(0.3))
                        .frame(width: 4, height: 4)
                }
            }
            .accessibilityHidden(true)
        } else {
            Color.clear.frame(height: 4)
        }
    }
}
