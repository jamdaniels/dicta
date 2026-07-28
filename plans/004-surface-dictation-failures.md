# Plan 004: Show dictation failures in the recording pill instead of failing silently

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat a001e37..HEAD -- Sources/Dicta/App/AppState.swift Tests/DictaTests/`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none
- **Category**: bug
- **Planned at**: commit `a001e37`, 2026-07-28

## Why this matters

When a transcription fails (xAI error with no local model, model download
failure, dead microphone), Dicta currently gives the user **zero visible
feedback**: `AppState.fail(withMessage:)` sets `recordingState = .failed(message)`
and then *hides* the floating pill — and no view in the app ever renders
`RecordingState.failed`. The menu-bar icon only distinguishes `isRecording`.
So the user speaks, the pill vanishes, nothing is pasted, and the carefully
written friendly messages ("No audio detected — test your microphone in
Settings", "xAI rate limit or quota reached") are never shown to anyone.
For a dictation app whose whole promise is "press, speak, text appears",
a silent failure is the worst possible experience. After this plan, failures
appear as a message in the same pill used for recording/transcribing, for
6 seconds.

## Current state

- `Sources/Dicta/App/AppState.swift` — the only file to modify. `@MainActor
  final class AppState` orchestrates recording/transcription.
- `Sources/Dicta/UI/RecordingPillWindow.swift` — read-only context: the pill
  already supports showing a text message via `showMessage(_:)` (used today
  only by the missing-microphone path). You will call it, not change it.

`AppState.fail(withMessage:)` as it exists today (`AppState.swift:528-540`):

```swift
    private func fail(with error: Error) {
        fail(withMessage: Self.friendlyMessage(for: error))
    }

    private func fail(withMessage message: String) {
        recordingState = .failed(message)
        pillWindow.hide()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, case .failed = self.recordingState else { return }
            self.recordingState = .idle
        }
    }
```

`AppState.showMissingMicrophone()` (`AppState.swift:542-554`) — duplicates the
same show-then-timeout logic, but *does* show the pill message:

```swift
    private func showMissingMicrophone() {
        let message = "No mic selected"
        selectedSection = .settings
        recordingState = .failed(message)
        pillWindow.showMessage(message)
        AppLog.recording.error("recording blocked: no selected microphone")
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, case .failed(message) = self.recordingState else { return }
            self.recordingState = .idle
            self.pillWindow.hide()
        }
    }
```

(Note the subtlety: `case .failed(message)` — without `let` — pattern-matches
the *value* of the local `message` constant, i.e. "still showing this exact
failure". The unified version below keeps equivalent semantics via
`case .failed`.)

The catch in `startRecording()` (`AppState.swift:429-432`) also sets a failed
state that nothing displays, using a raw debug description instead of a
friendly message:

```swift
        } catch {
            recordingState = .failed(String(describing: error))
            AppLog.recording.error("recording start failed: \(String(describing: error), privacy: .public)")
        }
```

`friendlyMessage(for:)` (`AppState.swift:615-644`) is `private static` — it maps
errors to user-facing strings. It has no tests because it's private.

Repo conventions that apply:

- Logging via `AppLog.<category>` (OSLog wrappers in
  `Sources/Dicta/Support/Logger.swift`); errors logged with
  `privacy: .public` — match existing call sites.
- Tests use swift-testing (`import Testing`, `@Suite struct`, `@Test func`,
  `#expect`) with `@testable import Dicta` — see
  `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift` as the exemplar.
- Comments state constraints, not narration; match the existing density.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build   | `swift build` | exit 0 |
| Tests   | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | all pass (54 existing + your new ones) |
| Run app | `./script/build_and_run.sh --verify` | exit 0, app process running |

(Plain `swift test` fails with "no such module 'Testing'" when the active
toolchain is the Command Line Tools — always use the `DEVELOPER_DIR` form.)

## Scope

**In scope** (the only files you should modify):
- `Sources/Dicta/App/AppState.swift`
- `Tests/DictaTests/FriendlyMessageTests.swift` (create)
- `plans/README.md` (status row)

