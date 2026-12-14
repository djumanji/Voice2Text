import Foundation

/// One recording waiting to be sent. Stored as `<id>.json` next to `<id>.wav`.
struct QueueItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let recordedAt: Date
    let durationSec: Double
    var targetBundleId: String?
    var targetName: String?
    var attempts: Int
}

/// A one-time message shown in the queue list ("Couldn't transcribe", "Oldest recording removed").
struct QueueNotice: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let date: Date
    let message: String
}

/// File-system backed offline queue. No UI, no networking; the directory is injectable.
final class QueueStore: @unchecked Sendable {
    static let defaultMaxItems = 50
    static let defaultMaxBytes = 200 * 1024 * 1024
    private static let noticesFile = "notices.json"

    let directory: URL
    let maxItems: Int
    let maxBytes: Int
    private let fm = FileManager.default
    private let lock = NSLock()

    init(directory: URL, maxItems: Int = QueueStore.defaultMaxItems, maxBytes: Int = QueueStore.defaultMaxBytes) {
        self.directory = directory
        self.maxItems = maxItems
        self.maxBytes = maxBytes
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// `Documents/Queue`
    static func documents() -> QueueStore {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return QueueStore(directory: docs.appendingPathComponent("Queue", isDirectory: true))
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func wavURL(for id: String) -> URL { directory.appendingPathComponent("\(id).wav") }
    private func jsonURL(for id: String) -> URL { directory.appendingPathComponent("\(id).json") }

    /// Oldest first.
    func list() -> [QueueItem] {
        lock.lock(); defer { lock.unlock() }
        return listLocked()
    }

    private func listLocked() -> [QueueItem] {
        let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var items: [QueueItem] = []
        for file in files where file.pathExtension == "json" && file.lastPathComponent != Self.noticesFile {
            guard let data = try? Data(contentsOf: file), let item = try? Self.decoder().decode(QueueItem.self, from: data),
                  fm.fileExists(atPath: wavURL(for: item.id).path) else { continue }
            items.append(item)
        }
        return items.sorted { ($0.recordedAt, $0.id) < ($1.recordedAt, $1.id) }
    }

    /// Moves `wav` into the queue and writes the sidecar. Returns the items evicted to stay under the cap.
    @discardableResult
    func add(wav: URL, item: QueueItem) throws -> [QueueItem] {
        lock.lock(); defer { lock.unlock() }
        try? fm.removeItem(at: wavURL(for: item.id))
        try fm.moveItem(at: wav, to: wavURL(for: item.id))
        try Self.encoder().encode(item).write(to: jsonURL(for: item.id), options: .atomic)

        var evicted: [QueueItem] = []
        var items = listLocked()
        while items.count > 1, items.count > maxItems || totalBytes(items) > maxBytes {
            let oldest = items.removeFirst()
            removeLocked(oldest.id)
            evicted.append(oldest)
        }
        for gone in evicted {
            addNoticeLocked(QueueNotice(id: gone.id, date: Date(), message: "Queue full: removed the oldest recording."))
        }
        return evicted
    }

    func update(_ item: QueueItem) {
        lock.lock(); defer { lock.unlock() }
        guard fm.fileExists(atPath: jsonURL(for: item.id).path) else { return }
        try? Self.encoder().encode(item).write(to: jsonURL(for: item.id), options: .atomic)
    }

    func delete(id: String) {
        lock.lock(); defer { lock.unlock() }
        removeLocked(id)
    }

    private func removeLocked(_ id: String) {
        try? fm.removeItem(at: wavURL(for: id))
        try? fm.removeItem(at: jsonURL(for: id))
    }

    func totalBytes() -> Int {
        lock.lock(); defer { lock.unlock() }
        return totalBytes(listLocked())
    }

    private func totalBytes(_ items: [QueueItem]) -> Int {
        items.reduce(0) { sum, item in
            let attrs = try? fm.attributesOfItem(atPath: wavURL(for: item.id).path)
            return sum + ((attrs?[.size] as? Int) ?? 0)
        }
    }

    // MARK: notices

    func notices() -> [QueueNotice] {
        lock.lock(); defer { lock.unlock() }
        return noticesLocked()
    }

    func addNotice(_ notice: QueueNotice) {
        lock.lock(); defer { lock.unlock() }
        addNoticeLocked(notice)
    }

    func dismissNotice(id: String) {
        lock.lock(); defer { lock.unlock() }
        let rest = noticesLocked().filter { $0.id != id }
        try? Self.encoder().encode(rest).write(to: directory.appendingPathComponent(Self.noticesFile), options: .atomic)
    }

    private func noticesLocked() -> [QueueNotice] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(Self.noticesFile)) else { return [] }
        return (try? Self.decoder().decode([QueueNotice].self, from: data)) ?? []
    }

    private func addNoticeLocked(_ notice: QueueNotice) {
        let all = (noticesLocked() + [notice]).suffix(20)
        try? Self.encoder().encode(Array(all)).write(to: directory.appendingPathComponent(Self.noticesFile), options: .atomic)
    }
}
