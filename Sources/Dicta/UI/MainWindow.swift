import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case history = "History"
    case settings = "Settings"

    var id: String { rawValue }
}

struct MainWindow: View {
    @EnvironmentObject private var state: AppState
    /// View state survives closing the window, so each opening gets new views.
    @State private var session = 0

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
        .id(session)
        // Wide enough that History's search field never pushes the tabs off center.
        .frame(minWidth: 660, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity)
        .steadyTitleBar()
        .navigationTitle(state.selectedSection.rawValue)
        // A Dock icon and app switcher entry only while the window is open. Set here
        // too for windows macOS restores at launch.
        .onAppear { NSApp.setActivationPolicy(.regular) }
        .onDisappear {
            NSApp.setActivationPolicy(.accessory)
            // Closing the window, unlike switching tabs, starts History over at
            // the latest dictation.
            state.selectedTranscriptID = nil
            session += 1
        }
        .setupStatus(state: state)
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

extension View {
    /// Sidebar below the shared title bar. The system sidebar background would
    /// reach up behind it and tint only that side.
    func sidebarPane(width: CGFloat) -> some View {
        listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: width)
            .background(.quaternary.opacity(0.5), ignoresSafeAreaEdges: [])
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(.separator.opacity(0.5))
                    .frame(width: 1)
            }
    }

    /// The automatic style shows the title bar's blur only on hover, and per
    /// scroll view. The hard one is always there, across the whole window.
    @ViewBuilder
    fileprivate func steadyTitleBar() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            self
        }
    }
}