**Out of scope** (do NOT touch, even though they look related):
- `Sources/Dicta/UI/RecordingPillWindow.swift` — plan 005 modifies it; changing
  it here creates merge conflicts. The `showMessage` API you need already exists.
- The pill's message icon (`mic.slash.fill`) — slightly wrong for non-mic
  failures, deliberately deferred (see Maintenance notes).
- `Sources/Dicta/UI/*` — no new failure UI in the main window; the pill is the
  failure surface.

## Git workflow

- Branch: `advisor/004-surface-dictation-failures` (matches prior `advisor/NNN`
  branches visible in `git log`, e.g. "Merge advisor/003: swallow Esc on cancel").
- Commit style: short imperative subject, no trailers, e.g.
  `Swallow Esc when it cancels a dictation`. NEVER add a `Co-Authored-By` trailer.
- Do NOT push or open a PR unless the operator instructed it.
- The working tree may contain unrelated uncommitted changes (a docs/plans
  archive move). Leave them alone; commit only your in-scope files.

## Steps

### Step 1: Make `fail(withMessage:)` show the message in the pill

In `Sources/Dicta/App/AppState.swift`, replace the body of
`fail(withMessage:)` so it shows the pill message and hides the pill only
when the failure display times out:

```swift
    private func fail(withMessage message: String) {
        recordingState = .failed(message)
        pillWindow.showMessage(message)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, case .failed = self.recordingState else { return }
            self.recordingState = .idle
            self.pillWindow.hide()
        }
    }
```

Why the `case .failed` guard is enough: if the user starts a new dictation
during the 6 s window, `startRecording()` sets `.recording` and re-presents
the pill; the sleeping task then sees a non-failed state and does nothing —
the new recording's pill is not hidden from under it.

**Verify**: `swift build` → exit 0.

### Step 2: Route `showMissingMicrophone()` through the unified path

Replace `showMissingMicrophone()` with a thin wrapper that keeps its two
extras (jumping Settings into focus-worthy state, its specific log line):

```swift
    private func showMissingMicrophone() {
        selectedSection = .settings
        AppLog.recording.error("recording blocked: no selected microphone")
        fail(withMessage: "No mic selected")
    }
```

This intentionally changes the display duration from 4 s to 6 s so all
failures behave identically.

**Verify**: `swift build` → exit 0, and
`grep -c "Task.sleep" Sources/Dicta/App/AppState.swift` → the count dropped by
exactly 1 relative to before the edit (one duplicated timeout task removed;
if you didn't count before: `grep -n "seconds(4)" Sources/Dicta/App/AppState.swift`
must return no matches).

### Step 3: Give the recorder-start failure a friendly, visible message

In the `catch` at the end of `startRecording()` replace:

```swift
        } catch {
            recordingState = .failed(String(describing: error))
            AppLog.recording.error("recording start failed: \(String(describing: error), privacy: .public)")
        }
```

with:

```swift
        } catch {
            AppLog.recording.error("recording start failed: \(String(describing: error), privacy: .public)")
            fail(withMessage: "Could not start the microphone")
        }
```

("Could not start the microphone" matches the wording already used by the mic
test path at `AppState.swift:365`.)

**Verify**: `swift build` → exit 0, and
`grep -n "recordingState = .failed" Sources/Dicta/App/AppState.swift` →
exactly one match, inside `fail(withMessage:)`.

### Step 4: Make `friendlyMessage(for:)` testable and add tests

Change `private static func friendlyMessage(for error: Error) -> String` to
`static func friendlyMessage(for error: Error) -> String` (drop `private`
only — `@testable import` exposes `internal`).

Create `Tests/DictaTests/FriendlyMessageTests.swift` modeled on
`Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`:

