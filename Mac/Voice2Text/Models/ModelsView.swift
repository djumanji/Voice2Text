import SwiftUI

/// The model picker: a table of local models with accuracy / speed ratings, size and languages.
/// Pick one with the radio button; Download / Update / Remove per row.
struct ModelsView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let models = state.models
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                VStack(spacing: 0) {
                    ColumnHeaders()
                    ForEach(models.catalog) { model in
                        Divider()
                        ModelRow(model: model)
                    }
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))

                Text("Accuracy and speed are rated 1–5 from published benchmarks (Hugging Face Open ASR Leaderboard, FluidAudio and Argmax). “On this Mac” is measured from your own dictations. Models are stored in ~/Library/Application Support/Voice2Text/Models and everything runs on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .task {
            await models.refresh()
            await models.checkForUpdates()
        }
    }

    private var header: some View {
        let models = state.models
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Dictation").font(.largeTitle.weight(.semibold))
                Text("Pick the model that turns your voice into text.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Button {
                    Task { await models.checkForUpdates(force: true) }
                } label: {
                    if models.isCheckingForUpdates {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") }
                    } else {
                        Label("Check for updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(models.isCheckingForUpdates)
                if let last = models.lastUpdateCheck {
                    Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private enum Column {
    static let accuracy: CGFloat = 96
    static let speed: CGFloat = 110
    static let features: CGFloat = 130
}

private struct ColumnHeaders: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("MODEL").padding(.leading, 96)
            Spacer()
            Text("ACCURACY").frame(width: Column.accuracy, alignment: .leading)
            Text("SPEED").frame(width: Column.speed, alignment: .leading)
            Text("FEATURES").frame(width: Column.features, alignment: .leading)
        }
        .font(.caption.weight(.semibold))
        .tracking(0.8)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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
        let isInstalled = installState == .installed

        HStack(alignment: .center, spacing: 12) {
            Button {
                if isInstalled { models.select(model) }
            } label: {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(!isInstalled)
            .help(isInstalled ? "Use this model" : "Download it first")
            .frame(width: 28)

            VendorIcon(vendor: model.vendor ?? model.engine.displayName)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(model.name).font(.headline)
                    if let badge = model.badge { Badge(text: badge, color: badge == "Beta" ? .orange : .blue) }
                    if models.updatesAvailable.contains(model.id) { Badge(text: "Update available", color: .green) }
                    if isSelected, models.loadState == .loading {
                        ProgressView().controlSize(.mini)
                        Text("Loading…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(model.description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                actions(installState: installState)
                    .padding(.top, 2)
                if case .failed(let message) = installState {
                    Text(message).font(.caption).foregroundStyle(.red).lineLimit(3)
                }
                if isSelected, case .failed(let message) = models.loadState {
                    Text("Couldn't load: \(message)").font(.caption).foregroundStyle(.red).lineLimit(3)
                }
            }
            Spacer(minLength: 8)

            Rating(value: model.accuracy)
                .frame(width: Column.accuracy, alignment: .leading)
                .help(model.ratingsSource ?? "")
            VStack(alignment: .leading, spacing: 2) {
                Rating(value: model.speed)
                if let measured = models.measuredSpeed[model.id] {
                    Text("\(Int(measured.rounded()))× on this Mac")
                        .font(.caption2).foregroundStyle(.secondary)
                        .help("Seconds of audio transcribed per second, measured from your dictations.")
                }
            }
            .frame(width: Column.speed, alignment: .leading)
            .help(model.ratingsSource ?? "")
            VStack(alignment: .leading, spacing: 4) {
                Feature(text: model.sizeText)
                Feature(text: model.languageLabel ?? model.languages)
                    .help(model.languages)
            }
            .frame(width: Column.features, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(isSelected ? Color.accentColor.opacity(0.06) : .clear)
        .confirmationDialog("Remove \(model.name)?", isPresented: $confirmDelete) {
            Button("Remove", role: .destructive) { models.delete(model) }
        } message: {
            Text("The downloaded files (\(model.sizeText)) are deleted. You can download it again later.")
        }
    }

    @ViewBuilder
    private func actions(installState: ModelManager.InstallState) -> some View {
        let models = state.models
        let canDelete = model.makeBackend().canDelete
        HStack(spacing: 16) {
            switch installState {
            case .unknown:
                ProgressView().controlSize(.small)
            case .notInstalled, .failed:
                Button { models.install(model) } label: {
                    Label(canDelete ? "Download" : "Set up", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.link)
            case .installing(let fraction):
                ProgressView(value: fraction).frame(width: 160)
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            case .installed:
                if models.updatesAvailable.contains(model.id) {
                    Button { models.update(model) } label: {
                        Label("Update", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.link)
                }
                if canDelete {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Remove", systemImage: "trash")
                    }
                    .buttonStyle(.link)
                    .foregroundStyle(.red)
                } else {
                    Label("Built into macOS", systemImage: "checkmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
    }
}

/// Signal-bars icon filled to the rating, plus the number ("4.5").
private struct Rating: View {
    let value: Double?

    var body: some View {
        if let value {
            HStack(spacing: 6) {
                Image(systemName: "cellularbars", variableValue: value / 5)
                Text(value.formatted(.number.precision(.fractionLength(1))))
                    .monospacedDigit()
            }
            .font(.title3)
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
}

private struct Feature: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(.green).frame(width: 7, height: 7)
            Text(text).lineLimit(1)
        }
        .font(.callout)
    }
}

private struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color, in: Capsule())
    }
}

/// A rounded tile in the maker's colours (no third-party logos are bundled).
private struct VendorIcon: View {
    let vendor: String

    var body: some View {
        let (symbol, color) = Self.style(for: vendor)
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.black.opacity(0.08)))
            .help(vendor)
    }

    private static func style(for vendor: String) -> (String, Color) {
        switch vendor.lowercased() {
        case "nvidia": ("waveform.path.ecg", Color(red: 0.46, green: 0.73, blue: 0))
        case "openai": ("circle.hexagongrid.fill", .black)
        case "cohere": ("circle.grid.2x2.fill", Color(red: 0.22, green: 0.35, blue: 0.3))
        case "apple": ("apple.logo", .black)
        case "conway research": ("pawprint.fill", Color(red: 0.55, green: 0.35, blue: 0.2))
        default: ("waveform", .gray)
        }
    }
}
