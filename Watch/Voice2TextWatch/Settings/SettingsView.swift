import SwiftUI
import WatchKit

/// Pairing: Mac host + 6-digit code, with a connection test.
struct SettingsView: View {
    let store: PairingStore

    @State private var host = ""
    @State private var code = ""
    @State private var test: TestState = .idle
    @State private var loaded = false

    enum TestState: Equatable {
        case idle
        case running
        case ok(MacStatus)
        case failed(String)
    }

    var body: some View {
        List {
            Section {
                Text("Open Voice2Text on your Mac, then Settings → Apple Watch. It shows the address and code.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }

            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mac address")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. 192.168.1.35", text: $host)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                NavigationLink {
                    CodeEntryView(code: $code)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("6-digit code")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(code.isEmpty ? "Tap to enter" : code)
                            .font(.body.monospacedDigit())
                    }
                }
            } footer: {
                Text("Tapping the address opens the watch keyboard. Its mic is the keyboard's dictation, not Voice2Text.")
            }

            if store.isConfigured {
                Section {
                    Picker("Max recording", selection: Binding(
                        get: { store.maxRecordingMinutes },
                        set: { store.maxRecordingMinutes = $0 }
                    )) {
                        ForEach(PairingStore.maxMinuteChoices, id: \.self) { Text("\($0) min").tag($0) }
                    }
                } footer: {
                    Text("Recording stops by itself after this long. A tap warns you 10 s before.")
                }
            }

            Section {
                Button {
                    Task { await runTest() }
                } label: {
                    Label("Test & save", systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(!draftIsValid || test == .running)

                if let hint = AppStrip.pairingHint(host: host, code: code) {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                resultRow

                if case .failed = test {
                    Button("Save anyway") { save() }
                        .font(.footnote)
                }
            }
        }
        .navigationTitle(store.isConfigured ? "Settings" : "Pair with your Mac")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            host = store.host
            code = store.code
        }
    }

    private var draftIsValid: Bool {
        AppStrip.pairingHint(host: host, code: code) == nil
    }

    @ViewBuilder private var resultRow: some View {
        switch test {
        case .idle:
            EmptyView()
        case .running:
            HStack {
                ProgressView().frame(width: 20, height: 20)
                Text("Connecting…")
            }
        case .ok(let status):
            VStack(alignment: .leading, spacing: 2) {
                Label("Paired ✓", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text(status.name).font(.headline)
                Text(status.model ?? "No model").font(.footnote)
                Text(status.ready ? "Ready" : "Not ready (no model loaded)")
                    .font(.footnote)
                    .foregroundStyle(status.ready ? Color.secondary : Color.orange)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    private func runTest() async {
        guard let endpoint = MacEndpoint(host: host, token: code) else {
            test = .failed(MacClientError.invalidHost.userMessage)
            return
        }
        test = .running
        let client = MacClient(endpoint: endpoint)
        do {
            let status = try await client.status()
            do {
                _ = try await client.apps() // checks the pairing code
            } catch MacClientError.unauthorized {
                test = .failed("Mac found, but the pairing code is wrong.")
                WKInterfaceDevice.current().play(.failure)
                return
            }
            save()
            test = .ok(status)
            WKInterfaceDevice.current().play(.success)
        } catch {
            test = .failed(MacClientError.from(error).userMessage)
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func save() {
        store.save(host: host, code: code)
    }
}
