import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("History")
                .font(.largeTitle.weight(.semibold))

            if state.historyStore.recent.isEmpty {
                ContentUnavailableView(
                    "No History",
                    systemImage: "text.bubble",
                    description: Text("Completed dictations will appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(state.historyStore.recent) { transcript in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(transcript.createdAt, style: .relative)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(transcript.wordCount) words")
                                    .foregroundStyle(.secondary)
                                Button {
                                    state.historyStore.copy(transcript)
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                            }
                            Text(transcript.text)
                                .lineLimit(3)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .listStyle(.inset)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { try? state.historyStore.loadRecent() }
    }
}
