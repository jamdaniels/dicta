# Plan 001: Make the xAI→local fallback safe and tested

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat 962a17f..HEAD -- Sources/Dicta/App/AppState.swift Sources/Dicta/Transcription Sources/Dicta/Support/Notifications.swift Tests/DictaTests`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: M
- **Risk**: LOW
- **Depends on**: none
- **Category**: bug (+ tests)
- **Planned at**: commit `962a17f`, 2026-07-07

## Why this matters

Dicta is a macOS dictation app. When the user selects the cloud "xAI" transcription provider and the xAI request fails for **any** reason, the app silently falls back to the local Parakeet model. Two things are wrong with that today:

1. If the local model was never downloaded, the fallback awaits a **~600 MB model download inline in the dictation** — the pill UI shows "transcribing" while the user's dictation hangs for minutes with no explanation.
2. Auth failures (rejected or missing API key) are swallowed by the fallback, so the user is **never told their xAI key is broken** and keeps silently using the local model.

After this plan: the fallback only happens when the local model is already on disk (never triggers a download mid-dictation); if the model isn't downloaded, the user sees the real xAI error; and when the failure was an API-key problem, a notification tells the user even though the fallback succeeded. The decision logic lives in a small pure policy type with unit tests, matching how this repo tests everything else.

## Current state

Relevant files:

- `Sources/Dicta/App/AppState.swift` — `@MainActor` app orchestrator; contains the fallback (lines 474–499).
- `Sources/Dicta/Transcription/XAITranscriber.swift` — cloud transcriber; defines `XAITranscriberError` (lines 11–20).
- `Sources/Dicta/Transcription/Transcriber.swift` — `Transcriber` protocol + `TranscriptionResult`.
- `Sources/Dicta/Support/Notifications.swift` — `AppNotification` enum for user notifications.
- `Tests/DictaTests/` — Swift Testing suites (`@Suite` / `@Test` / `#expect`).

The fallback as it exists today, `Sources/Dicta/App/AppState.swift:474-499`:

```swift
private func transcribeWithSelectedProvider(samples: [Float]) async throws -> TranscriptionResult {
    switch transcriptionProvider {
    case .localParakeet:
        return try await transcribeWithLocalParakeet(samples: samples)
    case .xai:
        do {
            return try await currentTranscriber()
                .transcribeResult(samples: samples)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            AppLog.transcription.error("xAI transcription failed, falling back to local Parakeet: \(String(describing: error), privacy: .public)")
            return try await transcribeWithLocalParakeet(samples: samples)
        }
    }
}

private func transcribeWithLocalParakeet(samples: [Float]) async throws -> TranscriptionResult {
    let isModelDownloaded = await localTranscriber.isModelDownloaded()
    if modelState != .ready || !isModelDownloaded {
        // Route a missing model through the shared download task so Settings
        // shows progress instead of the app silently stalling.
        await startLocalModelDownload().value
    }
    return try await localTranscriber.transcribeResult(samples: samples)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}
```

The bug: the `catch` branch calls `transcribeWithLocalParakeet`, which awaits `startLocalModelDownload().value` — a full model download — when the model isn't on disk. And the `catch` treats an auth failure identically to a network blip.

`XAITranscriberError` (`Sources/Dicta/Transcription/XAITranscriber.swift:11-20`):

```swift
enum XAITranscriberError: Error {
    case missingAPIKey
    case rejectedAPIKey
    case rateLimited
    case badRequest
    case serverError
    case network(Error)
    case invalidResponse
    case emptyTranscript
}
```

Note it is **not** `Equatable` (the `network(Error)` payload) — that is why the policy below takes plain `Bool` inputs instead of the error itself.

`AppNotification` (`Sources/Dicta/Support/Notifications.swift`, whole file is 15 lines):

```swift
enum AppNotification {
    static func requestAuthorization() { ... }

    static func secureInputBlockedInsertion() {
        let content = UNMutableNotificationContent()
        content.title = "Dicta copied the transcript"
        content.body = "Secure input blocked automatic insertion. The transcript is on your clipboard."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
```

Repo conventions to match:

