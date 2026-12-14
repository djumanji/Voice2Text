import SwiftUI

/// The main window: a sidebar with History / Dashboard / Models / Settings.
struct MainWindow: View {
    static let id = "main"

    enum Section: String, CaseIterable, Identifiable {
        case history = "History"
        case dashboard = "Dashboard"
        case models = "Models"
        case styles = "Styles"
        case settings = "Settings"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .history: "clock.arrow.circlepath"
            case .dashboard: "chart.xyaxis.line"
            case .models: "cpu"
            case .styles: "wand.and.stars"
            case .settings: "gearshape"
            }
        }
    }

    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        NavigationSplitView {
            List(Section.allCases, selection: Binding($state.section)) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            switch state.section {
            case .history: HistoryView()
            case .dashboard: DashboardView()
            case .models: ModelsView()
            case .styles: StylesView()
            case .settings: SettingsView()
            }
        }
        .navigationTitle(state.section.rawValue)
    }
}
