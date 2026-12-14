import Foundation
import Observation
import WatchKit

/// Observable wrapper around `QueueStore`: enqueue, auto-send oldest first, background refresh.
@MainActor
@Observable
final class QueueModel {
    static let refreshTag = "v2t.queue"
    static let refreshInterval: TimeInterval = 15 * 60

    private(set) var items: [QueueItem] = []
    private(set) var notices: [QueueNotice] = []
    private(set) var isFlushing = false
    /// A queued item got 401: the pairing code changed.
    private(set) var needsRepair = false

    @ObservationIgnored let store: QueueStore
    @ObservationIgnored private let pairing: PairingStore
    /// Set by the app: true while recording or uploading, so the queue doesn't compete with it.
    @ObservationIgnored var isBusy: () -> Bool = { false }

    init(pairing: PairingStore, store: QueueStore = .documents()) {
        self.pairing = pairing
        self.store = store
        reload()
    }

    var count: Int { items.count }

    func reload() {
        items = store.list()
        notices = store.notices()
    }

    /// Moves the recording's wav into the queue. Returns the new queue size.
    @discardableResult
    func enqueue(_ recording: Recording, target: TargetChoice?) throws -> Int {
        var targetName: String?
        if case .app(let app)? = target { targetName = app.name }
        let item = QueueItem(
            id: UUID().uuidString,
            recordedAt: Date().addingTimeInterval(-recording.duration),
            durationSec: recording.duration,
            targetBundleId: target?.bundleId,
            targetName: targetName,
            attempts: 0)
        try store.add(wav: recording.url, item: item)
        reload()
        scheduleRefreshIfNeeded()
        return items.count
    }

    func delete(_ item: QueueItem) {
        store.delete(id: item.id)
        reload()
    }

    func dismissNotice(_ notice: QueueNotice) {
        store.dismissNotice(id: notice.id)
        reload()
    }

    /// Sends queued recordings oldest first (`deliver=history`). Stops at the first item that
    /// can't be delivered right now. `only` sends just that item ("Send now").
    func flush(only id: String? = nil) async {
        reload()
        guard !isFlushing, !items.isEmpty, let client = pairing.makeClient(), !isBusy() else { return }
        isFlushing = true
        defer { isFlushing = false; reload(); scheduleRefreshIfNeeded() }

        do { _ = try await client.status() } catch { return } // Mac not reachable: try again later

        for var item in store.list() where id == nil || item.id == id {
            if isBusy() { break }
            do {
                _ = try await client.sendDictation(
                    fileURL: store.wavURL(for: item.id),
                    duration: item.durationSec,
                    target: item.targetBundleId,
                    contentType: "audio/wav",
                    deliver: .history,
                    recordedAt: item.recordedAt)
                store.delete(id: item.id)
                needsRepair = false
                reload()
            } catch {
                let error = MacClientError.from(error)
                switch SendDisposition.forError(error) {
                case .drop:
                    store.addNotice(QueueNotice(
                        id: item.id, date: Date(),
                        message: "Couldn't transcribe a recording from \(item.recordedAt.formatted(date: .omitted, time: .shortened)). It was removed."))
                    store.delete(id: item.id)
                    reload()
                    continue
                case .rePair:
                    needsRepair = true
                case .keep:
                    break
                }
                item.attempts += 1
                store.update(item)
                return
            }
        }
    }

    /// Best effort; watchOS decides when (and whether) it runs.
    func scheduleRefreshIfNeeded() {
        guard !store.list().isEmpty else { return }
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date().addingTimeInterval(Self.refreshInterval),
            userInfo: Self.refreshTag as NSString
        ) { _ in }
    }
}
