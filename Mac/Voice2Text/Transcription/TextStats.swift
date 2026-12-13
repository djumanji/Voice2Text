import Foundation

/// Word counting and speaking speed, as defined in docs/API.md:
/// words = the transcript split on whitespace, dropping tokens with no letters/digits;
/// wpm = words / (durationSec / 60).
nonisolated enum TextStats {
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace)
            .filter { token in token.contains { $0.isLetter || $0.isNumber } }
            .count
    }

    static func wpm(words: Int, durationSec: Double) -> Double {
        guard durationSec > 0 else { return 0 }
        return Double(words) / (durationSec / 60)
    }

    static func rounded(_ value: Double, places: Int = 1) -> Double {
        let factor = pow(10, Double(places))
        return (value * factor).rounded() / factor
    }
}
