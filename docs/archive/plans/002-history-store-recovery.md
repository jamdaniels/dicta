# Plan 002: Recover from a corrupt history database instead of crashing at launch

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat 962a17f..HEAD -- Sources/Dicta/History/HistoryStore.swift Sources/Dicta/App/AppState.swift Tests/DictaTests/HistoryStoreTests.swift`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none
- **Category**: bug
- **Planned at**: commit `962a17f`, 2026-07-07

## Why this matters

Dicta opens a GRDB/SQLite history database during app startup. If that open — or the subsequent migration/prune/load — throws (corrupt file, failed migration), `AppState.init` calls `fatalError`, so the app **crashes at every launch** with no recovery path. The only way out for an affected user is manually deleting a hidden file in Application Support. After this plan, a corrupt database is moved aside and a fresh one is created; in the worst case the app runs with an in-memory store for the session. Dictation (the app's core function) never dies because of history.

## Current state

Relevant files:

- `Sources/Dicta/App/AppState.swift` — the crash site (lines 94–100).
- `Sources/Dicta/History/HistoryStore.swift` — GRDB-backed store; has both a file-based and an in-memory initializer (lines 27–36).
- `Sources/Dicta/Support/AppPaths.swift` — provides `AppPaths.historyDatabaseURL` (`.../Application Support/Dicta/history.sqlite`).
- `Tests/DictaTests/HistoryStoreTests.swift` — existing Swift Testing suite for the store.

The crash site, `Sources/Dicta/App/AppState.swift:94-100`:

```swift
do {
    historyStore = try HistoryStore()
    try historyStore.prune()
    try historyStore.loadRecent()
} catch {
    fatalError("Failed to open history store: \(error)")
}
```

`historyStore` is declared as `let historyStore: HistoryStore` (line 74 of `AppState.swift`).

The store's initializers, `Sources/Dicta/History/HistoryStore.swift:27-36`:

```swift
init(url: URL = AppPaths.historyDatabaseURL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    dbQueue = try DatabaseQueue(path: url.path)
    try migrator.migrate(dbQueue)
}

