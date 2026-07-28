# Plan 005: Stop the pill's 60 Hz animation timer when the pill is hidden

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat a001e37..HEAD -- Sources/Dicta/UI/RecordingPillWindow.swift Tests/DictaTests/`
> If the in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition. (Plan 004 touches only
> `AppState.swift`; its landing does NOT invalidate this plan.)

## Status

- **Priority**: P2
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none (but land after 004 if both are in flight — see notes)
- **Category**: perf
- **Planned at**: commit `a001e37`, 2026-07-28

## Why this matters

Dicta is a menu-bar app that should be effectively free while idle. Today the
recording pill's SwiftUI view owns `Timer.publish(every: 1.0/60.0).autoconnect()`;
the `NSPanel` hosting that view is created on the first dictation and then kept
alive forever (only ordered out on hide). Result: from the first dictation until
quit, the process wakes **60 times per second, forever**, even though `tick()`
early-returns while hidden. That's constant scheduler churn and energy drain in
an app whose stated goals are "fast, very small, native". After this plan the
animation timer exists only while the pill is actually on screen.

## Current state

- `Sources/Dicta/UI/RecordingPillWindow.swift` — the only source file to
  modify. Contains `RecordingPillWindow` (panel management, `@MainActor`),
  `PillModel` (private ObservableObject), `PillMetrics`, and
  `RecordingPillView` (the SwiftUI view with the timer).

The problem, as it exists today:

`RecordingPillWindow.present()` creates the panel once and caches it
(`RecordingPillWindow.swift:38-54`); `hide()` (`:31-34`) only sets
`model.isVisible = false` and orders the panel out — the hosting view and its
timer subscription live on.

`RecordingPillView` (`RecordingPillWindow.swift:110-193`, abbreviated):

```swift
private struct RecordingPillView: View {
    @ObservedObject fileprivate var model: PillModel
    @State private var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private let timer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()
    private let attackSpeed: Float = 0.72
    private let releaseSpeed: Float = 0.3
    private let transcribingWaveSpeed = 8.0
    private let transcribingWaveBase = 0.1
    private let transcribingWaveAmplitude = 0.5

    // Analyzer bands come low→high; show them blooming from the center so
    // voice fundamentals drive the middle bars and sibilants the edges.
    private static let displayBand: [Int] = {
        let center = (SpectrumAnalyzer.bandCount - 1) / 2
        return (0..<SpectrumAnalyzer.bandCount).map { position in
            position >= center ? 2 * (position - center) : 2 * (center - position) - 1
        }
    }()

    var body: some View {
        Group { /* switch model.phase: bars for .recording/.transcribing, Label for .message */ }
        .frame(maxHeight: .infinity)
        .frame(height: PillMetrics.height)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .onReceive(timer) { _ in tick() }
    }

    private func tick() {
        guard model.isVisible else { /* settle levels to zero once */ return }
        switch model.phase {
        case .recording:
            let targets = model.bandsProvider?() ?? []
            for index in levels.indices {
                let band = Self.displayBand[index]
                let target = band < targets.count ? targets[band] : 0
                let factor = target > levels[index] ? attackSpeed : releaseSpeed
                levels[index] += (target - levels[index]) * factor
                if levels[index] < 0.02 { levels[index] = 0 }
            }
        case .transcribing:
            let time = Date().timeIntervalSinceReferenceDate
            for index in levels.indices {
                let wave = (sin(time * transcribingWaveSpeed - Double(index) * 0.9) + 1) / 2
                levels[index] = Float(transcribingWaveBase + wave * transcribingWaveAmplitude)
            }
        case .message:
            if levels.contains(where: { $0 != 0 }) {
                levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
            }
        }
    }
}
```

`PillModel` today (`RecordingPillWindow.swift:90-96`):

```swift
@MainActor
private final class PillModel: ObservableObject {
    @Published var phase: RecordingPillWindow.Phase = .recording
    var bandsProvider: (@MainActor () -> [Float])?
    /// Gates the animation timer so the hidden panel stops re-rendering.
    var isVisible = false
}
```

Repo conventions that apply:

- Small pure "policy"/math types live in the same file as their consumer and
  get their own test suite: `AudioRecorderPolicy` in `AudioRecorder.swift`,
  `PastePolicy` in `PasteService.swift`, `MicrophoneSelectionPolicy` in
  `MicrophoneDevice.swift`. Follow that pattern here.
- Timer blocks that need the main actor: `AppState.configureTimers()`
  (`AppState.swift:296-300`) uses `Timer.scheduledTimer { … Task { @MainActor in … } }`.
  For a 60 Hz tick, prefer `MainActor.assumeIsolated` (the timer is scheduled
  on the main run loop — same justification as the comment in
  `AppState.configureHotkey()` at `AppState.swift:276-278`); if the Swift 5.9
  strict-concurrency build rejects that capture, fall back to the
  `Task { @MainActor … }` form used by `configureTimers()`.
- Tests: swift-testing (`@Suite`, `@Test`, `#expect`, `@testable import Dicta`)
  — exemplar `Tests/DictaTests/HotkeyEngineTests.swift`.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build   | `swift build` | exit 0 |
