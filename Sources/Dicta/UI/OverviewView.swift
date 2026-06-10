import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        OverviewContent(state: state, store: state.historyStore)
    }
}

private struct OverviewContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: HistoryStore
    @State private var todayWords = 0
    @State private var totals: [(Date, Int)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Today")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("\(todayWords)")
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .contentTransition(.numericText())
                    Text("words dictated")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                statusView
                    .font(.callout)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Last 7 Days")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                chart
            }

            Spacer()

            Text("Hold \(state.hotkeySpec.displayName) to dictate, or double-press for hands-free. Press Esc to cancel.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { refresh() }
        .onChange(of: store.recent) { refresh() }
    }

    private var chart: some View {
        let maxCount = max(totals.map(\.1).max() ?? 1, 1)
        return HStack(alignment: .bottom, spacing: 12) {
            ForEach(Array(totals.enumerated()), id: \.offset) { _, item in
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(item.1 > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: 28, height: max(4, CGFloat(item.1) / CGFloat(maxCount) * 110))
                    Text(item.0, format: .dateTime.weekday(.narrow))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 140, alignment: .bottom)
    }

    @ViewBuilder private var statusView: some View {
        switch state.recordingState {
        case .idle:
            switch state.modelState {
            case .notDownloaded:
                Button {
                    state.selectedSection = .settings
                } label: {
                    Label("Model not downloaded — open Settings", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.link)
            case .downloading:
                Label("Preparing model…", systemImage: "arrow.down.circle.dotted")
                    .foregroundStyle(.secondary)
            case .failed:
                Button {
                    state.selectedSection = .settings
                } label: {
                    Label("Model download failed — open Settings", systemImage: "exclamationmark.triangle.fill")
                }
                .buttonStyle(.link)
            case .ready:
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case .recording:
            Label("Recording", systemImage: "waveform")
                .foregroundStyle(.red)
        case .transcribing:
            Label("Transcribing", systemImage: "text.bubble")
                .foregroundStyle(.orange)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .lineLimit(2)
        }
    }

    private func refresh() {
        todayWords = (try? store.todayWordCount()) ?? 0
        totals = (try? store.lastSevenDailyTotals()) ?? []
    }
}