init(inMemory: Bool) throws {
    dbQueue = try DatabaseQueue()
    try migrator.migrate(dbQueue)
}
```

Note: SQLite may not detect a garbage file at `DatabaseQueue(path:)` time — the error can surface at `migrator.migrate` when the schema is first read. Both are inside `init(url:)`, so "init throws" is the complete corruption signal.

Repo conventions to match:

- Logging: `AppLog.<area>.error(...)` with `privacy: .public` interpolations. `Sources/Dicta/Support/Logger.swift` is an `enum AppLog` with one `static let <area> = Logger(subsystem: subsystem, category: "<area>")` per area (`app`, `permissions`, `recording`, `transcription`, `paste`, `model`). There is no `history` logger today — add `static let history = Logger(subsystem: subsystem, category: "history")` and use it.
- Doc comments explain *why*, briefly (see the comment style in `HistoryStore.swift`).
- Tests: Swift Testing (`@Suite` / `@Test` / `#expect`) — extend `Tests/DictaTests/HistoryStoreTests.swift`.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build | `swift build` | exit 0 |
| Tests | `swift test` | exit 0, all pass |
| Tests (fallback if `swift test` fails with `no such module 'Testing'`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | exit 0, all pass |

First build in a fresh worktree fetches SwiftPM dependencies (FluidAudio, GRDB) — network access and a few minutes are expected.

## Scope

**In scope** (the only files you should modify):
- `Sources/Dicta/History/HistoryStore.swift`
- `Sources/Dicta/App/AppState.swift` (only the `init` block quoted above)
- `Sources/Dicta/Support/Logger.swift` (add the `history` logger only)
- `Tests/DictaTests/HistoryStoreTests.swift`

**Out of scope** (do NOT touch):
- `Sources/Dicta/Support/Notifications.swift` — no user notification in this plan (another in-flight plan edits that file; a "history was reset" notification is deferred, see Maintenance notes).
- The schema/migrations in `HistoryStore.migrator` — recovery must not alter migrations.
- `AppPaths.swift`, UI files.

## Git workflow

- Branch: `advisor/002-history-store-recovery`
- Short imperative commit messages matching the repo's style (e.g. "Recover from corrupt history database"). Do **not** add any `Co-Authored-By` or AI-attribution trailer.
- Do NOT push or open a PR.

## Steps

### Step 1: Add a recovering factory to `HistoryStore`

In `Sources/Dicta/History/HistoryStore.swift`, add:

```swift
/// Opens the history database, recovering from a corrupt or unopenable file
/// by moving it aside and starting fresh. History is never worth crashing
/// the app for: the last resort is an in-memory store for this session.
static func openWithRecovery(url: URL = AppPaths.historyDatabaseURL) -> HistoryStore {
    do {
        return try HistoryStore(url: url)
    } catch {
        // log the failure (see logging convention)
    }
    moveCorruptDatabaseAside(at: url)
    do {
        return try HistoryStore(url: url)
    } catch {
        // log the second failure
    }
    do {
        return try HistoryStore(inMemory: true)
    } catch {
        // In-memory SQLite creation cannot realistically fail; if it does,
        // nothing about the process is trustworthy.
        fatalError("Failed to open in-memory history store: \(error)")
    }
}
```

And a private helper that renames the database file plus its SQLite sidecars so a fresh database can be created (and the corrupt one is preserved for inspection rather than deleted):

```swift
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
```

Fill in the `// log` comments with real log calls per the logging convention in "Current state".

**Verify**: `swift build` → exit 0.

### Step 2: Use it in `AppState.init` and stop crashing on prune/load

Replace the `do/catch fatalError` block quoted in "Current state" (`AppState.swift:94-100`) with:

```swift
historyStore = HistoryStore.openWithRecovery()
do {
    try historyStore.prune()
    try historyStore.loadRecent()
} catch {
    AppLog.history.error("history prune/load failed: \(String(describing: error), privacy: .public)")
}
```

A failed prune or initial load degrades the history view; it must not prevent launch.

**Verify**: `swift build` → exit 0.

### Step 3: Tests

Add to `Tests/DictaTests/HistoryStoreTests.swift` (see Test plan).

**Verify**: `swift test` (with the `DEVELOPER_DIR` fallback if needed) → exit 0, new tests passing.

## Test plan

New tests in `Tests/DictaTests/HistoryStoreTests.swift`, following the file's existing style. Use a unique temp directory per test (`FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)`) so tests never touch the real Application Support path:

1. **Recovery from garbage file**: write non-SQLite bytes (e.g. `Data("not a database".utf8)`) to `<tmp>/history.sqlite`, call `HistoryStore.openWithRecovery(url:)`, then `insert`/`fetchRecent` works on the returned store.
2. **Corrupt file preserved**: after test 1's recovery, the temp directory contains a file whose name starts with `history.sqlite.corrupt-` and the original garbage bytes are in it.
3. **Healthy path untouched**: `openWithRecovery` on a URL whose store was just created normally (insert a row via `HistoryStore(url:)` first) returns a store that still contains the row, and no `*.corrupt-*` file exists in the directory.

Verification: `swift test` → all pass, including 3 new tests.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `swift test` (or the `DEVELOPER_DIR` variant) exits 0, including 3 new recovery tests
- [ ] `grep -n "fatalError" Sources/Dicta/App/AppState.swift` returns no matches
- [ ] `grep -c "fatalError" Sources/Dicta/History/HistoryStore.swift` returns 1 (only the unreachable in-memory case)
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated (skip if your reviewer maintains the index)

## STOP conditions

Stop and report back (do not improvise) if:

- The excerpts under "Current state" don't match the live code (drift since `962a17f`).
- A garbage file at the database path does **not** make `HistoryStore(url:)` throw (test 1 can't be written as specified) — report what actually happens instead of redesigning the recovery.
- `swift build` or `swift test` fails twice after a reasonable fix attempt.
- The change appears to require touching migrations, `Notifications.swift`, or any UI file.

## Maintenance notes

- Deferred: a user-facing notification ("Your dictation history was reset due to a corrupted database"). Plan 001 edits `Notifications.swift` concurrently; add the notification in a follow-up to avoid a conflict. The moved-aside `*.corrupt-*` files are never cleaned up — acceptable (rare event, preserves evidence), but a future janitor could prune them.
- Reviewer should scrutinize: recovery must never delete data (only rename), and the WAL/SHM sidecars must move with the main file — a stale `-wal` next to a fresh database corrupts it again.
