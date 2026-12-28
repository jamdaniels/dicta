import SwiftUI

extension View {
    /// Shows what Dicta still needs in a popover from the title bar, so the
    /// window's content never moves. The title bar button stays until it's done,
    /// except in Settings.
    func setupStatus(state: AppState) -> some View {
        modifier(SetupStatus(state: state, permissions: state.permissions))
    }
}

private struct SetupStatus: ViewModifier {
    @ObservedObject var state: AppState
    @ObservedObject var permissions: PermissionsService
    @State private var isPresented = false
    @State private var lastShown: [String] = []

    func body(content: Content) -> some View {
        content
            .toolbar {
                // Settings already shows all of this in its sidebar and panes.
                if !notices.isEmpty, state.selectedSection != .settings {
                    ToolbarItem(placement: .primaryAction) {
                        Button { isPresented.toggle() } label: {
                            if needsAction {
                                Label("Setup", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            } else {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityLabel("Preparing")
                            }
                        }
                        .help(notices.map(\.message).joined(separator: "\n"))
                        .popover(isPresented: $isPresented, arrowEdge: .bottom) { list }
                    }
                }
            }
            .task(id: state.selectedSection == .overview ? pending : []) {
                // The model state settles shortly after launch.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, state.selectedSection == .overview else { return }
                // Closed once, it only comes back for something new.
                isPresented = !pending.isEmpty && (isPresented || pending != lastShown)
                lastShown = pending
            }
    }

    private var pending: [String] { notices.filter { $0.pane != nil }.map(\.message) }

    private var needsAction: Bool { !pending.isEmpty }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(notices, id: \.message) { notice in
                HStack(spacing: 12) {
                    if let pane = notice.pane {
                        Text(notice.message)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button("Open Settings") {
                            isPresented = false
                            state.openSettings(pane)
                        }
                    } else {
                        ProgressView()
                            .controlSize(.small)
                        Text(notice.message)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    private struct Notice {
        let message: String
        /// Where to fix it. Nil while Dicta is busy and there is nothing to do.
        var pane: SettingsPane?
    }

    private var notices: [Notice] {
        var notices: [Notice] = []
        if !permissions.allGranted {
            notices.append(Notice(message: "Dicta needs your permission before you can dictate.", pane: .permissions))
        }
        switch state.modelState {
        case .ready:
            break
        case let .downloading(progress):
            notices.append(Notice(message: "Downloading the transcription model… \(Int((progress * 100).rounded()))%"))
        case .preparing:
            notices.append(Notice(message: "Preparing the transcription model…"))
        case .missingAPIKey:
            notices.append(Notice(message: "Add an \(state.transcriptionProvider.displayName) API key in Settings.", pane: .transcription))
        case .notDownloaded:
            notices.append(Notice(message: "The transcription model isn't downloaded yet.", pane: .transcription))
        case let .failed(message):
            notices.append(Notice(message: message, pane: .transcription))
        }
        return notices
    }
}
