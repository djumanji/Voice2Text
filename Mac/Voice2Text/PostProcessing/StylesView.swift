import SwiftUI

/// Settings → Styles: the default style, per-app styles, and a box to try them out.
struct StylesView: View {
    @Environment(AppState.self) private var state
    @State private var addingApp = false
    @State private var sample = "um so I think we should uh move the meeting to Friday because Sam can't make it on Thursday and I'll send the agenda tonight"
    @State private var previewStyle: TextStyle = .clean
    @State private var preview: String?
    @State private var previewNote: String?
    @State private var previewing = false

    var body: some View {
        @Bindable var preferences = state.preferences
        let processor = state.dictation.postProcessor
        Form {
            Section {
                if let reason = processor.unavailableReason {
                    Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    Label("Uses Apple's on-device model: private, nothing leaves this Mac.", systemImage: "apple.intelligence")
                        .foregroundStyle(.secondary)
                }
                Picker("Quick switch", selection: $preferences.styleOverride) {
                    Text("Automatic (per app)").tag(TextStyle?.none)
                    Divider()
                    ForEach(TextStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(TextStyle?.some(style))
                    }
                }
                Text("Also in the menu bar. Anything but Automatic applies to every app until you switch back.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Styles")
            } footer: {
                Text("Your words are rewritten after transcription (about 1–3 s). If a rewrite takes too long or doesn't look right, what you said is pasted instead. History always keeps the original.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Default style") {
                Picker("Style for other apps", selection: $preferences.defaultStyle) {
                    ForEach(TextStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(style)
                    }
                }
                Text(preferences.defaultStyle.summary).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(appStyleRows, id: \.bundleId) { row in
                    HStack {
                        AppIconView(bundleId: row.bundleId)
                        Text(row.name)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { preferences.appStyles[row.bundleId] ?? .asIs },
                            set: { preferences.appStyles[row.bundleId] = $0 })) {
                            ForEach(TextStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                        Button {
                            preferences.appStyles[row.bundleId] = nil
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Use the default style")
                    }
                }
                Menu("Add app…") {
                    ForEach(addableApps, id: \.bundleId) { app in
                        Button(app.name) { preferences.appStyles[app.bundleId] = .formal }
                    }
                }
                .fixedSize()
            } header: {
                Text("Per-app styles")
            } footer: {
                Text("e.g. Mail → Formal, Slack → Friendly, Xcode → As is.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Try it") {
                TextField("Something you might say", text: $sample, axis: .vertical)
                    .lineLimit(2...5)
                HStack {
                    Picker("Style", selection: $previewStyle) {
                        ForEach(TextStyle.allCases.filter { $0 != .asIs }) { Text($0.title).tag($0) }
                    }
                    .frame(width: 220)
                    Spacer()
                    Button {
                        Task { await runPreview() }
                    } label: {
                        if previewing { ProgressView().controlSize(.small) } else { Text("Rewrite") }
                    }
                    .disabled(previewing || processor.unavailableReason != nil)
                }
                if let preview {
                    Text(preview).textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                if let previewNote {
                    Text(previewNote).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private struct Row { let bundleId: String; let name: String }

    private var appStyleRows: [Row] {
        state.preferences.appStyles.keys.map { id in
            Row(bundleId: id, name: Self.appName(id))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var addableApps: [Row] {
        state.tracker.runningApps()
            .filter { state.preferences.appStyles[$0.bundleId] == nil }
            .map { Row(bundleId: $0.bundleId, name: $0.name) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func appName(_ bundleId: String) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first, let name = app.localizedName {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleId
    }

    private func runPreview() async {
        previewing = true
        defer { previewing = false }
        let started = Date()
        switch await state.dictation.postProcessor.rewrite(sample, style: previewStyle) {
        case .rewritten(let text):
            preview = text
            previewNote = String(format: "%.1f s", Date().timeIntervalSince(started))
        case .original(let reason):
            preview = sample
            previewNote = "Kept what you said: \(reason)."
        }
    }
}

/// The app's icon, small.
struct AppIconView: View {
    let bundleId: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 20, height: 20)
        } else {
            Image(systemName: "app").frame(width: 20, height: 20)
        }
    }
}
