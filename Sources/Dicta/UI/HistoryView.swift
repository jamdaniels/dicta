import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HistoryList(store: state.historyStore, player: state.recordingPlayer)
    }
}

private struct HistoryList: View {
    @ObservedObject var store: HistoryStore
    let player: RecordingPlayer
    @State private var searchText = ""
    @State private var searchResults: [Transcript] = []

    private var query: String {
        searchText.trimmingCharacters(in: .whitespaces)
    }

    private var displayed: [Transcript] {
        query.isEmpty ? store.recent : searchResults
    }

    var body: some View {
        Group {
            if store.recent.isEmpty {
                ContentUnavailableView(
                    "No History",
                    systemImage: "text.bubble",
                    description: Text("Completed dictations will appear here.")
                )
            } else if displayed.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(displayed) { transcript in
                            TranscriptCard(transcript: transcript, store: store, player: player)
                        }
                        if store.hasMore, query.isEmpty {
                            Button("Load More") {
                                try? store.loadMore()
                            }
                            .controlSize(.large)
                            .padding(.top, 6)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search history")
        .task { try? store.loadRecent() }
        .onDisappear { player.stop() }
        .onChange(of: query) { refreshSearch() }
        .onChange(of: store.recent) { refreshSearch() }
    }

    private func refreshSearch() {
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        searchResults = (try? store.search(matching: query)) ?? []
    }
}

private enum TranscriptDisplayVersion {
    case cleanedUp
    case raw
}

private struct TranscriptCard: View {
    let transcript: Transcript
    let store: HistoryStore
    @ObservedObject var player: RecordingPlayer
    @State private var isHovering = false
    @State private var isExpanded = false
    @State private var displayVersion: TranscriptDisplayVersion = .cleanedUp

    private var hasMultipleVersions: Bool {
        transcript.rawText?.isEmpty == false
    }

    private var displayedText: String {
        switch displayVersion {
        case .cleanedUp:
            transcript.text
        case .raw:
            transcript.rawText ?? transcript.text
        }
    }

    private var displayedWordCount: Int {
        displayVersion == .cleanedUp ? transcript.wordCount : Transcript.countWords(in: displayedText)
    }

    private var recordingURL: URL? {
        store.recordingURL(for: transcript)
    }

    private var isPlaying: Bool {
        recordingURL != nil && player.playingURL == recordingURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(transcript.createdAt, format: .relative(presentation: .named))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(displayedWordCount == 1 ? "1 word" : "\(displayedWordCount) words")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                if let recordingURL {
                    PlayButton(isPlaying: isPlaying) { player.toggle(recordingURL) }
                        .opacity(isHovering || isPlaying ? 1 : 0)
                }
                CopyButton { store.copy(text: displayedText) }
                    .opacity(isHovering ? 1 : 0)
                if hasMultipleVersions {
                    Picker("Version", selection: $displayVersion) {
                        Text("Clean").tag(TranscriptDisplayVersion.cleanedUp)
                        Text("Raw").tag(TranscriptDisplayVersion.raw)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .fixedSize()
                }
            }
            // Selection on truncated text triggers a macOS bug where the full
            // string renders over neighboring cards, so only enable it expanded.
            if isExpanded {
                Text(displayedText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(displayedText)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator.opacity(isHovering ? 0.6 : 0), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.2)) { isExpanded.toggle() }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovering = hovering }
        }
        .contextMenu {
            Button("Copy") { store.copy(text: displayedText) }
        }
        .onChange(of: hasMultipleVersions) {
            if !hasMultipleVersions {
                displayVersion = .cleanedUp
            }
        }
    }
}

private struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .help(isPlaying ? "Stop" : "Play recording")
        .accessibilityLabel(isPlaying ? "Stop" : "Play recording")
    }
}

private struct CopyButton: View {
    let action: () -> Void
    @State private var showingCheckmark = false
    @State private var revertTask: Task<Void, Never>?

    var body: some View {
        Button {
            action()
            withAnimation(.easeOut(duration: 0.05)) { showingCheckmark = true }
            revertTask?.cancel()
            revertTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.05)) { showingCheckmark = false }
            }
        } label: {
            Image(systemName: showingCheckmark ? "checkmark" : "square.on.square")
                .contentTransition(.opacity)
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .help("Copy transcript")
    }
}
