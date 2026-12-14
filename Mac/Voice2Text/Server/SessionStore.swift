import Foundation

/// A v2 streaming dictation session: the audio received so far.
nonisolated struct StreamSession: Sendable {
    let id: UUID
    var target: String?
    var nextSeq = 0
    var samples: [Float] = []
    var lastActivity: Date
    var partial = ""
    var finishing = false

    var audioSec: Double { Double(samples.count) / 16_000 }
}

nonisolated enum SessionError: Error, Equatable {
    case unknown
    case gap(expected: Int)

    var apiError: APIError {
        switch self {
        case .unknown:
            APIError(status: 404, code: "unknown_session", message: "Unknown or expired session.")
        case .gap(let expected):
            APIError(status: 409, code: "bad_request", message: "Missing chunk \(expected)")
        }
    }
}

/// Pure bookkeeping for the one active session (API.md v2). The clock is injectable for tests.
nonisolated struct SessionStore {
    static let idleTimeout: TimeInterval = 60

    enum Append: Equatable { case appended, duplicate }

    private(set) var session: StreamSession?
    private let clock: @Sendable () -> Date

    init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Starts a session, replacing any older one (whose id is returned so the caller can clean up).
    mutating func create(target: String?) -> (id: UUID, replaced: UUID?) {
        let replaced = session?.id
        let id = UUID()
        session = StreamSession(id: id, target: target, lastActivity: clock())
        return (id, replaced)
    }

    /// Drops the session if it was idle too long; returns its id.
    @discardableResult
    mutating func expireIfNeeded() -> UUID? {
        guard let s = session, clock().timeIntervalSince(s.lastActivity) > Self.idleTimeout else { return nil }
        session = nil
        return s.id
    }

    func isActive(_ id: UUID) -> Bool {
        guard let s = session, s.id == id else { return false }
        return clock().timeIntervalSince(s.lastActivity) <= Self.idleTimeout
    }

    mutating func append(id: UUID, seq: Int, samples: [Float]) throws(SessionError) -> Append {
        expireIfNeeded()
        guard session?.id == id else { throw .unknown }
        let now = clock()
        session?.lastActivity = now
        let next = session?.nextSeq ?? 0
        if seq < next { return .duplicate }
        if seq > next { throw .gap(expected: next) }
        session?.samples.append(contentsOf: samples)
        session?.nextSeq += 1
        return .appended
    }

    mutating func setPartial(_ text: String, id: UUID) {
        guard session?.id == id else { return }
        session?.partial = text
    }

    mutating func touch(id: UUID) throws(SessionError) {
        expireIfNeeded()
        guard session?.id == id else { throw .unknown }
        let now = clock()
        session?.lastActivity = now
    }

    /// Removes and returns the session.
    mutating func close(id: UUID) -> StreamSession? {
        guard let s = session, s.id == id else { return nil }
        session = nil
        return s
    }

    mutating func markFinishing(id: UUID) throws(SessionError) -> StreamSession {
        expireIfNeeded()
        guard var s = session, s.id == id else { throw .unknown }
        s.finishing = true
        s.lastActivity = clock()
        session = s
        return s
    }
}

/// When to run partial transcription passes: back to back (≥ 0.2 s apart), never two at once.
/// Live text only needs the newest words, so passes look at the last 12 s at most and stay fast
/// however long the dictation runs. The final pass always uses all the audio.
nonisolated struct PartialScheduler {
    static let minInterval: TimeInterval = 0.2
    static let longAudioSec = 12.0
    static let windowSec = 12.0
    /// Shorter audio is mostly noise to the models.
    static let minAudioSec = 0.3

    private var lastStart: Date?
    private(set) var running = false

    mutating func shouldStart(now: Date, audioSec: Double) -> Bool {
        guard !running, audioSec >= Self.minAudioSec else { return false }
        if let lastStart, now.timeIntervalSince(lastStart) < Self.minInterval { return false }
        return true
    }

    mutating func didStart(now: Date) { lastStart = now; running = true }

    /// Text from a windowed pass starts mid-sentence (maybe mid-word): drop the first word and mark it with "…".
    static func cleanWindowText(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        guard words.count > 1 else { return text }
        return "…" + words.dropFirst().joined(separator: " ")
    }
    mutating func didFinish() { running = false }

    /// The audio a partial pass transcribes: everything, or the last 12 s once longer than that.
    static func window(_ samples: [Float], sampleRate: Double = 16_000) -> ArraySlice<Float> {
        if Double(samples.count) / sampleRate > longAudioSec {
            return samples.suffix(Int(windowSec * sampleRate))
        }
        return samples[...]
    }
}

/// Groups "sent later" arrivals within a short window so the card can say "+N more in History".
nonisolated struct LaterBatch {
    static let window: TimeInterval = 10
    private var lastAt: Date?
    private var count = 0

    /// Registers an arrival; returns how many earlier ones are in the same burst.
    mutating func register(now: Date) -> Int {
        if let lastAt, now.timeIntervalSince(lastAt) <= Self.window { count += 1 } else { count = 0 }
        lastAt = now
        return count
    }
}
