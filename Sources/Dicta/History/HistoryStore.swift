import Combine
import Foundation
import GRDB

final class HistoryStore: ObservableObject {
    struct DayTotal: Identifiable, Equatable {
        /// Start of the day.
        let date: Date
        let words: Int
        var id: Date { date }
    }

    struct OverviewStats: Equatable {
        /// Average typing speed that "time saved" is measured against.
        static let typingWordsPerMinute = 40.0

        /// Every day of the history window, oldest first and ending today.
        var days: [DayTotal] = []
        var todayTranscriptions = 0
        var speakingTime: TimeInterval = 0

        var totalWords: Int { days.reduce(0) { $0 + $1.words } }
        var todayWords: Int { days.last?.words ?? 0 }
        var wordsPerMinute: Int {
            speakingTime > 0 ? Int((Double(totalWords) / (speakingTime / 60)).rounded()) : 0
        }
        var typingTime: TimeInterval { Double(totalWords) / Self.typingWordsPerMinute * 60 }
        var timeSaved: TimeInterval { max(0, typingTime - speakingTime) }
    }

    private struct StatsEntry: Decodable, FetchableRecord {
        let createdAt: Date
        let wordCount: Int
        let durationSec: Double
    }

    /// Older transcripts are pruned, so this is also all the overview can show.
    static let retentionDays = 30
    static let pageSize = 25

    let recordingsDirectory: URL
    private let databaseURL: URL?
    private let isInMemory: Bool
    private let dbQueue: DatabaseQueue
    private var loadedLimit = HistoryStore.pageSize
    @Published private(set) var recent: [Transcript] = []
    @Published private(set) var hasMore = false
    /// Non-nil when the database couldn't be opened normally at launch.
    let openWarning: String?

