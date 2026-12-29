#if DEBUG
import Foundation

/// Made-up dictations for looking at the Overview, kept in memory only. Start
/// Dicta Dev with `-mockHistory YES` to see them instead of its own history.
enum MockHistory {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "mockHistory") }

    /// Words per day, from today backwards.
    private static let wordsPerDay = [
        1_830, 0, 2_600, 5_400, 9_300, 1_200, 3_100, 700, 0, 0, 6_200, 2_900, 4_100, 800, 5_900,
        0, 350, 2_300, 7_400, 1_600, 2_050, 480, 0, 5_100, 3_700, 940, 9_800, 2_200, 5_600, 1_300,
    ]
    private static let sentences = """
        Can we move the project review to Thursday afternoon? I'd like to go through the new layout with everyone \
        first. The search feels much faster now, and the only thing left is the empty state, which still needs a \
        short explanation and maybe a small picture. If Thursday doesn't work for you, Friday morning is fine too.
        """

    static func makeStore() throws -> HistoryStore {
        let now = Date()
        let calendar = Calendar.current
        let store = try HistoryStore(inMemoryInsteadOf: nil)
        let words = sentences.split(separator: " ")
        for (daysAgo, total) in wordsPerDay.enumerated() {
            guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) else { continue }
            var remaining = total
            var minutesAgo = 0
            while remaining > 0 {
                // A few long ones instead of hundreds.
                let count = daysAgo == 0 ? min(remaining, words.count) : min(remaining, 800)
                let text = (0..<count).map { words[$0 % words.count] }.joined(separator: " ")
                let createdAt = max(day.addingTimeInterval(Double(-minutesAgo * 60)), calendar.startOfDay(for: day))
                try store.insert(Transcript(createdAt: createdAt, text: text, durationSec: Double(count) / 144 * 60))
                remaining -= count
                minutesAgo += 5
            }
        }
        return store
    }
}
#endif
