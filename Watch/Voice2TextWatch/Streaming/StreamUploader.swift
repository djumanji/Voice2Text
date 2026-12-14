import Foundation

/// The calls the uploader needs; `MacClient` implements them, tests fake them.
protocol StreamingTransport: Sendable {
    func status() async throws -> MacStatus
    func createSession(target: String?) async throws -> String
    func sendChunk(sessionId: String, seq: Int, data: Data) async throws -> ChunkAck
    func finishSession(sessionId: String, target: String?, deliver: DeliverMode) async throws -> DictationResult
    func cancelSession(sessionId: String) async
}

enum StreamError: Error, Equatable {
    /// No live session (v1 Mac, or streaming failed): use the local file instead.
    case notLive
}

/// Sends PCM chunks over a v2 session: one request in flight, in order, with retry and
/// resend-from-gap on 409. Never throws while recording; on failure it just stops being `.live`.
actor StreamUploader {
    enum State: Equatable { case connecting, live, unavailable, failed }

    private let transport: StreamingTransport
    private let target: String?
    private let retryDelays: [TimeInterval]
    private let onPartial: @Sendable (String) -> Void

    private(set) var state: State = .connecting
    private var sessionId: String?
    private var chunks: [Int: Data] = [:]
    private var total = 0
    private var next = 0
    private var pump: Task<Void, Never>?
    private var startTask: Task<Void, Never>?

    init(transport: StreamingTransport, target: String?, retryDelays: [TimeInterval] = [0.4, 1, 2],
         onPartial: @escaping @Sendable (String) -> Void) {
        self.transport = transport
        self.target = target
        self.retryDelays = retryDelays
        self.onPartial = onPartial
    }

    /// Checks the Mac's version and opens a session in the background; chunks queue up meanwhile.
    func start() {
        guard startTask == nil else { return }
        startTask = Task { await self.connect() }
    }

    private func connect() async {
        do {
            let status = try await transport.status()
            guard status.supportsStreaming else { state = .unavailable; chunks = [:]; return }
            let id = try await transport.createSession(target: target)
            sessionId = id
            state = .live
            kick()
        } catch {
            state = .failed
            chunks = [:]
        }
    }

    func append(_ data: Data) {
        guard state == .connecting || state == .live else { return }
        chunks[total] = data
        total += 1
        kick()
    }

    private func kick() {
        guard pump == nil, state == .live, next < total else { return }
        pump = Task { await self.runPump() }
    }

    private func runPump() async {
        var failures = 0
        var resends = 0
        while state == .live, next < total, let sid = sessionId, !Task.isCancelled {
            guard let data = chunks[next] else { state = .failed; break }
            do {
                let ack = try await transport.sendChunk(sessionId: sid, seq: next, data: data)
                failures = 0
                next += 1
                if let partial = ack.partial, !partial.isEmpty { onPartial(partial) }
                for key in chunks.keys where key < next - 3 { chunks[key] = nil }
            } catch {
                switch ChunkRetryAction.forError(MacClientError.from(error)) {
                case .resend(let n):
                    resends += 1
                    if resends > 5 || chunks[n] == nil || n >= total { fail() } else { next = n }
                case .retry:
                    guard failures < retryDelays.count else { fail(); break }
                    let delay = retryDelays[failures]
                    failures += 1
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                case .fatal:
                    fail()
                }
            }
        }
        pump = nil
    }

    private func fail() {
        state = .failed
        chunks = [:]
    }

    /// Waits for every chunk to be acknowledged, then finishes the session.
    func finish(target: String?, deliver: DeliverMode = .paste) async throws -> DictationResult {
        await startTask?.value
        while state == .live, pump != nil || next < total {
            kick()
            await pump?.value
        }
        guard state == .live, let sid = sessionId else { throw StreamError.notLive }
        let result = try await transport.finishSession(sessionId: sid, target: target, deliver: deliver)
        sessionId = nil
        state = .failed
        return result
    }

    /// Discards the session on the Mac (`DELETE`), best effort.
    func cancel() async {
        pump?.cancel()
        await startTask?.value
        chunks = [:]
        let sid = sessionId
        sessionId = nil
        state = .failed
        if let sid { await transport.cancelSession(sessionId: sid) }
    }
}