| Tests   | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | all pass |
| Run app | `./script/build_and_run.sh --verify` | exit 0, app running |

## Scope

**In scope** (the only files you should modify):
- `Sources/Dicta/UI/RecordingPillWindow.swift`
- `Tests/DictaTests/PillLevelAnimatorTests.swift` (create)
- `plans/README.md` (status row)

**Out of scope** (do NOT touch):
- `Sources/Dicta/App/AppState.swift` — plan 004's territory. The
  `RecordingPillWindow` public API (`showRecording(bandsProvider:)`,
  `showTranscribing()`, `showMessage(_:)`, `hide()`) must keep its exact
  signatures so AppState needs no changes.
- `Sources/Dicta/Audio/SpectrumAnalyzer.swift` — the band data source is fine.

## Git workflow

- Branch: `advisor/005-stop-idle-pill-timer`.
- Commit style: short imperative subject, no trailers (e.g.
  `Make audio visualizer more responsive` from `git log`). NEVER add a
  `Co-Authored-By` trailer.
- Do NOT push or open a PR unless the operator instructed it.
- Ignore unrelated uncommitted changes in the working tree (docs archive move).

## Steps

### Step 1: Extract the animation math into a pure, testable type

In `RecordingPillWindow.swift`, add an internal enum (NOT private — tests need
it) holding the constants and the two pure functions, and delete the
corresponding constants/`displayBand` from `RecordingPillView`:

```swift
/// Pure math for the pill's bar animation, kept free of UI state so it can be
/// unit tested. Bands come from the analyzer low→high; `displayBand` blooms
/// them from the center so voice fundamentals drive the middle bars.
enum PillLevelAnimator {
    static let attackSpeed: Float = 0.72
    static let releaseSpeed: Float = 0.3
    static let transcribingWaveSpeed = 8.0
    static let transcribingWaveBase = 0.1
    static let transcribingWaveAmplitude = 0.5

    static let displayBand: [Int] = {
        let center = (SpectrumAnalyzer.bandCount - 1) / 2
        return (0..<SpectrumAnalyzer.bandCount).map { position in
            position >= center ? 2 * (position - center) : 2 * (center - position) - 1
        }
    }()

    /// One smoothing step toward `targets`: fast attack, slow release, and a
    /// snap to zero below 0.02 so silence settles instead of flickering.
    static func smoothed(current: [Float], targets: [Float]) -> [Float] {
        var levels = current
        for index in levels.indices {
            let band = displayBand[index]
            let target = band < targets.count ? targets[band] : 0
            let factor = target > levels[index] ? attackSpeed : releaseSpeed
            levels[index] += (target - levels[index]) * factor
            if levels[index] < 0.02 { levels[index] = 0 }
        }
        return levels
    }

    /// The traveling "working" wave shown while transcribing.
    static func wave(time: TimeInterval, bandCount: Int = SpectrumAnalyzer.bandCount) -> [Float] {
        (0..<bandCount).map { index in
            let wave = (sin(time * transcribingWaveSpeed - Double(index) * 0.9) + 1) / 2
            return Float(transcribingWaveBase + wave * transcribingWaveAmplitude)
        }
    }
}
```

