import Foundation

/// Turns Claude's Markdown into plain text for the watch (display) and for speech.
nonisolated enum ReplyFormatter {
    static let textLimit = 2_000
    static let speechLimit = 1_000

    struct Output: Equatable {
        var text: String
        var speech: String
    }

    static func format(_ markdown: String) -> Output {
        Output(text: cap(clean(markdown, forSpeech: false), textLimit),
               speech: cap(clean(markdown, forSpeech: true), speechLimit))
    }

    /// "Claude" plus the project folder name from `cwd`.
    static func title(cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "Claude" }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty || name == "/" ? "Claude" : "Claude · \(name)"
    }

    static func cap(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func clean(_ markdown: String, forSpeech: Bool) -> String {
        var out: [String] = []
        var inFence = false
        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if !inFence, !forSpeech { out.append("[code]") }
                inFence.toggle()
                continue
            }
            if inFence { continue }

            var line = trimmed
            if line.isEmpty { out.append(""); continue }
            if matches(line, #"^([-*_])(\s*\1){2,}$"#) { continue }                          // horizontal rule
            if line.contains("-"), matches(line, #"^\|?[\s:|-]+\|[\s:|-]*$"#) { continue }   // table separator
            line = replace(line, #"^#{1,6}\s+"#, "")
            line = replace(line, #"^>\s?"#, "")
            if line.hasPrefix("|") || line.contains(" | ") {
                let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                line = cells.joined(separator: ", ")
            }
            if matches(line, #"^[-*+]\s+"#) {
                line = replace(line, #"^[-*+]\s+(\[[ xX]\]\s+)?"#, forSpeech ? "" : "• ")
            }
            line = inline(line)
            if forSpeech { line = replace(line, #"https?://\S+"#, "link") }
            out.append(line)
        }
        // Collapse runs of blank lines and drop leading / trailing ones.
        var result: [String] = []
        for line in out {
            if line.isEmpty, result.last?.isEmpty ?? true { continue }
            result.append(line)
        }
        while result.last?.isEmpty == true { result.removeLast() }
        return result.joined(separator: "\n")
    }

    private static func inline(_ input: String) -> String {
        var s = input
        s = replace(s, #"!\[([^\]]*)\]\([^)]*\)"#, "$1")                          // images → alt
        s = replace(s, #"\[([^\]]+)\]\([^)]*\)"#, "$1")                           // links → text
        s = replace(s, #"`+([^`]*)`+"#, "$1")                                     // inline code
        s = replace(s, #"(\*\*|__)(.+?)\1"#, "$2")                                // bold
        s = replace(s, #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, "$1")       // *italic*
        s = replace(s, #"(?<![\w_])_(?!\s)(.+?)(?<!\s)_(?![\w_])"#, "$1")         // _italic_
        s = replace(s, #"~~(.+?)~~"#, "$1")                                       // strikethrough
        return s
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}
