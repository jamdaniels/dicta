# Plan 003: Swallow the Esc keystroke when it cancels a dictation

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat 962a17f..HEAD -- Sources/Dicta/Hotkey/EventTapMonitor.swift Sources/Dicta/App/AppState.swift Tests/DictaTests/HotkeyEngineTests.swift`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P2
- **Effort**: S
- **Risk**: MED (touches the global event tap; a bug here can eat keystrokes system-wide)
- **Depends on**: none
- **Category**: bug
- **Planned at**: commit `962a17f`, 2026-07-07

## Why this matters

Dicta is a macOS dictation app driven by a global CGEvent tap. Pressing Esc while a dictation is recording cancels the recording — but the Esc keystroke is **also passed through to the frontmost app**. So canceling a dictation can simultaneously dismiss the dialog, sheet, or text field the user was dictating into. After this plan, Esc is swallowed exactly when it cancels an active dictation, and behaves completely normally otherwise. Over-swallowing is the failure mode to avoid: if Dicta ate every Esc, no app on the system would receive one.

## Current state

Relevant files:

- `Sources/Dicta/Hotkey/EventTapMonitor.swift` — owns the CGEvent tap; forwards key events to closures. The tap's run-loop source is added to `CFRunLoopGetMain()` (line 57), so **the tap callback always runs on the main thread** — this is what makes a synchronous main-actor callback safe below.
- `Sources/Dicta/App/AppState.swift` — `@MainActor` orchestrator; wires the closures (lines 272–286) and holds the `HotkeyEngine` state machine.
- `Sources/Dicta/Hotkey/HotkeyEngine.swift` — pure state machine; `escPressed(now:)` already returns `[.cancelRecording]` only when a recording session is active (modes `.pushToTalk` / `.handsFree`), and `[]` otherwise. **No changes needed here.**
- `Tests/DictaTests/HotkeyEngineTests.swift` — Swift Testing suite for the engine.

The Esc handling in the tap, `Sources/Dicta/Hotkey/EventTapMonitor.swift:86-91` (inside `handle(proxy:type:event:)`, `case .keyDown:`):

```swift
let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
if keyCode == HotkeySpec.escapeKeyCode {
    onEscape?()
    break
}
```

The `break` falls through to `return Unmanaged.passUnretained(event)` — the pass-through. Returning `nil` from `handle` is how this file swallows an event (see the hotkey handling directly below the excerpt, lines 94–103).

The closure declarations, `EventTapMonitor.swift:5-7`:

```swift
var onHotkeyDown: (() -> Void)?
var onHotkeyUp: (() -> Void)?
var onEscape: (() -> Void)?
```

The wiring in `AppState.configureHotkey()`, `Sources/Dicta/App/AppState.swift:274-276`, and the handler at lines 305–307:

```swift
eventTap.onHotkeyDown = { [weak self] in Task { @MainActor in self?.handleKeyDown() } }
eventTap.onHotkeyUp = { [weak self] in Task { @MainActor in self?.handleKeyUp() } }
eventTap.onEscape = { [weak self] in Task { @MainActor in self?.handleEscape() } }
...
private func handleEscape() {
    for output in hotkeyEngine.escPressed(now: Date()) { apply(output) }
}
```

The async `Task` hop is why the tap can't currently know whether Esc was consumed: the decision happens after the callback has already returned pass-through.

`HotkeyEngine.escPressed` for reference (`Sources/Dicta/Hotkey/HotkeyEngine.swift:85-96`):

```swift
mutating func escPressed(now: Date) -> [Output] {
    switch mode {
    case .pushToTalk, .handsFree:
        mode = .canceled
        return [.cancelRecording]
    case .pressed:
        mode = .canceled
        return []
    default:
        return []
    }
}
```

Repo conventions: `Package.swift` enables `StrictConcurrency` (experimental feature); the target is macOS 14+, so `MainActor.assumeIsolated` is available. Comments explain *why*, briefly. Tests use Swift Testing (`@Suite`/`@Test`/`#expect`).

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build | `swift build` | exit 0 |
| Tests | `swift test` | exit 0, all pass |
| Tests (fallback if `swift test` fails with `no such module 'Testing'`) | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | exit 0, all pass |

First build in a fresh worktree fetches SwiftPM dependencies (FluidAudio, GRDB) — network access and a few minutes are expected.

## Scope

**In scope** (the only files you should modify):
- `Sources/Dicta/Hotkey/EventTapMonitor.swift`
- `Sources/Dicta/App/AppState.swift` (only the `onEscape` wiring and `handleEscape()`)
- `Tests/DictaTests/HotkeyEngineTests.swift`

**Out of scope** (do NOT touch):
- `HotkeyEngine.swift` — the state machine is correct as-is.
- `onHotkeyDown` / `onHotkeyUp` and their `Task` wiring — leave them asynchronous; only Esc needs a synchronous consumed/not-consumed answer.
- The tap re-enable logic and `isSuspended` handling in `EventTapMonitor.handle`.

## Git workflow

- Branch: `advisor/003-swallow-escape-on-cancel`
- Short imperative commit messages matching the repo's style (e.g. "Swallow Esc when it cancels a dictation"). Do **not** add any `Co-Authored-By` or AI-attribution trailer.
- Do NOT push or open a PR.

## Steps

### Step 1: Make `onEscape` return whether the event was consumed

