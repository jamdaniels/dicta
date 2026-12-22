import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case history = "History"
    case settings = "Settings"

    var id: String { rawValue }
}

struct MainWindow: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Group {
            switch state.selectedSection {
            case .overview:
                OverviewView()
            case .history:
                HistoryView()
            case .settings:
                SettingsView()
            }
        }
        // Wide enough that History's search field never pushes the tabs off center.
        .frame(minWidth: 660, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity)
        .navigationTitle(state.selectedSection.rawValue)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: $state.selectedSection) {
                    ForEach(MainSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible)
            }
        }
    }
}
