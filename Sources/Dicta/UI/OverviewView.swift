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
    @State private var stats = HistoryStore.OverviewStats()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                modelNotice

                HStack(spacing: 16) {
                    StatCard(title: "Transcriptions Today", value: "\(stats.todayTranscriptions)")
                    StatCard(title: "Words Today", value: "\(stats.todayWords)")
                }

                topWordsCard

                HStack(spacing: 16) {
                    StatCard(title: "Words per Transcription", value: "\(stats.averageWordsPerTranscription)", unit: "avg")
                    StatCard(title: "Speaking Speed", value: "\(stats.averageWordsPerMinute)", unit: "wpm")
                }

                Text("Hold \(hotkeyList) to dictate, or double-press for hands-free. Press Esc to cancel.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(24)
        }
        .task { refresh() }
        .onChange(of: store.recent) { refresh() }
    }

    /// Bound hotkeys joined for prose, e.g. "Fn / Globe or Right ⌃".
    private var hotkeyList: String {
        let names = state.hotkeySpecs.map(\.displayName)
        guard let last = names.last else { return "" }
        if names.count == 1 { return last }
        return names.dropLast().joined(separator: ", ") + " or " + last
    }

    private var topWordsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Most Used Words")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if stats.topWords.isEmpty {
                Text("Dictate a few times to see your most used words here.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            } else {
                let maxCount = stats.topWords.map(\.count).max() ?? 1
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    ForEach(Array(stats.topWords.enumerated()), id: \.element.id) { index, entry in
                        GridRow {
                            Text("\(index + 1)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .gridColumnAlignment(.trailing)
                            Text(entry.word)
                                .font(.body.weight(.medium))
                            WordBar(fraction: CGFloat(entry.count) / CGFloat(maxCount))
                            Text("\(entry.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
        }
        .cardStyle()
    }

    @ViewBuilder private var modelNotice: some View {
        switch state.modelState {
        case .ready:
            EmptyView()
        case let .downloading(progress):
            let message = progress.flatMap { $0 < 1 ? "Downloading the transcription model… \(Int(($0 * 100).rounded()))%" : nil }
                ?? "Preparing the transcription model…"
            NoticeCard(message: message, systemImage: "arrow.down.circle.dotted", tint: .secondary, showsActivity: true)
        case .notDownloaded where state.transcriptionProvider != .localParakeet:
            NoticeCard(message: "Add an \(state.transcriptionProvider.displayName) API key in Settings.", systemImage: "key.fill", tint: .orange) {
                state.selectedSection = .settings
            }
        case .notDownloaded:
            NoticeCard(message: "The transcription model isn't downloaded yet.", systemImage: "arrow.down.circle", tint: .orange) {
                state.selectedSection = .settings
            }
        case .failed:
            NoticeCard(message: "The model download failed.", systemImage: "exclamationmark.triangle.fill", tint: .yellow) {
                state.selectedSection = .settings
            }
        }
    }

    private func refresh() {
        stats = (try? store.overviewStats()) ?? HistoryStore.OverviewStats()
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    var unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .cardStyle()
    }
}

private struct WordBar: View {
    let fraction: CGFloat

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Color.dictaLavender)
                    .frame(width: max(6, proxy.size.width * fraction))
            }
        }
        .frame(height: 6)
        .frame(maxWidth: .infinity)
    }
}

private struct NoticeCard: View {
    let message: String
    let systemImage: String
    let tint: Color
    var showsActivity = false
    var actionTitle = "Open Settings"
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if showsActivity {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(tint)
            }
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
    }
}

private extension View {
    func cardStyle() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}
