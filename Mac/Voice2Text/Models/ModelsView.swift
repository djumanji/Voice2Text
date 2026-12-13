import SwiftUI

/// The model catalog: install / use / delete.
struct ModelsView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let models = state.models
        List {
            Section {
                ForEach(models.catalog) { model in
                    ModelRow(model: model)
                }
            } footer: {
                Text("Models are stored in ~/Library/Application Support/Voice2Text/Models. Everything runs on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await models.refresh() }
    }
}

private struct ModelRow: View {
    @Environment(AppState.self) private var state
    let model: CatalogModel
    @State private var confirmDelete = false

    var body: some View {
        let models = state.models
        let installState = models.state(of: model)
        let isSelected = models.selectedId == model.id

        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(model.name).font(.headline)
                    if isSelected {
                        Text("Selected")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                    }
                    if isSelected, models.loadState == .loading {
                        ProgressView().controlSize(.mini)
                        Text("Loading…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(model.description).font(.callout).foregroundStyle(.secondary)
                Text("\(model.engine.displayName) · \(model.sizeText) · \(model.languages)")
                    .font(.caption).foregroundStyle(.tertiary)
                if case .failed(let message) = installState {
                    Text(message).font(.caption).foregroundStyle(.red).lineLimit(3)
                }
                if isSelected, case .failed(let message) = models.loadState {
                    Text("Couldn't load: \(message)").font(.caption).foregroundStyle(.red).lineLimit(3)
                }
            }
            Spacer()
            controls(installState: installState, isSelected: isSelected)
        }
        .padding(.vertical, 6)
        .confirmationDialog("Delete \(model.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { models.delete(model) }
        } message: {
            Text("The downloaded files are removed. You can install it again later.")
        }
    }

    @ViewBuilder
    private func controls(installState: ModelManager.InstallState, isSelected: Bool) -> some View {
        let models = state.models
        HStack(spacing: 8) {
            switch installState {
            case .unknown:
                ProgressView().controlSize(.small)
            case .notInstalled, .failed:
                Button("Install") { models.install(model) }
            case .installing(let fraction):
                ProgressView(value: fraction)
                    .frame(width: 120)
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption).monospacedDigit()
            case .installed:
                if !isSelected {
                    Button("Use") { models.select(model) }
                }
                if model.makeBackend().canDelete {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                } else {
                    Text("Managed by macOS").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
