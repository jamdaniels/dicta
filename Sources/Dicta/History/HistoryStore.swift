import AppKit
import Foundation
import GRDB

final class HistoryStore: ObservableObject {
    struct TopWord: Identifiable, Equatable {
        let word: String
        let count: Int
        var id: String { word }
    }

    struct OverviewStats: Equatable {
        var todayTranscriptions = 0
        var todayWords = 0
        var averageWordsPerTranscription = 0
        var averageWordsPerMinute = 0
        var topWords: [TopWord] = []
    }

    static let pageSize = 25

    let recordingsDirectory: URL
    private let dbQueue: DatabaseQueue
    private var loadedLimit = HistoryStore.pageSize
    @Published private(set) var recent: [Transcript] = []
    @Published private(set) var hasMore = false

    init(url: URL = AppPaths.historyDatabaseURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        recordingsDirectory = url.deletingLastPathComponent().appendingPathComponent("Recordings", isDirectory: true)
        dbQueue = try DatabaseQueue(path: url.path)
        try migrator.migrate(dbQueue)
    }

    init(inMemory: Bool) throws {
        recordingsDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Dicta-Recordings-\(UUID().uuidString)", isDirectory: true)
        dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue)
    }

    /// Opens the history database, recovering from a corrupt or unopenable file
    /// by moving it aside and starting fresh. History is never worth crashing
    /// the app for: the last resort is an in-memory store for this session.
    static func openWithRecovery(url: URL = AppPaths.historyDatabaseURL) -> HistoryStore {
        do {
            return try HistoryStore(url: url)
        } catch {
            AppLog.history.error("history database open failed, moving it aside: \(String(describing: error), privacy: .public)")
        }
        moveCorruptDatabaseAside(at: url)
        do {
            return try HistoryStore(url: url)
        } catch {
            AppLog.history.error("fresh history database failed too, falling back to in-memory: \(String(describing: error), privacy: .public)")
        }
        do {
            return try HistoryStore(inMemory: true)
        } catch {
            // In-memory SQLite creation cannot realistically fail; if it does,
            // nothing about the process is trustworthy.
            fatalError("Failed to open in-memory history store: \(error)")
        }
    }

    /// Renames the database file and its SQLite sidecars so a fresh database
    /// can be created; the corrupt one is preserved for inspection.
    private static func moveCorruptDatabaseAside(at url: URL) {
        let suffix = ".corrupt-\(Int(Date().timeIntervalSince1970))"
        for candidate in [url.path, url.path + "-wal", url.path + "-shm"] {
            guard FileManager.default.fileExists(atPath: candidate) else { continue }
            try? FileManager.default.moveItem(
                atPath: candidate,
                toPath: candidate + suffix
            )
        }
    }

    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("createTranscripts") { db in
            try db.create(table: "transcripts") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("createdAt", .datetime).notNull().indexed()
                table.column("text", .text).notNull()
                table.column("wordCount", .integer).notNull()
                table.column("durationSec", .double).notNull()
            }
        }
        migrator.registerMigration("addRawTextToTranscripts") { db in
            try db.alter(table: "transcripts") { table in
                table.add(column: "rawText", .text)
            }
        }
        migrator.registerMigration("addAudioFileNameToTranscripts") { db in
            try db.alter(table: "transcripts") { table in
                table.add(column: "audioFileName", .text)
            }
        }
        return migrator
    }

    @discardableResult
    func insert(
        text: String,
        rawText: String? = nil,
        durationSec: Double,
        audioFileName: String? = nil,
        createdAt: Date = Date()
    ) throws -> Transcript {
        let inserted = try dbQueue.write { db -> Transcript in
            let transcript = Transcript(
                createdAt: createdAt,
                text: text,
                rawText: rawText,
                durationSec: durationSec,
                audioFileName: audioFileName
            )
            try transcript.insert(db)
            return transcript
        }
        try loadRecent()
        return inserted
    }

    func fetchRecent(limit: Int = 100) throws -> [Transcript] {
        try dbQueue.read { db in
            try Transcript
                .order(Column("createdAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// Reloads up to the currently paged-in limit; one extra row tells us
    /// whether a "Load More" page exists without a separate COUNT query.
    func loadRecent() throws {
        var rows = try fetchRecent(limit: loadedLimit + 1)
        hasMore = rows.count > loadedLimit
        if hasMore { rows.removeLast() }
        recent = rows
    }

    func loadMore() throws {
        loadedLimit += Self.pageSize
        try loadRecent()
    }

    /// Searches every stored transcript, not just the paged-in ones. Filtering
    /// in Swift keeps the Unicode-aware case folding that SQLite's LIKE lacks;
    /// the 30-day prune keeps the full fetch small.
    func search(matching query: String) throws -> [Transcript] {
        try dbQueue.read { db in
            try Transcript.order(Column("createdAt").desc).fetchAll(db)
        }
        .filter {
            $0.text.localizedCaseInsensitiveContains(query)
                || ($0.rawText?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    func prune(now: Date = Date(), calendar: Calendar = .current) throws {
        let cutoff = calendar.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 24 * 60 * 60)
        _ = try dbQueue.write { db in
            try Transcript.filter(Column("createdAt") < cutoff).deleteAll(db)
        }
        pruneRecordings(before: cutoff)
        try loadRecent()
    }

    /// Goes by file date rather than by row, so recordings that lost their row
    /// (e.g. after a database recovery) are cleaned up too.
    private func pruneRecordings(before cutoff: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for file in files {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    func recordingURL(for transcript: Transcript) -> URL? {
        transcript.audioFileName.map { recordingsDirectory.appendingPathComponent($0) }
    }

    func todayWordCount(now: Date = Date(), calendar: Calendar = .current) throws -> Int {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 60 * 60)
        return try dbQueue.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(SUM(wordCount), 0) FROM transcripts WHERE createdAt >= ? AND createdAt < ?",
                arguments: [start, end]
            ) ?? 0
        }
    }

    func overviewStats(now: Date = Date(), calendar: Calendar = .current) throws -> OverviewStats {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 60 * 60)
        return try dbQueue.read { db in
            let today = try Row.fetchOne(
                db,
                sql: "SELECT COUNT(*) AS count, COALESCE(SUM(wordCount), 0) AS words FROM transcripts WHERE createdAt >= ? AND createdAt < ?",
                arguments: [start, end]
            )
            let totals = try Row.fetchOne(
                db,
                sql: "SELECT COUNT(*) AS count, COALESCE(SUM(wordCount), 0) AS words, COALESCE(SUM(durationSec), 0) AS duration FROM transcripts"
            )
            let totalCount: Int = totals?["count"] ?? 0
            let totalWords: Int = totals?["words"] ?? 0
            let totalDuration: Double = totals?["duration"] ?? 0
            let texts = try String.fetchAll(db, sql: "SELECT text FROM transcripts")
            return OverviewStats(
                todayTranscriptions: today?["count"] ?? 0,
                todayWords: today?["words"] ?? 0,
                averageWordsPerTranscription: totalCount > 0
                    ? Int((Double(totalWords) / Double(totalCount)).rounded())
                    : 0,
                averageWordsPerMinute: totalDuration > 0
                    ? Int((Double(totalWords) / (totalDuration / 60)).rounded())
                    : 0,
                topWords: Self.topWords(in: texts)
            )
        }
    }

    static func topWords(in texts: [String], limit: Int = 5) -> [TopWord] {
        var counts: [String: Int] = [:]
        for text in texts {
            let normalized = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            for token in normalized.split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
                let word = token.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                guard word.count >= 3, !Self.stopWords.contains(word) else { continue }
                counts[word, default: 0] += 1
            }
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map { TopWord(word: $0.key, count: $0.value) }
    }

    // Function words and contractions excluded from "most used words"; tokens
    // shorter than three letters are already filtered out in topWords(in:limit:).
    private static let stopWords: Set<String> = [
        "the", "and", "that", "this", "with", "for", "you", "your", "are", "was", "were",
        "but", "not", "have", "has", "had", "can", "will", "would", "could", "should",
        "just", "like", "what", "when", "where", "which", "who", "how", "all", "any",
        "also", "there", "their", "they", "them", "then", "than", "its", "from", "out",
        "about", "into", "over", "some", "such", "only", "very", "our", "his", "her",
        "him", "she", "does", "did", "done", "been", "being", "because", "here", "these",
        "those", "after", "before", "between", "each", "other", "more", "most", "off",
        "too", "why", "while", "since", "until", "again", "once", "during", "against",
        "both", "few", "own", "same", "through", "down", "above", "below", "under",
        "get", "got", "let", "yes", "yeah", "okay",
        "it's", "i'm", "that's", "don't", "you're", "we're", "they're", "there's",
        "can't", "didn't", "doesn't", "isn't", "wasn't", "won't", "i'll", "we'll",
        "you'll", "he's", "she's", "what's", "let's", "i've", "you've", "we've",
    ]

    func copy(_ transcript: Transcript) {
        copy(text: transcript.text)
    }

    func copy(text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
