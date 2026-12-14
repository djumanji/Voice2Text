import Foundation

/// One Claude Code reply, as served by `GET /v1/replies`.
nonisolated struct ReplyItem: Codable, Sendable, Equatable {
    var id: String
    var createdAt: Date
    var title: String
    var text: String
    var speech: String

    enum CodingKeys: String, CodingKey { case id, createdAt, title, text, speech }

    init(id: String = UUID().uuidString, createdAt: Date = Date(), title: String, text: String, speech: String) {
        self.id = id
        self.createdAt = createdAt
        self.title = title
        self.text = text
        self.speech = speech
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(ReplyStore.iso(createdAt), forKey: .createdAt)
        try c.encode(title, forKey: .title)
        try c.encode(text, forKey: .text)
        try c.encode(speech, forKey: .speech)
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let raw = try c.decode(String.self, forKey: .createdAt)
        createdAt = ISO8601DateFormatter().date(from: raw) ?? Date()
        title = try c.decode(String.self, forKey: .title)
        text = try c.decode(String.self, forKey: .text)
        speech = try c.decode(String.self, forKey: .speech)
    }
}

nonisolated struct RepliesResponse: Codable, Sendable, Equatable {
    var replies: [ReplyItem]
}

/// The last 20 replies, in memory only, with a long-poll for new ones.
final class ReplyStore {
    static let capacity = 20

    private(set) var items: [(seq: Int, reply: ReplyItem)] = []
    private var nextSeq = 1

    nonisolated static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    var latestSeq: Int { nextSeq - 1 }

    func add(_ reply: ReplyItem) {
        items.append((nextSeq, reply))
        nextSeq += 1
        if items.count > Self.capacity { items.removeFirst(items.count - Self.capacity) }
    }

    /// Replies after `since`: an unknown id (e.g. evicted) returns everything stored.
    func replies(after seq: Int) -> [ReplyItem] {
        items.filter { $0.seq > seq }.map(\.reply)
    }

    /// The position a `since` id stands for. Empty / nil means "from now on" (the current newest).
    func baseline(since: String?) -> Int {
        guard let since, !since.isEmpty else { return latestSeq }
        return items.first(where: { $0.reply.id == since })?.seq ?? 0
    }

    /// Returns as soon as there's a reply newer than `since`, or after `wait` seconds with an empty list.
    func wait(since: String?, wait: TimeInterval) async -> [ReplyItem] {
        let baseline = baseline(since: since)
        let deadline = Date().addingTimeInterval(max(0, wait))
        while true {
            let found = replies(after: baseline)
            if !found.isEmpty || Date() >= deadline || Task.isCancelled { return found }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
