# Plan 006: Retry the hotkey event tap after permissions are granted (and say so when a relaunch is needed)

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat a001e37..HEAD -- Sources/Dicta/Hotkey/EventTapMonitor.swift Sources/Dicta/App/AppState.swift Sources/Dicta/UI/SettingsView.swift Tests/DictaTests/`
> Plan 004 also edits `AppState.swift` (the failure-display region:
> `fail(withMessage:)`, `showMissingMicrophone`, `startRecording`'s catch,
> `friendlyMessage`). Edits **only** in those regions are expected and fine.
> Any other mismatch with the "Current state" excerpts is a STOP condition.

## Status

- **Priority**: P2
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none (merge after 004 to keep `AppState.swift` conflicts trivial)
- **Category**: bug
- **Planned at**: commit `a001e37`, 2026-07-28

## Why this matters

If Dicta launches before Input Monitoring / Accessibility are granted,
`CGEvent.tapCreate` returns nil and `EventTapMonitor.start()` silently returns.
Nothing ever retries: `AppState.startServices()` calls `eventTap.start()`
exactly once at launch. So the user grants the permissions in System Settings,
comes back, sees "All permissions granted" in Dicta's own Settings pane — and
the hotkey is still dead until they figure out on their own that a relaunch is
needed. This is the exact first-run path every new user walks through. After
this plan: the tap is retried automatically every time the app becomes active,
and when the retry can't succeed (macOS TCC sometimes requires a relaunch for
an already-running process), Settings says so explicitly instead of lying with
a green checkmark.

## Current state

- `Sources/Dicta/Hotkey/EventTapMonitor.swift` — owns the CGEvent tap.
  `start()` (`:41-63`) ends with:

  ```swift
      func start() {
          guard eventTap == nil else { return }
          ...
          eventTap = CGEvent.tapCreate(
              tap: .cgSessionEventTap,
              place: .headInsertEventTap,
              options: .defaultTap,
              eventsOfInterest: CGEventMask(mask),
              callback: callback,
              userInfo: Unmanaged.passUnretained(self).toOpaque()
          )
          guard let eventTap else { return }   // ← silent failure, no log, no state
          ...
      }
  ```

  There is no way to ask the monitor whether it's running. Note `start()` is
  already idempotent (`guard eventTap == nil`), so calling it repeatedly is safe.

- `Sources/Dicta/App/AppState.swift` — `@MainActor`; `startServices()`
  (`:166-183`) begins:

  ```swift
      func startServices() {
          refreshMicrophoneSelection()
          eventTap.start()
          ...
  ```

  This is the only `eventTap.start()` call site. `AppState` owns
  `let permissions = PermissionsService()` and `let eventTap = EventTapMonitor()`
  (`:71,77`).

- `Sources/Dicta/Permissions/PermissionsService.swift` — already refreshes
  permission state on app activation, using exactly the observer pattern you
  should copy for AppState (`:21-43`):

  ```swift
      private nonisolated(unsafe) var activationObserver: NSObjectProtocol?

      init() {
          refresh()
          activationObserver = NotificationCenter.default.addObserver(
              forName: NSApplication.didBecomeActiveNotification,
              object: nil,
              queue: .main
          ) { [weak self] _ in
              MainActor.assumeIsolated {
                  self?.refresh()
              }
          }
      }

      deinit {
          if let activationObserver {
              NotificationCenter.default.removeObserver(activationObserver)
          }
      }
  ```

  Its `PermissionState` enum: `.granted / .denied / .notDetermined / .unknown`.

- `Sources/Dicta/UI/SettingsView.swift` — `permissionsSection`
  (`:100-133`); the all-granted branch is:

  ```swift
      if allPermissionsGranted {
          Section("Permissions") {
              Label("All permissions granted", systemImage: "checkmark.circle.fill")
                  .foregroundStyle(.green)
          }
      } else { ... }
  ```

Repo conventions that apply:

- Tiny pure decision types ("policies") live in the file of their consumer and
  get a dedicated test suite: `TranscriptionFallbackPolicy` +
  `TranscriptionFallbackPolicyTests`, `PastePolicy` (in `PasteService.swift`) +
  `PastePolicyTests`, `MicrophoneSelectionPolicy` +
  `MicrophoneSelectionTests`. Follow this for the retry decision.
- Logging: `AppLog.<category>` with `privacy: .public` for interpolations.
- Tests: swift-testing, `@testable import Dicta` — exemplar
  `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build   | `swift build` | exit 0 |
| Tests   | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | all pass |
| Run app | `./script/build_and_run.sh --verify` | exit 0, app running |

## Scope

**In scope** (the only files you should modify):
- `Sources/Dicta/Hotkey/EventTapMonitor.swift`
- `Sources/Dicta/App/AppState.swift`
- `Sources/Dicta/UI/SettingsView.swift`
- `Tests/DictaTests/EventTapRetryPolicyTests.swift` (create)
- `plans/README.md` (status row)

**Out of scope** (do NOT touch):
- `Sources/Dicta/Permissions/PermissionsService.swift` — it already does its
  job; you copy its pattern, you don't extend it.
- Any relaunch automation (spawning a new process and terminating). The hint
  text tells the user to quit and reopen; keep it that way.
- The tap callback logic in `EventTapMonitor.handle` — unrelated.

## Git workflow

- Branch: `advisor/006-retry-event-tap-after-grant`.
- Commit style: short imperative subject, no trailers. NEVER add a
  `Co-Authored-By` trailer.
- Do NOT push or open a PR unless the operator instructed it.
- Ignore unrelated uncommitted changes in the working tree (docs archive move).

## Steps

### Step 1: Expose tap state and log the silent failure

In `EventTapMonitor.swift`:

1. Add, near the top of the class:

   ```swift
       /// Whether the CGEvent tap exists. False until start() succeeds — tap
       /// creation fails while Input Monitoring / Accessibility are missing.
       var isRunning: Bool { eventTap != nil }
   ```

2. In `start()`, replace `guard let eventTap else { return }` with:

   ```swift
           guard let eventTap else {
               AppLog.app.error("event tap creation failed — Input Monitoring or Accessibility not granted yet")
               return
           }
   ```

**Verify**: `swift build` → exit 0.

### Step 2: Add the retry decision policy (+ tests)

At the bottom of `EventTapMonitor.swift` (same-file policy convention):

```swift
/// Decides whether a failed event tap should be retried. The tap needs both
/// Input Monitoring (to observe keys) and Accessibility (to swallow the
/// hotkey/Esc events) before CGEvent.tapCreate can succeed.
struct EventTapRetryPolicy {
    func shouldRetry(
        isTapRunning: Bool,
        accessibility: PermissionsService.PermissionState,
        inputMonitoring: PermissionsService.PermissionState
    ) -> Bool {
        !isTapRunning && accessibility == .granted && inputMonitoring == .granted
    }
}
```

Create `Tests/DictaTests/EventTapRetryPolicyTests.swift` modeled on
`Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`:

```swift
import Testing
@testable import Dicta

@Suite struct EventTapRetryPolicyTests {
    private let policy = EventTapRetryPolicy()

    @Test func retriesWhenTapIsDownAndBothPermissionsGranted() {
        #expect(policy.shouldRetry(isTapRunning: false, accessibility: .granted, inputMonitoring: .granted))
    }

    @Test func neverRetriesARunningTap() {
        #expect(!policy.shouldRetry(isTapRunning: true, accessibility: .granted, inputMonitoring: .granted))
    }

    @Test func doesNotRetryWhileAPermissionIsMissing() {
        #expect(!policy.shouldRetry(isTapRunning: false, accessibility: .denied, inputMonitoring: .granted))
        #expect(!policy.shouldRetry(isTapRunning: false, accessibility: .granted, inputMonitoring: .denied))
        #expect(!policy.shouldRetry(isTapRunning: false, accessibility: .notDetermined, inputMonitoring: .granted))
        #expect(!policy.shouldRetry(isTapRunning: false, accessibility: .granted, inputMonitoring: .unknown))
    }
}
```

**Verify**: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
→ all pass, ≥ 3 new tests.

### Step 3: Retry on app activation in AppState

In `AppState.swift`:

1. Add a stored property next to the other private vars (`:80-86`):

   ```swift
       private nonisolated(unsafe) var activationObserver: NSObjectProtocol?
   ```

2. In `init`, after `configureTimers()`, register the observer (copy the
   `PermissionsService` pattern shown in "Current state"):

   ```swift
           activationObserver = NotificationCenter.default.addObserver(
               forName: NSApplication.didBecomeActiveNotification,
               object: nil,
               queue: .main
           ) { [weak self] _ in
               MainActor.assumeIsolated { self?.retryEventTapIfNeeded() }
           }
   ```

   You'll need `import AppKit` — already present at the top of the file.

3. Add a `deinit` (AppState currently has none) mirroring
   `PermissionsService.deinit`:

   ```swift
       deinit {
           if let activationObserver {
               NotificationCenter.default.removeObserver(activationObserver)
           }
       }
   ```

4. Add the retry method (place it near `startServices()`):

   ```swift
       /// The event tap can't be created until Input Monitoring and
       /// Accessibility are granted. When launch happened without them, retry
       /// whenever the user comes back to the app (typically from System
       /// Settings right after granting).
       private func retryEventTapIfNeeded() {
           permissions.refresh()
           guard EventTapRetryPolicy().shouldRetry(
               isTapRunning: eventTap.isRunning,
               accessibility: permissions.accessibility,
               inputMonitoring: permissions.inputMonitoring
           ) else { return }
           eventTap.start()
           if eventTap.isRunning {
               AppLog.app.info("event tap started after permission grant")
               objectWillChange.send()
           }
       }
   ```

   The `objectWillChange.send()` makes SwiftUI re-evaluate views reading
   `isHotkeyListening` (Step 4) once the tap comes alive.

5. Add the accessor the UI will use, near `isRecording` (`:161-164`):

   ```swift
       var isHotkeyListening: Bool { eventTap.isRunning }
   ```

**Verify**: `swift build` → exit 0.

### Step 4: Tell the truth in Settings when a relaunch is needed

In `SettingsView.swift`, replace the all-granted branch of
`permissionsSection` with:

```swift
        if allPermissionsGranted {
            Section("Permissions") {
                Label("All permissions granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if !state.isHotkeyListening {
                    LabeledContent {
                        Text("Quit Dicta from the menu bar and open it again.")
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("Hotkey isn't active yet", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                    }
                }
            }
        } else {
```

(`SettingsForm` already observes both `state` and `permissions`, so this row
appears/disappears as `refresh()`/`retryEventTapIfNeeded()` fire.)

**Verify**: `swift build` → exit 0, and
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` → all pass.

### Step 5: Manual smoke test (best effort)

Full verification requires revoking TCC permissions, which mutates the
developer's system — do NOT do that unless the operator asked for it.
Instead: `./script/build_and_run.sh --verify` → exit 0; open Settings from the
menu bar; with permissions already granted and the tap running, confirm the
"Hotkey isn't active yet" row is absent and the hotkey dictates normally.
Report that the revoke-and-regrant path was not exercised.

## Test plan

- New `Tests/DictaTests/EventTapRetryPolicyTests.swift` (Step 2): retry
  happy path, no-op on running tap, no-op per missing/undetermined permission.
- Pattern: `Tests/DictaTests/TranscriptionFallbackPolicyTests.swift`.
- The CGEvent/TCC plumbing cannot be unit-tested (tap creation needs real
  permissions); it's covered by the policy tests + the best-effort smoke test.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` exits 0, ≥ 3 new EventTapRetryPolicy tests
- [ ] `grep -n "isRunning" Sources/Dicta/Hotkey/EventTapMonitor.swift` → the accessor exists
- [ ] `grep -n "retryEventTapIfNeeded" Sources/Dicta/App/AppState.swift` → definition + observer call site
- [ ] `grep -n "isHotkeyListening" Sources/Dicta/UI/SettingsView.swift` → the Settings hint reads it
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- The excerpts in "Current state" don't match the live code outside plan 004's
  known regions (drift).
- `EventTapMonitor.start()` is no longer idempotent (the `guard eventTap == nil`
  disappeared) — repeated retries would then stack taps; report instead.
- Adding `deinit` to `AppState` triggers strict-concurrency errors you cannot
  resolve by matching the `PermissionsService.deinit` pattern exactly.
- You feel the need to revoke TCC permissions or edit the TCC database to
  test — that's operator territory, report instead.

## Maintenance notes

- macOS TCC quirk this plan works around: for an already-running process, a
  fresh Input Monitoring grant sometimes only takes effect after relaunch —
  that's why the Settings hint exists even though the automatic retry usually
  wins. If Dicta ever gets launch-at-login or a relaunch helper, wire the hint
  to it.
- If a future change adds more `eventTap.start()` call sites, keep them behind
  `EventTapRetryPolicy` so a dead-permission start never spams logs.
- Reviewer should scrutinize: the observer fires on *every* activation —
  confirm `retryEventTapIfNeeded()` stays cheap in the common (tap running)
  path: one `permissions.refresh()` and a policy check. If `refresh()` ever
  grows expensive, reorder to check `eventTap.isRunning` first.
