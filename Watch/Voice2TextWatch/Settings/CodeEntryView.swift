import SwiftUI
import WatchKit

/// 6-digit number pad (watchOS has no numeric keyboard for TextField).
/// Keys stretch to fill the screen, so it fits a 40 mm watch too.
struct CodeEntryView: View {
    @Binding var code: String
    @Environment(\.dismiss) private var dismiss

    private let rows: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["⌫", "0", "✓"]]

    var body: some View {
        VStack(spacing: 3) {
            Text(display)
                .font(.headline.monospacedDigit())
                .accessibilityLabel(code.isEmpty ? "No digits" : code.map(String.init).joined(separator: " "))
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(row, id: \.self) { key in
                        keyButton(key)
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Code")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func keyButton(_ key: String) -> some View {
        let disabled = key == "✓" && code.count != 6
        return Button {
            press(key)
        } label: {
            Text(key)
                .font(.title3.monospacedDigit())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(key == "✓" ? Color.green.opacity(disabled ? 0.2 : 0.6) : Color.white.opacity(0.15))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(key == "⌫" ? "Delete" : key == "✓" ? "Done" : key)
    }

    private var display: String {
        let typed = Array(code)
        return (0..<6).map { $0 < typed.count ? String(typed[$0]) : "–" }.joined(separator: " ")
    }

    private func press(_ key: String) {
        switch key {
        case "⌫":
            if !code.isEmpty { code.removeLast() }
        case "✓":
            dismiss()
        default:
            if code.count < 6 { code += key }
            if code.count == 6 { WKInterfaceDevice.current().play(.click) }
        }
    }
}
