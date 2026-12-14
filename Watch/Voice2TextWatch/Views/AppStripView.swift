import SwiftUI
import WatchKit
import UIKit

extension EnvironmentValues {
    /// Mac app icons by bundle id (from `TargetsModel`).
    @Entry var appIcons: [String: UIImage] = [:]
}

/// The app's real icon (fetched from the Mac), or a coloured monogram until it arrives.
struct MonogramView: View {
    let choice: TargetChoice
    var size: CGFloat = 30
    @Environment(\.appIcons) private var icons

    var body: some View {
        if case .app(let app) = choice, let icon = icons[app.bundleId] {
            Image(uiImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            monogram
        }
    }

    private var monogram: some View {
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
    /// Smaller version for the recording screen (no dots, no clock offset).
    var compact = false

    @State private var crown = 0.0
    /// Follows the finger while swiping; springs back as the selection changes.
    @GestureState private var drag: CGFloat = 0
    /// +1 when moving to the next app, -1 to the previous: which way the names slide.
    @State private var direction = 1

    private var count: Int { items.count }
    private func item(offset: Int) -> TargetChoice {
        items[AppStrip.wrapped(index, by: offset, count: count)]
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                neighbour(offset: -1)
                ZStack {
                    center
                        .id(AppStrip.title(item(offset: 0)) + "\(index)")
                        .transition(.asymmetric(
                            insertion: .move(edge: direction > 0 ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: direction > 0 ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity)
                .clipped()
                .offset(x: drag * 0.5)
                neighbour(offset: 1)
            }
            if !compact { dots }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    state = max(-40, min(40, value.translation.width))
                }
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height),
                          abs(value.translation.width) > 18 else { return }
                    move(value.translation.width < 0 ? 1 : -1)
                }
        )
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: drag)
        .focusable()
        .digitalCrownRotation(
            $crown, from: 0, through: Double(max(count - 1, 1)), by: 1,
            sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true
        )
        .onChange(of: crown) { _, value in
            let i = min(max(Int(value.rounded()), 0), count - 1)
            if i != index {
                direction = i > index ? 1 : -1
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { index = i }
            }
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

    private var center: some View {
        VStack(spacing: compact ? 1 : 2) {
            MonogramView(choice: item(offset: 0), size: compact ? 24 : 32)
            Text(AppStrip.title(item(offset: 0)))
                .font(compact ? .footnote.weight(.semibold) : .headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func move(_ delta: Int) {
        guard count > 1 else { return }
        direction = delta
        WKInterfaceDevice.current().play(.click)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
            index = AppStrip.wrapped(index, by: delta, count: count)
        }
    }

    @ViewBuilder private func neighbour(offset: Int) -> some View {
        if count > 1 {
            Button { move(offset) } label: {
                MonogramView(choice: item(offset: offset), size: compact ? 18 : 22)
                    .opacity(0.45)
                    .frame(width: 34, height: compact ? 30 : 40)
                    .contentShape(Rectangle())
                    .offset(y: compact ? 0 : 16) // clear of the clock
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
