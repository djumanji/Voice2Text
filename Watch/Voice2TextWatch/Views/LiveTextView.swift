import SwiftUI

/// Live transcript while recording. Newest words stay at the bottom; the Digital Crown scrolls back.
struct LiveTextView: View {
    let text: String
    let isStreaming: Bool

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Listening…" : text)
                .font(.body)
                .foregroundStyle(text.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .accessibilityLabel(text.isEmpty ? "Listening" : text)
    }
}
