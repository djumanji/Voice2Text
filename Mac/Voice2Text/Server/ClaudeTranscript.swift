import Foundation

/// Reads Claude Code's JSONL transcripts (~/.claude/projects/<dir>/<session>.jsonl).
nonisolated enum ClaudeTranscript {
    struct Reply: Equatable {
        var text: String
        /// The id of the last assistant line, to recognise a repeated hook call.
        var sourceId: String?
    }

    /// The text blocks of the assistant lines after the last `user` line (a prompt or a tool result),
    /// ignoring tool calls, thinking and sub-agent (sidechain) lines. nil if there's no text.
    static func lastReply(inJSONL data: Data) -> Reply? {
        var pending: [String] = []
        var lastId: String?
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = object["type"] as? String else { continue }
            if object["isSidechain"] as? Bool == true { continue }
            switch type {
            case "user":
                pending = []
                lastId = nil
            case "assistant":
                guard let message = object["message"] as? [String: Any] else { continue }
                var texts: [String] = []
                if let content = message["content"] as? [[String: Any]] {
                    for block in content where block["type"] as? String == "text" {
                        if let t = block["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            texts.append(t)
                        }
                    }
                } else if let t = message["content"] as? String, !t.isEmpty {
                    texts.append(t)
                }
                if !texts.isEmpty {
                    pending.append(contentsOf: texts)
                    lastId = (object["uuid"] as? String) ?? (message["id"] as? String)
                }
            default:
                continue
            }
        }
        let text = pending.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : Reply(text: text, sourceId: lastId)
    }

    /// Reads the end of the file (transcripts can be tens of MB), growing the window until a user line is in it.
    static func lastReply(atPath path: String) -> Reply? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        var window: UInt64 = 1 << 20
        while true {
            let start = size > window ? size - window : 0
            guard (try? handle.seek(toOffset: start)) != nil, var data = try? handle.readToEnd() else { return nil }
            if start > 0, let newline = data.firstIndex(of: UInt8(ascii: "\n")) {
                data = Data(data.suffix(from: data.index(after: newline))) // drop the partial first line
            }
            let reply = lastReply(inJSONL: data)
            if start == 0 || window >= (64 << 20) || (reply != nil && data.range(of: Data("\"type\":\"user\"".utf8)) != nil) {
                return reply
            }
            window *= 4
        }
    }

    /// Only `.jsonl` files under the allowed root (default ~/.claude/projects) may be read.
    static func isAllowed(path: String, root: URL = defaultRoot) -> Bool {
        guard path.hasSuffix(".jsonl") else { return false }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        return resolved.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }

    static var defaultRoot: URL { URL.homeDirectory.appending(path: ".claude/projects") }
}
