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
    private static let installedAtKey = "modelInstalledAt"
    private static let measuredSpeedKey = "modelMeasuredSpeed"
    private static let lastCheckKey = "modelLastUpdateCheck"

    private(set) var catalog: [CatalogModel]
    /// Installed models whose files changed on Hugging Face after we downloaded them.
    private(set) var updatesAvailable: Set<String> = []
    private(set) var isCheckingForUpdates = false
    private(set) var lastUpdateCheck: Date?
    /// How many seconds of audio each model transcribes per second on this Mac (rolling average).
    private(set) var measuredSpeed: [String: Double]
    /// When each model's files were downloaded (to compare with Hugging Face).
    @ObservationIgnored private var installedAt: [String: Date]
    private(set) var states: [String: InstallState] = [:]
    private(set) var loadState: LoadState = .idle
    private(set) var selectedId: String

    @ObservationIgnored private var engine: (id: String, engine: any TranscriptionEngine)?
    @ObservationIgnored private var loadTask: (id: String, task: Task<any TranscriptionEngine, any Error>)?
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Models")

    init(catalog: [CatalogModel] = ModelCatalog.loadLocal()) {
        let defaults = UserDefaults.standard
        self.catalog = catalog
        selectedId = defaults.string(forKey: Self.selectedKey) ?? ModelCatalog.defaultModelId
        installedAt = defaults.dictionary(forKey: Self.installedAtKey) as? [String: Date] ?? [:]
        measuredSpeed = defaults.dictionary(forKey: Self.measuredSpeedKey) as? [String: Double] ?? [:]
        lastUpdateCheck = defaults.object(forKey: Self.lastCheckKey) as? Date
    }

    var selectedModel: CatalogModel? { catalog.first { $0.id == selectedId } }

    var isSelectedInstalled: Bool { states[selectedId] == .installed }

    func state(of model: CatalogModel) -> InstallState { states[model.id] ?? .unknown }

    /// Re-checks which models are on disk, then preloads the selected one.
    func refresh() async {
        for model in catalog {
            if case .installing = states[model.id] { continue }
            let installed = await model.makeBackend().isInstalled()
            states[model.id] = installed ? .installed : .notInstalled
            // Installed before we tracked dates: treat its files as current from now on.
            if installed, installedAt[model.id] == nil { setInstalledAt(model.id, Date()) }
        }
        preloadSelected()
    }

    // MARK: - Updates

    /// Refreshes the catalog from GitHub and checks Hugging Face for newer model files.
    /// Runs at launch at most once a day; `force` for the "Check for updates" button.
    func checkForUpdates(force: Bool = false) async {
        if !force, let lastUpdateCheck, Date().timeIntervalSince(lastUpdateCheck) < 24 * 3600 { return }
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }

        if let remote = await ModelCatalog.fetchRemote(), remote != catalog {
            catalog = remote
            await refresh()
        }
        var found: Set<String> = []
        for model in catalog where states[model.id] == .installed {
            guard let repo = model.hfRepo, let since = installedAt[model.id] else { continue }
            do {
                if let changed = try await ModelUpdates.lastModified(repo: repo, path: model.hfPath), changed > since {
                    found.insert(model.id)
                }
            } catch {
                log.notice("Update check for \(model.id) failed: \(error.localizedDescription)")
            }
        }
        updatesAvailable = found
        lastUpdateCheck = Date()
        UserDefaults.standard.set(lastUpdateCheck, forKey: Self.lastCheckKey)
    }

    /// Re-downloads a model's files (delete, then install).
    func update(_ model: CatalogModel) {
        if case .installing = state(of: model) { return }
        if engine?.id == model.id { engine = nil; loadState = .idle }
        states[model.id] = .installing(0)
        Task {
            try? await model.makeBackend().delete()
            states[model.id] = .notInstalled
            install(model)
        }
    }

    private func setInstalledAt(_ id: String, _ date: Date?) {
        installedAt[id] = date
        UserDefaults.standard.set(installedAt, forKey: Self.installedAtKey)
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
                if ok {
                    setInstalledAt(model.id, Date())
                    updatesAvailable.remove(model.id)
                }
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
                setInstalledAt(model.id, nil)
                updatesAvailable.remove(model.id)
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
        // One engine; concurrent passes aren't safe, so partial and final passes take turns.
        await gate.acquire()
        defer { gate.release() }
        let id = selectedId
        let engine = try await loadedEngine()
        let started = Date()
        let text = try await engine.transcribe(samples: samples, sampleRate: AudioFormat.sampleRate)
        recordSpeed(id, audioSeconds: Double(samples.count) / AudioFormat.sampleRate, took: Date().timeIntervalSince(started))
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), id)
    }

    /// Keeps a rolling average of "× real time" per model (only clips of 2 s+, to skip noisy tiny ones).
    private func recordSpeed(_ id: String, audioSeconds: Double, took: TimeInterval) {
        guard audioSeconds >= 2, took > 0 else { return }
        let speed = audioSeconds / took
        measuredSpeed[id] = measuredSpeed[id].map { $0 * 0.7 + speed * 0.3 } ?? speed
        UserDefaults.standard.set(measuredSpeed, forKey: Self.measuredSpeedKey)
    }

    @ObservationIgnored private let gate = AsyncGate()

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

/// A FIFO async mutex.
final class AsyncGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }
}
