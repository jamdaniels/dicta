import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case history = "History"
    case settings = "Settings"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .overview: "chart.bar.xaxis"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }
}

struct MainWindow: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: $state.selectedSection) {
                ForEach(MainSection.allCases) { section in
                    NavigationLink(value: section) {
                        Label(section.rawValue, systemImage: section.systemImage)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
        } detail: {
            switch state.selectedSection {
            case .overview:
                OverviewView()
            case .history:
                HistoryView()
            case .settings:
                SettingsView()
            }
        }
        .navigationTitle(state.selectedSection.rawValue)
        .frame(minWidth: 640, minHeight: 440)
    }
}
