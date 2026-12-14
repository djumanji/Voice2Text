import Foundation
import OSLog
import SwiftData

/// Owns the SwiftData container for dictation history
/// (~/Library/Application Support/Voice2Text/History.store).
final class HistoryStore {
    let container: ModelContainer
    private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "History")

    init(inMemory: Bool = false) {
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        } else {
            let folder = URL.applicationSupportDirectory.appendingPathComponent("Voice2Text", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            configuration = ModelConfiguration(url: folder.appendingPathComponent("History.store"))
        }
        do {
            container = try ModelContainer(for: DictationRecord.self, configurations: configuration)
        } catch {
            // Never lose the ability to dictate over a broken history file.
            Logger(subsystem: "com.cemreuludag.Voice2Text", category: "History")
                .error("Opening history failed, using memory: \(error.localizedDescription)")
            container = try! ModelContainer(for: DictationRecord.self,
                                            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
    }

    var context: ModelContext { container.mainContext }

    @discardableResult
    func add(text: String, durationSec: Double, source: DictationSource,
             targetAppName: String?, targetBundleId: String?, modelId: String,
             date: Date = .now, originalText: String? = nil, style: String? = nil) -> DictationRecord {
        // Speaking pace counts what was said, not the rewrite.
        let words = TextStats.wordCount(originalText ?? text)
        let record = DictationRecord(
            date: date, text: text, words: words, durationSec: durationSec,
            wpm: TextStats.wpm(words: words, durationSec: durationSec),
            source: source, targetAppName: targetAppName, targetBundleId: targetBundleId, modelId: modelId)
        record.originalText = originalText
        record.style = style
        context.insert(record)
        save()
        return record
    }

    func delete(_ record: DictationRecord) {
        context.delete(record)
        save()
    }

    func allRecords() -> [DictationRecord] {
        (try? context.fetch(FetchDescriptor<DictationRecord>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
    }

    private func save() {
        do {
            try context.save()
        } catch {
            log.error("Saving history failed: \(error.localizedDescription)")
        }
    }
}
