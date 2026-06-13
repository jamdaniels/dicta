import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HistoryList(store: state.historyStore)
    }
}

private struct HistoryList: View {
    @ObservedObject var store: HistoryStore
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
                            TranscriptCard(transcript: transcript, store: store)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(transcript.createdAt, format: .relative(presentation: .named))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("\(displayedWordCount) words")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                if hasMultipleVersions {
                    TranscriptVersionBadges(selection: $displayVersion)
                }
                Spacer()
                CopyButton { store.copy(text: displayedText) }
                    .opacity(isHovering ? 1 : 0)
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

private struct TranscriptVersionBadges: View {
    @Binding var selection: TranscriptDisplayVersion

    var body: some View {
        HStack(spacing: 5) {
            versionButton("clean", version: .cleanedUp)
            versionButton("raw", version: .raw)
        }
    }

    private func versionButton(_ title: String, version: TranscriptDisplayVersion) -> some View {
        let isSelected = selection == version
        return Button {
            selection = version
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? .secondary : .tertiary)
                .lineLimit(1)
                .padding(.horizontal, 2)
                .padding(.vertical, 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show \(title.lowercased()) transcript")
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