- Decision logic is extracted into small pure structs with an output the caller applies — see `PastePolicy` in `Sources/Dicta/Paste/PasteService.swift:14-22` and `AudioRecorderPolicy` in `Sources/Dicta/Audio/AudioRecorder.swift:6-22`. Match that shape.
- Tests use Swift Testing: `@Suite struct XTests { @Test func name() { #expect(...) } }` — see `Tests/DictaTests/HotkeyEngineTests.swift` for the pattern.
- Doc comments explain *why*, sparingly. Match existing comment density.
- `AppLog.transcription` is the logger for this area (see existing call sites in the excerpt above).

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build | `swift build` | exit 0 |
| Tests | `swift test` | exit 0, all pass |
| Tests (fallback if `swift test` fails with `no such module 'Testing'`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | exit 0, all pass |

First build in a fresh worktree fetches SwiftPM dependencies (FluidAudio, GRDB) — network access and a few minutes are expected.

## Scope

**In scope** (the only files you should modify/create):
- `Sources/Dicta/Transcription/TranscriptionFallbackPolicy.swift` (create)
- `Sources/Dicta/Transcription/XAITranscriber.swift` (add one small extension only)
- `Sources/Dicta/App/AppState.swift` (only `transcribeWithSelectedProvider`)
- `Sources/Dicta/Support/Notifications.swift` (add one notification)
- `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift` (create)

**Out of scope** (do NOT touch, even though they look related):
- `transcribeWithLocalParakeet` and `startLocalModelDownload` in `AppState.swift` — the download-on-demand behavior is **intentional** for the local-primary provider path; only the *fallback* path must avoid it.
- The retry loop inside `XAITranscriber.transcribeResult` — retries of transient errors are correct as-is.
- `FluidAudioTranscriber.swift`, all UI files.

## Git workflow

- Branch: `advisor/001-transcription-fallback-policy`
- Short imperative commit messages matching the repo's style (e.g. "Add fallback policy for xAI transcription"). Do **not** add any `Co-Authored-By` or AI-attribution trailer.
- Do NOT push or open a PR.

## Steps

### Step 1: Create the policy type

Create `Sources/Dicta/Transcription/TranscriptionFallbackPolicy.swift`:

```swift
import Foundation

/// Decides what to do when the cloud (xAI) transcriber fails mid-dictation.
/// Falling back to the local model is only acceptable when the model is
/// already on disk — kicking off a multi-hundred-megabyte download inside a
/// dictation would hang the "transcribing" pill for minutes.
struct TranscriptionFallbackPolicy {
    enum Decision: Equatable {
        /// Transcribe with the on-device model. `surfaceKeyIssue` is true when
        /// the failure was an API-key problem the user needs to know about
        /// even though this dictation still succeeds.
        case fallbackToLocal(surfaceKeyIssue: Bool)
        /// Surface the xAI error to the user; the local model can't take over
        /// without downloading first.
        case fail
    }

    func decision(isAuthFailure: Bool, isLocalModelDownloaded: Bool) -> Decision {
        guard isLocalModelDownloaded else { return .fail }
        return .fallbackToLocal(surfaceKeyIssue: isAuthFailure)
    }
}
```

**Verify**: `swift build` → exit 0.

### Step 2: Add `isAuthFailure` to `XAITranscriberError`

In `Sources/Dicta/Transcription/XAITranscriber.swift`, next to the existing `private extension XAITranscriberError { var isRetryable ... }` (bottom of the file), add a **non-private** extension (the policy caller in `AppState` needs it, and so do the tests):

```swift
extension XAITranscriberError {
    /// True for failures the user must fix in Settings (key missing/rejected),
    /// as opposed to transient network/service problems.
    var isAuthFailure: Bool {
        switch self {
        case .missingAPIKey, .rejectedAPIKey:
            return true
        case .rateLimited, .badRequest, .serverError, .network, .invalidResponse, .emptyTranscript:
            return false
        }
    }
}
```

Do not modify the existing `isRetryable` extension.

**Verify**: `swift build` → exit 0.

### Step 3: Add the notification

In `Sources/Dicta/Support/Notifications.swift`, add to `AppNotification`, following the exact shape of `secureInputBlockedInsertion()`:

```swift
static func xaiKeyFailedFellBackToLocal() {
    let content = UNMutableNotificationContent()
    content.title = "Dicta used the local model"
    content.body = "Your xAI API key was rejected or missing. Check it in Settings — dictation used local transcription instead."
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
}
```

**Verify**: `swift build` → exit 0.

### Step 4: Rewrite the fallback in `AppState`

Replace only the `case .xai:` branch of `transcribeWithSelectedProvider` (`Sources/Dicta/App/AppState.swift:478-486`) with:

```swift
case .xai:
    do {
        return try await currentTranscriber()
            .transcribeResult(samples: samples)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    } catch {
        let isAuthFailure = (error as? XAITranscriberError)?.isAuthFailure ?? false
        let isDownloaded = await localTranscriber.isModelDownloaded()
        switch TranscriptionFallbackPolicy().decision(
            isAuthFailure: isAuthFailure,
            isLocalModelDownloaded: isDownloaded
        ) {
        case let .fallbackToLocal(surfaceKeyIssue):
            AppLog.transcription.error("xAI transcription failed, falling back to local Parakeet: \(String(describing: error), privacy: .public)")
            if surfaceKeyIssue {
                AppNotification.xaiKeyFailedFellBackToLocal()
            }
            return try await localTranscriber.transcribeResult(samples: samples)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        case .fail:
            AppLog.transcription.error("xAI transcription failed and local model is not downloaded; surfacing error: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
```

Key differences from the current code, all deliberate:
- The fallback calls `localTranscriber.transcribeResult` **directly**, not `transcribeWithLocalParakeet`, so it can never await a model download.
- Rethrowing the original error routes it through the existing `friendlyMessage(for:)` (already handles every `XAITranscriberError` case) — do not touch that function.

**Verify**: `swift build` → exit 0.

### Step 5: Write the policy tests

Create `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`, modeled structurally on `Tests/DictaTests/HotkeyEngineTests.swift`:

```swift
import Testing
@testable import Dicta

@Suite struct TranscriptionFallbackPolicyTests {
    // list of @Test funcs — see Test plan below
}
```

**Verify**: `swift test` (with the `DEVELOPER_DIR` fallback if needed) → exit 0, new suite listed and passing.

## Test plan

In `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`:

1. Transient failure + model downloaded → `.fallbackToLocal(surfaceKeyIssue: false)`.
2. Auth failure + model downloaded → `.fallbackToLocal(surfaceKeyIssue: true)`.
3. Transient failure + model NOT downloaded → `.fail`.
4. Auth failure + model NOT downloaded → `.fail`.
5. `XAITranscriberError.isAuthFailure` mapping: `#expect(XAITranscriberError.missingAPIKey.isAuthFailure)`, same for `.rejectedAPIKey`; `#expect(!XAITranscriberError.rateLimited.isAuthFailure)`, and at least `.serverError`, `.emptyTranscript` also false.

Verification: `swift test` → all pass including the new suite.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `swift test` (or the `DEVELOPER_DIR` variant) exits 0; `TranscriptionFallbackPolicyTests` exists with ≥5 tests, all passing
- [ ] `grep -n "transcribeWithLocalParakeet" Sources/Dicta/App/AppState.swift` shows it is no longer called from the `case .xai:` catch branch (still called from `case .localParakeet:`)
- [ ] `grep -n "xaiKeyFailedFellBackToLocal" Sources/Dicta` shows the definition and exactly one call site in `AppState.swift`
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated (skip if your reviewer maintains the index)

## STOP conditions

Stop and report back (do not improvise) if:

- The excerpts under "Current state" don't match the live code (drift since `962a17f`).
- `swift build` or `swift test` fails twice after a reasonable fix attempt, or `swift test` fails even with the `DEVELOPER_DIR` fallback (toolchain problem — not yours to fix).
- The fix appears to require changing `transcribeWithLocalParakeet`, `startLocalModelDownload`, `friendlyMessage(for:)`, or any UI file.
- `StrictConcurrency` (enabled in `Package.swift`) produces errors you cannot resolve within the in-scope files.

## Maintenance notes

- If a third transcription provider is ever added, the fallback policy should grow with it rather than another inline `catch`.
- Reviewer should scrutinize: the `case .xai:` catch branch no longer awaits `startLocalModelDownload()`, and the rethrown error path shows a friendly message (manual check: select xAI with a bad key and no local model → dictation fails with "xAI API key was rejected" instead of downloading).
- Deferred deliberately: rate-limiting the `xaiKeyFailedFellBackToLocal` notification (a user dictating repeatedly with a bad key gets one per dictation). Acceptable for now; revisit if it annoys.
