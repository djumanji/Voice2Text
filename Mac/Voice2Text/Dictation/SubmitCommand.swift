import Foundation

/// "…, press enter" at the end of a dictation: strip it and press Return after pasting (sends a chat
/// message, submits a Claude Code prompt). Explicit phrases only, so normal sentences ending in "send" don't trigger it.
nonisolated enum SubmitCommand {
    private static let pattern = try! NSRegularExpression(
        pattern: "[\\s,;—–-]*\\b(?:and\\s+)?(?:press|hit|push)\\s+(?:the\\s+)?(?:enter|return)(?:\\s+key)?\\b|[\\s,;—–-]*\\band\\s+submit(?:\\s+it)?\\b|[\\s,;—–-]*\\bsubmit\\s+it\\b",
        options: [.caseInsensitive])

    /// The text without a trailing submit phrase, and whether one was there.
    static func extract(_ text: String) -> (text: String, pressEnter: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = trimmed as NSString
        // Only a phrase at the very end (allowing final punctuation) counts.
        for match in pattern.matches(in: trimmed, range: NSRange(location: 0, length: ns.length)).reversed() {
            let after = ns.substring(from: match.range.location + match.range.length)
            guard after.trimmingCharacters(in: CharacterSet(charactersIn: ".!? ")).isEmpty else { continue }
            var rest = ns.substring(to: match.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
            // Keep sentence-ending punctuation the speaker had before the command.
            if let last = rest.last, ",;—–-".contains(last) { rest.removeLast() }
            rest = rest.trimmingCharacters(in: .whitespaces)
            // Nothing left to send: treat it as ordinary text.
            guard !rest.isEmpty else { return (text, false) }
            return (rest, true)
        }
        return (text, false)
    }
}
