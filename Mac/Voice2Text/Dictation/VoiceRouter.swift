import Foundation

/// "Slack, running late" → paste "Running late" into Slack. Pure text logic (WATCH_SPEC §2).
nonisolated enum VoiceRouter {
    struct App: Equatable, Sendable {
        var bundleId: String
        var name: String
        var isRunning: Bool
    }

    struct Match: Equatable, Sendable {
        var app: App
        /// The transcript without the app-name prefix, first letter capitalised.
        var text: String
    }

    /// An alias the user can edit in Settings: saying `phrase` means the app called `appName`.
    struct Alias: Codable, Equatable, Sendable, Identifiable, Hashable {
        var id = UUID()
        var phrase: String
        var appName: String
        /// The chosen app. Older aliases (typed names) don't have one and match by `appName`.
        var bundleId: String?
    }

    static let defaultAliases: [Alias] = [
        Alias(phrase: "messages", appName: "Messages", bundleId: "com.apple.MobileSMS"),
        Alias(phrase: "message", appName: "Messages", bundleId: "com.apple.MobileSMS"),
        Alias(phrase: "text", appName: "Messages", bundleId: "com.apple.MobileSMS"),
        Alias(phrase: "imessage", appName: "Messages", bundleId: "com.apple.MobileSMS"),
        Alias(phrase: "chat", appName: "Slack", bundleId: "com.tinyspeck.slackmacgap"),
        Alias(phrase: "mail", appName: "Mail", bundleId: "com.apple.mail"),
        Alias(phrase: "email", appName: "Mail", bundleId: "com.apple.mail"),
        Alias(phrase: "note", appName: "Notes", bundleId: "com.apple.Notes"),
        Alias(phrase: "code", appName: "Visual Studio Code", bundleId: "com.microsoft.VSCode"),
        Alias(phrase: "browser", appName: "Safari", bundleId: "com.apple.Safari"),
    ]

    static let maxWords = 3
    private static let prepositions = ["to", "into", "in"]
    private static let separators: Set<Character> = [",", ":", ".", "—", "–", "-"]

    /// Names an app answers to: its name, and the name without a trailing "app".
    static func phrases(for name: String) -> [String] {
        var out = [name]
        let words = name.split(separator: " ")
        if words.count > 1, words.last?.lowercased() == "app" {
            out.append(words.dropLast().joined(separator: " "))
        }
        return out
    }

    /// Spoken commands: "Paste into Slack", "send it to Notes", "post in Slack as a comment" —
    /// at the start (followed by the text) or at the end (after it). An explicit verb is required at the end,
    /// so ordinary sentences like "see you in Slack" don't trigger it.
    private static let verbs = "(?:please\\s+)?(?:paste|send|post|put|write|type|drop|add)(?:\\s+(?:this|it|that))?"
    private static let suffix = "(?:\\s+as\\s+(?:a\\s+|an\\s+)?(?:comment|message|reply|note|dm|text|email))?(?:\\s+please)?"

    static func commandRoute(_ text: String, table: [(words: [String], app: App)]) -> Match? {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        for entry in table {
            let name = entry.words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "\\s+")
            // Trailing: "<text>. Paste into Slack."
            let tail = "^(.+?[.!?]?)[,;—–-]*\\s+\(verbs)\\s+(?:to|into|in|on)\\s+\(name)\(suffix)\\s*[.!?]*\\s*$"
            // Leading: "Paste into Slack: <text>" / "Send to Notes, <text>"
            let head = "^\\s*\(verbs)\\s+(?:to|into|in|on)\\s+\(name)\(suffix)\\s*(?:[,:.—–-]+|\\s+colon\\b)?\\s*(.+)$"
            for (pattern, group) in [(tail, 1), (head, 1)] {
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                      let m = regex.firstMatch(in: text, range: full) else { continue }
                var rest = ns.substring(with: m.range(at: group)).trimmingCharacters(in: .whitespacesAndNewlines)
                rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: ",;—–-").union(.whitespaces))
                guard !rest.isEmpty else { continue }
                return Match(app: entry.app, text: capitalizingFirst(rest))
            }
        }
        return nil
    }

    /// - Parameter installed: apps that aren't running. Only matched by explicit commands ("paste into Music"),
    ///   so a sentence that merely starts with an app's name doesn't launch it.
    static func route(_ text: String, apps: [App], aliases: [Alias], installed: [App] = []) -> Match? {
        let all = apps + installed.filter { app in !apps.contains { $0.bundleId == app.bundleId } }
        if let command = commandRoute(text, table: phraseTable(apps: all, aliases: aliases)) { return command }
        let ordered = phraseTable(apps: apps, aliases: aliases)
        return prefixRoute(text, ordered: ordered)
    }

    /// phrase → app, longest phrase first. Direct names win over aliases for the same phrase.
    private static func phraseTable(apps: [App], aliases: [Alias]) -> [(words: [String], app: App)] {
        var table: [(words: [String], app: App)] = []
        func add(_ phrase: String, _ app: App) {
            let words = fold(phrase).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            guard !words.isEmpty, words.count <= maxWords else { return }
            table.append((words, app))
        }
        for app in apps { for p in phrases(for: app.name) { add(p, app) } }
        for alias in aliases {
            let app: App?
            if let id = alias.bundleId {
                app = apps.first { $0.bundleId.caseInsensitiveCompare(id) == .orderedSame }
            } else {
                let target = fold(alias.appName)
                app = apps.first { fold($0.name) == target || $0.bundleId.lowercased() == target }
            }
            if let app { add(alias.phrase, app) }
        }
        // Longest phrase first; stable, so direct names precede aliases on ties.
        let ordered = table.enumerated().sorted {
            $0.element.words.count != $1.element.words.count
                ? $0.element.words.count > $1.element.words.count : $0.offset < $1.offset
        }.map(\.element)
        return ordered
    }

    private static func prefixRoute(_ text: String, ordered: [(words: [String], app: App)]) -> Match? {
        let chars = Array(text)
        var start = skipSpace(chars, 0)
        var starts = [start]
        for prep in prepositions {
            if let after = consumeWord(chars, start, prep) { starts.append(skipSpace(chars, after)) }
        }
        starts.reverse() // try after the preposition first
        for s in starts {
            start = s
            for entry in ordered {
                guard let end = consume(chars, start, words: entry.words) else { continue }
                var i = skipSpace(chars, end)
                if i < chars.count, separators.contains(chars[i]) {
                    i += 1
                } else if let after = consumeWord(chars, i, "colon") {
                    i = after
                } else if i > end, startsLikeAMessage(chars, from: i) {
                    // No comma (the model often drops it): "Slack running ten minutes late".
                } else {
                    continue
                }
                while i < chars.count, chars[i].isWhitespace || separators.contains(chars[i]) { i += 1 }
                let rest = String(chars[i...])
                guard !rest.isEmpty else { continue }
                return Match(app: entry.app, text: capitalizingFirst(rest))
            }
        }
        return nil
    }

    /// Words that make "<App> <word> …" an ordinary sentence about the app rather than an instruction:
    /// "Slack is down again", "Notes from the meeting were good".
    private static let sentenceWords: Set<String> = [
        "is", "are", "was", "were", "be", "been", "has", "have", "had", "does", "do", "did", "doesn't", "don't",
        "isn't", "wasn't", "aren't", "can", "can't", "could", "will", "won't", "would", "should", "might", "may",
        "from", "of", "for", "and", "or", "but", "with", "keeps", "kept", "just", "says", "said", "app", "apps",
        "s", "'s", "too", "also", "itself", "seems", "looks", "crashed", "crashes",
    ]

    /// After an app name with no punctuation: route only if what follows reads like the message
    /// (at least two words, not starting with a word that continues a sentence about the app).
    private static func startsLikeAMessage(_ c: [Character], from i: Int) -> Bool {
        let rest = String(c[i...])
        let words = rest.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 2, let first = words.first else { return false }
        let firstWord = fold(String(first)).trimmingCharacters(in: .punctuationCharacters)
        return !sentenceWords.contains(firstWord) && !firstWord.hasPrefix("'")
    }

    static func capitalizingFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func skipSpace(_ c: [Character], _ from: Int) -> Int {
        var i = from
        while i < c.count, c[i].isWhitespace { i += 1 }
        return i
    }

    /// If `word` is at `i` as a whole word, the index after it.
    private static func consumeWord(_ c: [Character], _ i: Int, _ word: String) -> Int? {
        consume(c, i, words: [word])
    }

    /// Matches `words` (folded) at `i`, separated by whitespace, ending at a word boundary.
    private static func consume(_ c: [Character], _ i: Int, words: [String]) -> Int? {
        var pos = i
        for (n, word) in words.enumerated() {
            if n > 0 {
                let before = pos
                pos = skipSpace(c, pos)
                if pos == before { return nil }
            }
            var j = pos
            while j < c.count, c[j].isLetter || c[j].isNumber { j += 1 }
            guard j > pos, fold(String(c[pos..<j])) == word else { return nil }
            pos = j
        }
        return pos
    }
}
