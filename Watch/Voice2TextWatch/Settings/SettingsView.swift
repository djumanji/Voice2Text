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
                TextField("Mac host", text: $host)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                NavigationLink {
                    CodeEntryView(code: $code)
                } label: {
                    LabeledContent("Code", value: code.isEmpty ? "Enter" : code)
                }
            } header: {
                Text("Mac")
            } footer: {
                Text("Host and code are shown in the Voice2Text Settings on your Mac, e.g. MyMac.local or 192.168.1.20.")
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

                resultRow

                if case .failed = test {
                    Button("Save anyway") { save() }
                        .font(.footnote)
                }
            }
        }
        .navigationTitle(store.isConfigured ? "Settings" : "Pair with Mac")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            host = store.host
            code = store.code
        }
    }

    private var draftIsValid: Bool {
        MacEndpoint(host: host, token: code) != nil && PairingStore.isValidCode(code)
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
