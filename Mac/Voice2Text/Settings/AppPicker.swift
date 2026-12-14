import AppKit
import SwiftUI

/// Pick an app from a menu: open apps first, then everything in Applications, or "Choose…" for any other app.
struct AppPicker: View {
    @Binding var bundleId: String?
    @Binding var appName: String
    @Environment(AppState.self) private var state

    var body: some View {
        Menu {
            let running = state.tracker.runningApps()
            if !running.isEmpty {
                Section("Open apps") {
                    ForEach(running, id: \.bundleId) { app in item(id: app.bundleId, name: app.name) }
                }
            }
            Section("All apps") {
                ForEach(InstalledApps.all, id: \.bundleId) { app in item(id: app.bundleId, name: app.name) }
            }
            Divider()
            Button("Choose…", action: chooseFromDisk)
        } label: {
            HStack(spacing: 6) {
                if let bundleId, let icon = MenuAppIcons.small(bundleId) {
                    Image(nsImage: icon)
                }
                Text(label).lineLimit(1)
            }
        }
        .fixedSize()
    }

    private var label: String {
        if let bundleId { return InstalledApps.name(for: bundleId) ?? appName }
        return appName.isEmpty ? "Choose app…" : appName
    }

    private func item(id: String, name: String) -> some View {
        Button {
            bundleId = id
            appName = name
        } label: {
            if let icon = MenuAppIcons.small(id) {
                Label { Text(name) } icon: { Image(nsImage: icon) }
            } else {
                Text(name)
            }
        }
    }

    private func chooseFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        bundleId = id
        appName = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// 16 pt app icons, cached (menus show images at their full size otherwise).
@MainActor
enum MenuAppIcons {
    private static var cache: [String: NSImage] = [:]

    static func small(_ bundleId: String) -> NSImage? {
        if let cached = cache[bundleId] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let small = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            icon.draw(in: rect)
            return true
        }
        cache[bundleId] = small
        return small
    }
}