In `Sources/Dicta/Hotkey/EventTapMonitor.swift`:

1. Change the declaration (line 7) to, with a doc comment:

```swift
/// Called on the main thread from the tap callback. Returns true when the
/// Esc press canceled an active dictation and must not reach the frontmost
/// app; false lets the event pass through untouched.
var onEscape: (() -> Bool)?
```

2. Change the call site (lines 87–91) to:

```swift
if keyCode == HotkeySpec.escapeKeyCode {
    if onEscape?() == true { return nil }
    break
}
```

`onEscape == nil` and `onEscape?() == false` must both pass the event through.

**Verify**: `swift build` → expected to **fail** at this point with a type error at the `AppState.swift` wiring (the closure still has the old shape). That confirms the only other call site; fix it in Step 2. If the build instead fails somewhere other than `AppState.swift`, treat it as a STOP condition.

### Step 2: Wire a synchronous main-actor handler in `AppState`

In `Sources/Dicta/App/AppState.swift`, replace the `onEscape` wiring (line 276) with:

```swift
// The tap callback runs on the main run loop (EventTapMonitor adds its
// source to CFRunLoopGetMain()), so hopping via assumeIsolated is safe and
// lets the tap know synchronously whether Esc was consumed.
eventTap.onEscape = { [weak self] in
    MainActor.assumeIsolated {
        guard let self else { return false }
        return self.handleEscape()
    }
}
```

And replace `handleEscape()` (lines 305–307) with:

```swift
/// Returns true when Esc canceled an active dictation (the keystroke must
/// then be swallowed rather than delivered to the frontmost app).
private func handleEscape() -> Bool {
    let outputs = hotkeyEngine.escPressed(now: Date())
    for output in outputs { apply(output) }
    return outputs.contains(.cancelRecording)
}
```

Note the deliberate choice: when the engine is in `.pressed` (hotkey held but recording not yet started), `escPressed` returns `[]`, so Esc passes through — correct, since nothing user-visible was canceled.

**Verify**: `swift build` → exit 0 (including under `StrictConcurrency`).

### Step 3: Engine tests for the pass-through boundary

Add to `Tests/DictaTests/HotkeyEngineTests.swift` (the swallow decision is `outputs.contains(.cancelRecording)`, so these pin the engine outputs the decision rests on):

```swift
@Test func escapeWhileIdleProducesNoOutputs() {
    var engine = HotkeyEngine()
    #expect(engine.escPressed(now: Date()) == [])
}

@Test func escapeDuringHandsFreeCancels() {
    var engine = HotkeyEngine()
    let t = Date()
    _ = engine.keyDown(now: t)
    _ = engine.keyUp(now: t.addingTimeInterval(0.05))
    _ = engine.keyDown(now: t.addingTimeInterval(0.2))   // double-press → hands-free
    #expect(engine.escPressed(now: t.addingTimeInterval(0.5)) == [.cancelRecording])
}

@Test func escapeWhilePressedPassesThroughButCancelsPendingPress() {
    var engine = HotkeyEngine()
    let t = Date()
    _ = engine.keyDown(now: t)
    #expect(engine.escPressed(now: t.addingTimeInterval(0.1)) == [])
    // The canceled press must not start a recording on timeout.
    #expect(engine.timeout(now: t.addingTimeInterval(0.4)) == [])
}
```

**Verify**: `swift test` (with the `DEVELOPER_DIR` fallback if needed) → exit 0, all tests passing including the 3 new ones.

## Test plan

Covered in Step 3 — the tap and `AppState` wiring aren't unit-testable (CGEvent taps need Input Monitoring permission and a real event stream), so tests pin the `HotkeyEngine` outputs that the swallow decision is computed from. Manual verification of the end-to-end behavior is listed in Maintenance notes for the reviewer.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `swift test` (or the `DEVELOPER_DIR` variant) exits 0, including the 3 new engine tests
- [ ] `grep -n "onEscape" Sources/Dicta` shows the `(() -> Bool)?` declaration, the `== true { return nil }` call site, and the `assumeIsolated` wiring — no other call sites
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated (skip if your reviewer maintains the index)

## STOP conditions

Stop and report back (do not improvise) if:

- The excerpts under "Current state" don't match the live code (drift since `962a17f`).
- Step 1's intermediate build fails anywhere other than the `AppState.swift` `onEscape` wiring (an unknown call site exists).
- `StrictConcurrency` rejects the `assumeIsolated` wiring and you cannot resolve it within the in-scope files — do **not** work around it by making `onEscape` async or by adding `@unchecked Sendable`.
- `swift build` or `swift test` fails twice after a reasonable fix attempt.

## Maintenance notes

- **Reviewer manual check** (needs the built app, `./script/build_and_run.sh`): start a hands-free dictation with a menu open in another app; press Esc → dictation cancels, menu stays open. Then, with no dictation active, press Esc in that app → menu closes normally.
- Known pre-existing raciness left as-is: `onHotkeyDown`/`onHotkeyUp` still hop asynchronously to the main actor, so an Esc processed synchronously immediately after a hotkey-down could see the engine before the down was applied and pass through. The window is one run-loop tick; fixing it means making all three callbacks synchronous, deferred deliberately.
- If a second event tap consumer is ever added, the "swallow iff `.cancelRecording`" rule lives in `AppState.handleEscape` — keep it there, not in the tap.