    init(url: URL = AppPaths.historyDatabaseURL, openWarning: String? = nil) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.excludeFromBackups(directory)
        databaseURL = url
        isInMemory = false
        self.openWarning = openWarning
        recordingsDirectory = Self.recordingsDirectory(besides: url)
        var configuration = Configuration()
        // Overwrite deleted transcripts instead of leaving them in free space.
        configuration.prepareDatabase { try $0.execute(sql: "PRAGMA secure_delete = ON") }
        dbQueue = try DatabaseQueue(path: url.path, configuration: configuration)
        try migrator.migrate(dbQueue)
    }

    /// `url` is the database that couldn't be opened, so that deleting the
    /// history still covers its files.
    init(inMemoryInsteadOf url: URL? = nil, openWarning: String? = nil) throws {
        databaseURL = url
        isInMemory = true
        self.openWarning = openWarning
        recordingsDirectory = url.map(Self.recordingsDirectory) ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("Dicta-Recordings-\(UUID().uuidString)", isDirectory: true)
        dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue)
    }

    /// Backups would keep dictations that were deleted here.
    private static func excludeFromBackups(_ directory: URL) {
        var directory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try directory.setResourceValues(values)
        } catch {
            AppLog.history.error("excluding history from backups failed: \(String(describing: error), privacy: .public)")
        }
    }

    private static func recordingsDirectory(besides url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("Recordings", isDirectory: true)
    }

    /// Opens the history database, recovering from a corrupt file by moving it
    /// aside and starting fresh. Non-corruption errors (such as a lock from
    /// another process) leave the file untouched and fall back to an in-memory
    /// store for this session.
    static func openWithRecovery(url: URL = AppPaths.historyDatabaseURL) -> HistoryStore {
        do {
            return try HistoryStore(url: url)
        } catch {
            guard isCorruptionError(error) else {
                AppLog.history.error("history database open failed, leaving file in place and falling back to in-memory: \(String(describing: error), privacy: .public)")
                return openInMemory(
                    insteadOf: url,
                    warning: "History couldn't be opened. New dictations won't be saved this session."
                )
            }
            AppLog.history.error("history database is corrupt, moving it aside: \(String(describing: error), privacy: .public)")
        }
        moveCorruptDatabaseAside(at: url)
        do {
            return try HistoryStore(
                url: url,
                openWarning: "Previous history was damaged and couldn't be opened."
            )
        } catch {
            AppLog.history.error("fresh history database failed too, falling back to in-memory: \(String(describing: error), privacy: .public)")
        }
        return openInMemory(
            insteadOf: url,
            warning: "History couldn't be opened. New dictations won't be saved this session."
        )
    }

    private static func isCorruptionError(_ error: Error) -> Bool {
        guard let dbError = error as? DatabaseError else { return false }
        return dbError.resultCode == .SQLITE_CORRUPT || dbError.resultCode == .SQLITE_NOTADB
    }

    private static func openInMemory(insteadOf url: URL, warning: String) -> HistoryStore {
        do {
            return try HistoryStore(inMemoryInsteadOf: url, openWarning: warning)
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
        for candidate in [url.path, url.path + "-journal", url.path + "-wal", url.path + "-shm"] {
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

    func insert(
        text: String,
        rawText: String? = nil,
        durationSec: Double,
        audioFileName: String? = nil,
        createdAt: Date = Date()
    ) throws {
        try dbQueue.write { db in
            try Transcript(
                createdAt: createdAt,
                text: text,
                rawText: rawText,
                durationSec: durationSec,
                audioFileName: audioFileName
            ).insert(db)
        }
        try loadRecent()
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
        pruneFiles(before: cutoff)
        try loadRecent()
    }

    /// Everything, including databases that were moved aside as corrupt.
    func deleteAll() throws {
        _ = try dbQueue.write { db in try Transcript.deleteAll(db) }
        loadedLimit = Self.pageSize
        try loadRecent()
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: recordingsDirectory.path) {
            try fileManager.removeItem(at: recordingsDirectory)
        }
        for file in try unusedDatabaseFiles(includeLiveWhenInMemory: true) {
            try fileManager.removeItem(at: file)
        }
    }

    /// Databases that were moved aside as corrupt, and optionally the one that
    /// this in-memory store replaces.
    private func unusedDatabaseFiles(includeLiveWhenInMemory: Bool) throws -> [URL] {
        guard let databaseURL else { return [] }
        let directory = databaseURL.deletingLastPathComponent()
        return try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter {
                $0.hasPrefix(databaseURL.lastPathComponent)
                    && ($0.contains(".corrupt-") || (includeLiveWhenInMemory && isInMemory))
            }
            .map { directory.appendingPathComponent($0) }
    }

    /// Goes by file date rather than by row, so recordings that lost their row
    /// (e.g. after a database recovery) are cleaned up too. A database last
    /// written before the cutoff holds nothing newer.
    private func pruneFiles(before cutoff: Date) {
        let recordings = (try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for file in recordings + ((try? unusedDatabaseFiles(includeLiveWhenInMemory: false)) ?? []) {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    func recordingURL(for transcript: Transcript) -> URL? {
        transcript.audioFileName.map { recordingsDirectory.appendingPathComponent($0) }
    }

    func overviewStats(now: Date = Date(), calendar: Calendar = .current) throws -> OverviewStats {
        let today = calendar.startOfDay(for: now)
        // Only the columns needed here, so long texts aren't loaded.
        let entries = try dbQueue.read { db in
            try Transcript
                .select(Column("createdAt"), Column("wordCount"), Column("durationSec"))
                .asRequest(of: StatsEntry.self)
                .fetchAll(db)
        }
        let byDay = Dictionary(grouping: entries) {
            calendar.startOfDay(for: $0.createdAt)
        }
        var stats = OverviewStats(todayTranscriptions: byDay[today]?.count ?? 0)
        for daysAgo in (0..<Self.retentionDays).reversed() {
            guard let shifted = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { continue }
            let date = calendar.startOfDay(for: shifted)
            let transcripts = byDay[date] ?? []
            stats.days.append(DayTotal(date: date, words: transcripts.reduce(0) { $0 + $1.wordCount }))
            stats.speakingTime += transcripts.reduce(0) { $0 + $1.durationSec }
        }
        return stats
    }
}