(You'll need `import Foundation` semantics for `sin`; the file already imports
AppKit/SwiftUI which re-export it — if the compiler complains, add
`import Foundation`.)

**Verify**: `swift build` → exit 0 (the view still compiles using the old
inline logic at this point, or move straight to Step 2 and verify after).

### Step 2: Move the animation loop into `PillModel` with an explicit timer

Replace `PillModel` with:

```swift
@MainActor
private final class PillModel: ObservableObject {
    @Published var phase: RecordingPillWindow.Phase = .recording
    @Published private(set) var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    var bandsProvider: (@MainActor () -> [Float])?

    /// Exists only while the pill is on screen showing bars; hidden or
    /// message-phase pills cost zero timer wakeups.
    private var animationTimer: Timer?

    func startAnimating() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            // The timer fires on the main run loop, so hopping via
            // assumeIsolated is safe (same pattern as the event tap callback).
            MainActor.assumeIsolated { self?.tick() }
        }
        // .common keeps the bars moving during menu tracking and window drags,
        // matching the old Timer.publish(..., in: .common).
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    func stopAnimating() {
        animationTimer?.invalidate()
        animationTimer = nil
        levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    }

    private func tick() {
        switch phase {
        case .recording:
            levels = PillLevelAnimator.smoothed(current: levels, targets: bandsProvider?() ?? [])
        case .transcribing:
            levels = PillLevelAnimator.wave(time: Date().timeIntervalSinceReferenceDate)
        case .message:
            stopAnimating()
        }
    }
}
```

Remove the `isVisible` property entirely — the timer's existence now encodes
visibility. If `MainActor.assumeIsolated` in the timer block fails to compile
under `StrictConcurrency`, use
`Task { @MainActor [weak self] in self?.tick() }` instead (pattern:
`AppState.swift:296-300`).

**Verify**: `swift build` → exit 0 is NOT expected yet (the view still
references `model.isVisible`); proceed to Step 3, then build.

### Step 3: Slim the view down to pure rendering

In `RecordingPillView`: delete the `@State private var levels`, the `timer`
property, the animation constants, `displayBand`, the `.onReceive(timer)`
modifier, and the whole `tick()` function. Render from `model.levels`:

- `ForEach(model.levels.indices, id: \.self)` in the bars branch.
- `height(for:)` becomes
  `PillMetrics.dotSize + CGFloat(model.levels[index]) * (PillMetrics.maxBarHeight - PillMetrics.dotSize)`.

Everything else in `body` (phases, materials, paddings, fonts) stays
byte-for-byte identical.

**Verify**: `swift build` → exit 0.

### Step 4: Tie the timer to show/hide

In `RecordingPillWindow`:

- `showRecording(bandsProvider:)`: after `present()`, add `model.startAnimating()`.
- `showTranscribing()`: after `present()`, add `model.startAnimating()`.
- `showMessage(_:)`: after `present()`, add `model.stopAnimating()` (a message
  pill is static; this also zeroes the levels).
- `hide()`: replace `model.isVisible = false` with `model.stopAnimating()`.
- In `present()`, delete the `model.isVisible = true` line.

**Verify**: `swift build` → exit 0, and
`grep -n "isVisible\|Timer.publish\|onReceive" Sources/Dicta/UI/RecordingPillWindow.swift`
→ no matches.

### Step 5: Add the animator tests

Create `Tests/DictaTests/PillLevelAnimatorTests.swift` modeled structurally on
`Tests/DictaTests/HotkeyEngineTests.swift`:

