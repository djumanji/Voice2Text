import Foundation
import OSLog

/// Install state, selection and the loaded engine for the catalog models.
@Observable
final class ModelManager {
    enum InstallState: Equatable {
        case unknown
        case notInstalled
        case installing(Double)
        case installed
        case failed(String)
    }

    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private static let selectedKey = "selectedModelId"

    let catalog: [CatalogModel]
    private(set) var states: [String: InstallState] = [:]
    private(set) var loadState: LoadState = .idle
    private(set) var selectedId: String

    @ObservationIgnored private var engine: (id: String, engine: any TranscriptionEngine)?
    @ObservationIgnored private var loadTask: (id: String, task: Task<any TranscriptionEngine, any Error>)?
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Models")

    init(catalog: [CatalogModel] = ModelCatalog.load()) {
        self.catalog = catalog
        selectedId = UserDefaults.standard.string(forKey: Self.selectedKey) ?? ModelCatalog.defaultModelId
    }

    var selectedModel: CatalogModel? { catalog.first { $0.id == selectedId } }

    var isSelectedInstalled: Bool { states[selectedId] == .installed }

    func state(of model: CatalogModel) -> InstallState { states[model.id] ?? .unknown }

    /// Re-checks which models are on disk, then preloads the selected one.
    func refresh() async {
        for model in catalog {
            if case .installing = states[model.id] { continue }
            states[model.id] = await model.makeBackend().isInstalled() ? .installed : .notInstalled
        }
        preloadSelected()
    }

    func install(_ model: CatalogModel) {
        if case .installing = state(of: model) { return }
        states[model.id] = .installing(0)
        let backend = model.makeBackend()
        Task {
            do {
                try await backend.install { fraction in
                    Task { @MainActor in
                        if case .installing = self.states[model.id] {
                            self.states[model.id] = .installing(min(max(fraction, 0), 1))
                        }
                    }
                }
                let ok = await backend.isInstalled()
                states[model.id] = ok ? .installed : .failed("Download finished but files are missing.")
                if ok && model.id == selectedId { preloadSelected() }
            } catch {
                log.error("Install \(model.id) failed: \(error.localizedDescription)")
                states[model.id] = .failed(error.localizedDescription)
            }
        }
    }

    func delete(_ model: CatalogModel) {
        let backend = model.makeBackend()
        guard backend.canDelete else { return }
        if engine?.id == model.id { engine = nil; loadState = .idle }
        if loadTask?.id == model.id { loadTask?.task.cancel(); loadTask = nil }
        Task {
            do {
                try await backend.delete()
                states[model.id] = .notInstalled
            } catch {
                states[model.id] = .failed(error.localizedDescription)
            }
        }
    }

    func select(_ model: CatalogModel) {
        guard model.id != selectedId else { return }
        selectedId = model.id
        UserDefaults.standard.set(model.id, forKey: Self.selectedKey)
        engine = nil
        loadState = .idle
        preloadSelected()
    }

    /// Transcribes with the selected model, loading it first if needed.
    func transcribe(_ samples: [Float]) async throws -> (text: String, modelId: String) {
        let id = selectedId
        let engine = try await loadedEngine()
        let text = try await engine.transcribe(samples: samples, sampleRate: AudioFormat.sampleRate)
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), id)
    }

    func preloadSelected() {
        guard isSelectedInstalled, engine?.id != selectedId else { return }
        Task { _ = try? await loadedEngine() }
    }

    private func loadedEngine() async throws -> any TranscriptionEngine {
        guard let model = selectedModel else { throw TranscriptionError.modelMissing("No model selected") }
        if let engine, engine.id == model.id { return engine.engine }
        guard isSelectedInstalled else { throw TranscriptionError.modelMissing(model.name) }

        let task: Task<any TranscriptionEngine, any Error>
        if let loadTask, loadTask.id == model.id {
            task = loadTask.task
        } else {
            let backend = model.makeBackend()
            task = Task { try await backend.loadEngine() }
            loadTask = (model.id, task)
        }
        loadState = .loading
        do {
            let loaded = try await task.value
            if selectedId == model.id {
                engine = (model.id, loaded)
                loadState = .loaded
            }
            if loadTask?.id == model.id { loadTask = nil }
            return loaded
        } catch {
            if loadTask?.id == model.id { loadTask = nil }
            if selectedId == model.id { loadState = .failed(error.localizedDescription) }
            log.error("Loading \(model.id) failed: \(error.localizedDescription)")
            throw error
        }
    }
}