```swift
import Foundation
import Testing
@testable import Dicta

@Suite struct FriendlyMessageTests {
    @Test func xaiErrorsMapToActionableMessages() {
        #expect(AppState.friendlyMessage(for: XAITranscriberError.missingAPIKey) == "Add an xAI API key in Settings")
        #expect(AppState.friendlyMessage(for: XAITranscriberError.rejectedAPIKey) == "xAI API key was rejected")
        #expect(AppState.friendlyMessage(for: XAITranscriberError.rateLimited) == "xAI rate limit or quota reached")
        #expect(AppState.friendlyMessage(for: XAITranscriberError.emptyTranscript) == "xAI returned no transcript")
    }

    @Test func urlErrorsMentionTheConnection() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(AppState.friendlyMessage(for: error) == "Model download failed — check your connection")
    }

    @Test func unknownErrorsGetAGenericMessage() {
        struct Mystery: Error {}
        #expect(AppState.friendlyMessage(for: Mystery()) == "Transcription failed")
    }
}
```

IMPORTANT: do NOT instantiate `AppState` in tests. Its `init` opens the real
history database, reads the Keychain, and requests notification permission —
side effects on the developer's machine. `friendlyMessage` is `static`
precisely so tests never construct the object. (`AppState` is also
`@MainActor`; the static func is not isolated, so plain `@Test` funcs work.)

**Verify**: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
→ all pass, total test count ≥ 57.

### Step 5: Manual smoke test

Run `./script/build_and_run.sh`, then force a visible failure: open Settings →
select provider **xAI** with no API key saved (or a nonsense key) while the
local model is NOT downloaded — or simpler, if the local model isn't
downloaded, just disconnect from the network and dictate. Expected: after you
release the hotkey, the pill shows the failure text for ~6 seconds instead of
disappearing.

If you have no way to trigger a failure on this machine (model already cached,
network up, no xAI key path), state that in your report and rely on the
unit-verified behavior — do not delete the model cache or otherwise mutate the
user's environment to force it.

**Verify**: visual confirmation, or an explicit note that manual verification
was skipped and why.

## Test plan

- New file `Tests/DictaTests/FriendlyMessageTests.swift` (Step 4): xAI error
  mapping, URL-error mapping, unknown-error fallback.
- Pattern: `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`.
- The pill-display behavior itself is UI-side-effect code on `@MainActor` with
  a real `NSPanel`; it is deliberately covered by the manual smoke test
  (Step 5), not unit tests.
- Verification: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
  → all pass.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` exits 0; ≥ 3 new tests in `FriendlyMessageTests.swift`
- [ ] `grep -n "pillWindow.hide()" Sources/Dicta/App/AppState.swift` shows NO call inside `fail(withMessage:)` *before* the timeout task (the hide happens only inside the `Task` after the sleep)
- [ ] `grep -n "recordingState = .failed" Sources/Dicta/App/AppState.swift` → exactly 1 match
- [ ] `grep -n "seconds(4)" Sources/Dicta/App/AppState.swift` → no matches
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- The `fail(withMessage:)` / `showMissingMicrophone()` bodies don't match the
  "Current state" excerpts (drift).
- `RecordingPillWindow` no longer has a `showMessage(_:)` method taking a
  `String` (plan 005 may have landed with an API change).
- Any existing test fails after your change.
- You find a view that DOES render `recordingState`'s `.failed` case — the
  premise of this plan would be wrong; report instead of double-surfacing.

## Maintenance notes

- Plan 005 rewrites `RecordingPillWindow`'s animation internals. Its `showMessage`
  contract must be preserved there; if both plans are in flight, land this one
  first (it's the smaller diff).
- Deferred on purpose: the message pill always shows a `mic.slash.fill` icon,
  which reads oddly for network/API failures. A follow-up could pass an icon
  into `showMessage`; it touches plan 005's file, so it was kept out.
- Reviewer should scrutinize: the 6 s timeout task races (old task from a
  previous failure + new failure). The `case .failed` guard makes the stale
  task a no-op only if a *new* failure replaced the state — a second failure
  re-arms a second task and the first task will hide the pill 6 s after the
  FIRST failure. This is the pre-existing behavior and acceptable (worst case
  the second message shows slightly under 6 s); flag it, don't fix it here.