```swift
import Testing
@testable import Dicta

@Suite struct PillLevelAnimatorTests {
    private let zeros = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)

    @Test func displayBandIsACenterOutPermutationOfAllBands() {
        #expect(PillLevelAnimator.displayBand.sorted() == Array(0..<SpectrumAnalyzer.bandCount))
        let center = (SpectrumAnalyzer.bandCount - 1) / 2
        #expect(PillLevelAnimator.displayBand[center] == 0)
    }

    @Test func attackRisesFasterThanReleaseFalls() {
        let ones = [Float](repeating: 1, count: SpectrumAnalyzer.bandCount)
        let risen = PillLevelAnimator.smoothed(current: zeros, targets: ones)
        let fallen = PillLevelAnimator.smoothed(current: ones, targets: zeros)
        #expect(risen.allSatisfy { abs($0 - PillLevelAnimator.attackSpeed) < 0.0001 })
        #expect(fallen.allSatisfy { abs($0 - (1 - PillLevelAnimator.releaseSpeed)) < 0.0001 })
    }

    @Test func lowLevelsSnapToZeroSoSilenceSettles() {
        let barelyMoving = [Float](repeating: 0.03, count: SpectrumAnalyzer.bandCount)
        let settled = PillLevelAnimator.smoothed(current: barelyMoving, targets: zeros)
        #expect(settled.allSatisfy { $0 == 0 })
    }

    @Test func emptyTargetsDecayEveryBand() {
        let mid = [Float](repeating: 0.5, count: SpectrumAnalyzer.bandCount)
        let next = PillLevelAnimator.smoothed(current: mid, targets: [])
        #expect(next.allSatisfy { $0 < 0.5 })
    }

    @Test func waveStaysInsideItsAmplitudeBand() {
        for time in stride(from: 0.0, through: 2.0, by: 0.05) {
            for level in PillLevelAnimator.wave(time: time) {
                #expect(level >= Float(PillLevelAnimator.transcribingWaveBase) - 0.0001)
                #expect(level <= Float(PillLevelAnimator.transcribingWaveBase + PillLevelAnimator.transcribingWaveAmplitude) + 0.0001)
            }
        }
    }
}
```

**Verify**: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
→ all pass, ≥ 5 new tests.

### Step 6: Manual smoke test

`./script/build_and_run.sh`, dictate once (hold the hotkey, speak, release):
bars must animate while recording, show the traveling wave while transcribing,
and the pill must disappear afterwards. Dictate a second time to confirm the
timer restarts cleanly after an invalidate cycle. If you cannot interact with
the GUI in your environment, say so in the report; the behavior change is
otherwise covered by the greps in Done criteria.

## Test plan

- New `Tests/DictaTests/PillLevelAnimatorTests.swift` (Step 5): band
  permutation, attack/release asymmetry, zero-snap, empty-targets decay, wave
  bounds.
- Pattern: `Tests/DictaTests/HotkeyEngineTests.swift`.
- Timer lifecycle itself is `@MainActor` UI plumbing verified by grep +
  manual smoke test, not unit tests.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` exits 0 with ≥ 5 new PillLevelAnimator tests
- [ ] `grep -n "Timer.publish\|autoconnect\|onReceive\|isVisible" Sources/Dicta/UI/RecordingPillWindow.swift` → no matches
- [ ] `grep -c "startAnimating()" Sources/Dicta/UI/RecordingPillWindow.swift` → ≥ 3 (definition + two show sites)
- [ ] `grep -n "invalidate" Sources/Dicta/UI/RecordingPillWindow.swift` → exactly one match, inside `stopAnimating()`
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- `RecordingPillView`/`PillModel` don't match the "Current state" excerpts
  (drift — e.g. someone already reworked the animation).
- The strict-concurrency build rejects BOTH the `assumeIsolated` and the
  `Task { @MainActor }` timer-callback forms.
- Fixing the animation appears to require changing any
  `RecordingPillWindow` public method signature (AppState is out of scope).
- Bars visibly freeze during recording in the manual test (a run-loop-mode
  regression) and switching the timer to `.common` mode doesn't fix it.

## Maintenance notes

- If plan 004 landed, `showMessage` is now the surface for dictation failures
  — the `stopAnimating()` call in `showMessage` keeps failure pills static and
  cheap. Preserve that pairing in future edits.
- Anyone adding a new pill phase must decide whether it animates (call
  `startAnimating`) or not (call `stopAnimating`); the timer no longer runs
  unconditionally, so a forgotten call means frozen bars — the manual smoke
  test catches this.
- Reviewer should scrutinize: that `stopAnimating()` is reachable from every
  path that hides the pill (only `hide()` and `showMessage` today), and that
  `PillLevelAnimator` is `internal` only for testability (it carries no state).
