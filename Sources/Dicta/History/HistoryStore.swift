import AppKit
import Foundation
import GRDB

final class HistoryStore: ObservableObject {
    struct DayTotal: Identifiable, Equatable {
        /// Start of the day.
        let date: Date
        var words = 0
        var id: Date { date }
    }

    struct OverviewStats: Equatable {
        /// Average typing speed that "time saved" is measured against.
        static let typingWordsPerMinute = 40.0

        /// Every day of the history window, oldest first and ending today.
        var days: [DayTotal] = []
        var todayTranscriptions = 0
        var totalWords = 0
        var speakingTime: TimeInterval = 0

        var todayWords: Int { days.last?.words ?? 0 }
        var wordsPerMinute: Int {
            speakingTime > 0 ? Int((Double(totalWords) / (speakingTime / 60)).rounded()) : 0
        }
        var typingTime: TimeInterval { Double(totalWords) / Self.typingWordsPerMinute * 60 }
        var timeSaved: TimeInterval { max(0, typingTime - speakingTime) }
    }

    /// Older transcripts are pruned, so this is also all the overview can show.
    static let retentionDays = 30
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

    /// Pages in everything back to `day` and returns that day's latest transcript.
    func loadLatest(on day: Date, calendar: Calendar = .current) throws -> Transcript? {
        let start = calendar.startOfDay(for: day)
        let count = try dbQueue.read { db in
            try Transcript.filter(Column("createdAt") >= start).fetchCount(db)
        }
        loadedLimit = max(loadedLimit, count)
        try loadRecent()
        return recent.first { calendar.isDate($0.createdAt, inSameDayAs: day) }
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
        let cutoff = calendar.date(byAdding: .day, value: -Self.retentionDays, to: now)
            ?? now.addingTimeInterval(-Double(Self.retentionDays) * 24 * 60 * 60)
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
        let today = calendar.startOfDay(for: now)
        var stats = OverviewStats()
        stats.days = (0..<Self.retentionDays).reversed().compactMap { daysAgo in
            calendar.date(byAdding: .day, value: -daysAgo, to: today).map { DayTotal(date: $0) }
        }
        let indexByDay = Dictionary(uniqueKeysWithValues: stats.days.enumerated().map { ($0.element.date, $0.offset) })
        for transcript in try dbQueue.read({ try Transcript.fetchAll($0) }) {
            let day = calendar.startOfDay(for: transcript.createdAt)
            guard let index = indexByDay[day] else { continue }
            stats.days[index].words += transcript.wordCount
            stats.totalWords += transcript.wordCount
            stats.speakingTime += transcript.durationSec
            if day == today { stats.todayTranscriptions += 1 }
        }
        return stats
    }

    func copy(_ transcript: Transcript) {
        copy(text: transcript.text)
    }

    func copy(text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
