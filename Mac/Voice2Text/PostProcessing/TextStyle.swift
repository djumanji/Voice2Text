import Foundation

/// How a transcript is rewritten before it's pasted.
nonisolated enum TextStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case asIs, clean, concise, bullets, formal, friendly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .asIs: "As is"
        case .clean: "Clean"
        case .concise: "Concise"
        case .bullets: "Bullets"
        case .formal: "Formal"
        case .friendly: "Friendly"
        }
    }

    var symbol: String {
        switch self {
        case .asIs: "text.quote"
        case .clean: "sparkles"
        case .concise: "arrow.down.right.and.arrow.up.left"
        case .bullets: "list.bullet"
        case .formal: "briefcase"
        case .friendly: "face.smiling"
        }
    }

    var summary: String {
        switch self {
        case .asIs: "Exactly what you said."
        case .clean: "Fixes punctuation and removes ums, false starts and repeats. Keeps your words."
        case .concise: "Shorter and to the point, same meaning."
        case .bullets: "Turns what you said into a bullet list."
        case .formal: "Professional tone, same meaning."
        case .friendly: "Warm, casual tone, same meaning."
        }
    }

    /// What to ask the model to do (nil for As is: no rewriting).
    var task: String? {
        guard let specific = specificTask else { return nil }
        guard self != .clean else { return specific }
        return specific + " Also remove filler words (um, uh, like, you know), false starts and repetitions. Don't add openers or interjections that weren't said (e.g. \"Alright\", \"Hey\", \"So\")."
    }

    private var specificTask: String? {
        switch self {
        case .asIs: nil
        case .clean: "Clean up the transcript: fix punctuation, capitalisation and obvious transcription slips; remove filler words (um, uh, like, you know), false starts and accidental repetitions. Keep the speaker's own words and phrasing otherwise. Do not summarise, shorten or change the tone."
        case .concise: "Make the text concise: say the same thing in fewer words. Keep every fact, name, number, date and request. Do not add anything."
        case .bullets: "Turn the text into a short bullet list, one point per line starting with \"• \". Keep every fact, name, number, date and request. No title, no intro line."
        case .formal: "Rewrite the text in a clear, professional tone. Keep the meaning, the speaker's perspective (I / we) and every fact, name, number, date and request."
        case .friendly: "Rewrite the text in a warm, friendly, casual tone. Keep the meaning, the speaker's perspective (I / we) and every fact, name, number, date and request."
        }
    }

    /// Allowed output length relative to the input (in characters), to catch runaway or truncated rewrites.
    var lengthRange: ClosedRange<Double> {
        switch self {
        case .asIs: 1...1
        case .clean: 0.5...1.25
        case .concise: 0.15...1.1
        case .bullets: 0.4...1.6
        case .formal, .friendly: 0.5...1.9
        }
    }
}
