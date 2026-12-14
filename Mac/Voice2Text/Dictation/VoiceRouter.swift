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
    }

    static let defaultAliases: [Alias] = [
        Alias(phrase: "messages", appName: "Messages"),
        Alias(phrase: "message", appName: "Messages"),
        Alias(phrase: "text", appName: "Messages"),
        Alias(phrase: "imessage", appName: "Messages"),
        Alias(phrase: "chat", appName: "Slack"),
        Alias(phrase: "mail", appName: "Mail"),
        Alias(phrase: "email", appName: "Mail"),
        Alias(phrase: "note", appName: "Notes"),
        Alias(phrase: "code", appName: "Visual Studio Code"),
        Alias(phrase: "browser", appName: "Safari"),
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

    static func route(_ text: String, apps: [App], aliases: [Alias]) -> Match? {
        // phrase → app. Direct names win over aliases for the same phrase.
        var table: [(words: [String], app: App)] = []
        func add(_ phrase: String, _ app: App) {
            let words = fold(phrase).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            guard !words.isEmpty, words.count <= maxWords else { return }
            table.append((words, app))
        }
        for app in apps { for p in phrases(for: app.name) { add(p, app) } }
        for alias in aliases {
            let target = fold(alias.appName)
            if let app = apps.first(where: { fold($0.name) == target || $0.bundleId.lowercased() == target }) {
                add(alias.phrase, app)
            }
        }
        // Longest phrase first; stable, so direct names precede aliases on ties.
        let ordered = table.enumerated().sorted {
            $0.element.words.count != $1.element.words.count
                ? $0.element.words.count > $1.element.words.count : $0.offset < $1.offset
        }.map(\.element)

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
                guard var i = consume(chars, start, words: entry.words) else { continue }
                i = skipSpace(chars, i)
                if i < chars.count, separators.contains(chars[i]) {
                    i += 1
                } else if let after = consumeWord(chars, i, "colon") {
                    i = after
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
