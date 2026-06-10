import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HistoryList(store: state.historyStore)
    }
}

private struct HistoryList: View {
    @ObservedObject var store: HistoryStore

    var body: some View {
        Group {
            if store.recent.isEmpty {
                ContentUnavailableView(
                    "No History",
                    systemImage: "text.bubble",
                    description: Text("Completed dictations will appear here.")
                )
            } else {
                List(store.recent) { transcript in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(transcript.createdAt, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(transcript.wordCount) words")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button {
                                store.copy(transcript)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help("Copy transcript")
                        }
                        Text(transcript.text)
                            .lineLimit(3)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 4)
                    .contextMenu {
                        Button("Copy") { store.copy(transcript) }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .task { try? store.loadRecent() }
    }
}
