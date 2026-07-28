# Plan 007: Serialize audio-converter access between the tap thread and stop()

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat a001e37..HEAD -- Sources/Dicta/Audio/AudioRecorder.swift Sources/Dicta/Audio/AudioConverter.swift`
> If either file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P3
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none
- **Category**: bug
- **Planned at**: commit `a001e37`, 2026-07-28

## Why this matters

`AudioRecorder.append(buffer:)` runs on a realtime CoreAudio tap thread and
calls `converter.convert(...)`, which reads and writes
`DictaAudioConverter.cachedConverter`. `AudioRecorder.stop()` runs on the main
thread and calls `converter.flush()`, which *also* mutates `cachedConverter`
and drives the same `AVAudioConverter` instance. `removeTap`/`engine.stop()`
do not wait for an in-flight tap callback to finish, so a callback can still
be inside `convert()` while `stop()` runs `flush()` — a genuine data race on
an unsynchronized object (unsynchronized `AVAudioConverter` use is undefined
behavior; worst case a rare crash at the exact moment a dictation ends). The
same window also lets a late buffer be appended *after* the flushed tail,
slightly reordering the end of the recording. This was found in the previous
audit (2026-07-07) and deferred; it's now selected for fixing. The fix is a
dedicated lock plus a "still accepting buffers" flag — a few lines, no
behavior change in the happy path.

## Current state

- `Sources/Dicta/Audio/AudioRecorder.swift` — the only file to modify.
  `final class AudioRecorder: @unchecked Sendable`. It already guards its
  *sample* state with a lock (`:41-47`):

  ```swift
      // The tap callback runs on a realtime audio thread while start/stop/rmsLevel
      // are called from the main thread, so all sample state is guarded by `lock`.
      private let lock = NSLock()
      private var samples: [Float] = []
      ...
  ```

  …but the converter calls happen *outside* any lock. `stop()` (`:93-106`):

  ```swift
      func stop() -> [Float] {
          guard isRunning else { return lock.withLock { samples } }
          engine?.inputNode.removeTap(onBus: 0)
          engine?.stop()
          engine = nil
          isRunning = false
          // The rate converter holds the last ~60 ms internally; drain it so
          // the end of the utterance isn't clipped.
          let tail = converter.flush()
          return lock.withLock {
              samples.append(contentsOf: tail)
              return samples
          }
      }
  ```

  `append(buffer:)` (`:130-151`):

  ```swift
      private func append(buffer: AVAudioPCMBuffer) {
          do {
              let converted = try converter.convert(buffer: buffer)
              let bands = analyzer.bandLevels(for: converted)
              let shouldAutoStop: Bool = lock.withLock {
                  samples.append(contentsOf: converted)
                  latestRMS = Self.rms(converted)
                  latestBands = bands
                  if policy.shouldAutoStop(sampleCount: samples.count), !didAutoStop {
                      didAutoStop = true
                      return true
                  }
                  return false
              }
              if shouldAutoStop {
                  let callback = onAutoStop
                  Task { @MainActor in callback?() }
              }
          } catch {
              AppLog.recording.error("Audio conversion failed: \(String(describing: error), privacy: .public)")
          }
      }
  ```

- `Sources/Dicta/Audio/AudioConverter.swift` — read-only context.
  `DictaAudioConverter.convert` caches/recreates `cachedConverter`
  (`:17-27`); `flush()` nils it and finalizes the converter (`:61-73`).
  You are NOT changing this file; the synchronization belongs in the single
  owner (`AudioRecorder`), keeping the converter itself lock-free for tests.

Repo conventions: locking via `NSLock` + `withLock` closures (as above);
comments state constraints, not narration.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build   | `swift build` | exit 0 |
| Tests   | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` | all pass (54+ tests) |
| Run app | `./script/build_and_run.sh --verify` | exit 0, app running |

## Scope

**In scope** (the only files you should modify):
- `Sources/Dicta/Audio/AudioRecorder.swift`
- `plans/README.md` (status row)

**Out of scope** (do NOT touch):
- `Sources/Dicta/Audio/AudioConverter.swift` — its single-threaded contract is
  now enforced by the caller; adding a second lock inside it would be
  redundant and would slow the realtime path.
- `Sources/Dicta/Audio/SpectrumAnalyzer.swift` — `adaptivePeak` is only touched
  from the tap thread (documented in the file); after this plan, late callbacks
  return *before* reaching the analyzer, so that invariant still holds.
- `AudioRecorderPolicy` and the auto-stop flow — unrelated.

## Git workflow

- Branch: `advisor/007-serialize-audio-converter-access`.
- Commit style: short imperative subject, no trailers. NEVER add a
  `Co-Authored-By` trailer.
- Do NOT push or open a PR unless the operator instructed it.
- Ignore unrelated uncommitted changes in the working tree (docs archive move).

## Steps

### Step 1: Add the converter lock and accepting flag

In `AudioRecorder.swift`, below the existing `lock`/sample-state block, add:

```swift
    // convert() runs on the tap thread while flush() runs on the main thread
    // during stop(); both mutate the converter's internal state, so every
    // converter call is serialized by `converterLock`. `acceptingBuffers`
    // (guarded by the same lock) drops callbacks still in flight after stop(),
    // so the flushed tail is always the last audio appended.
    private let converterLock = NSLock()
    private var acceptingBuffers = false
```

**Verify**: `swift build` → exit 0.

### Step 2: Open the gate in start()

In `start(deviceID:)`, immediately after the existing
`lock.withLock { ... }` state-reset block, add:

```swift
        converterLock.withLock { acceptingBuffers = true }
```

**Verify**: `swift build` → exit 0.

### Step 3: Serialize convert() and drop late buffers

In `append(buffer:)`, replace

```swift
            let converted = try converter.convert(buffer: buffer)
```

with

```swift
            guard let converted = try converterLock.withLock({ () -> [Float]? in
                guard acceptingBuffers else { return nil }
                return try converter.convert(buffer: buffer)
            }) else { return }
```

(`NSLock.withLock` is generic and rethrowing, so the `try` composes; the
`() -> [Float]?` type annotation keeps the closure's inference simple for the
5.9 compiler.)

**Verify**: `swift build` → exit 0.

### Step 4: Close the gate and flush under the same lock in stop()

In `stop()`, replace

```swift
        let tail = converter.flush()
```

with

```swift
        let tail: [Float] = converterLock.withLock {
            acceptingBuffers = false
            return converter.flush()
        }
```

Lock-ordering note (this is why the change is deadlock-free): `converterLock`
and `lock` are never held at the same time — `append` releases `converterLock`
before taking `lock`, and `stop` releases `converterLock` (the `withLock`
closure ends) before taking `lock`. Keep it that way.

**Verify**: `swift build` → exit 0, then
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` → all pass.

### Step 5: Manual smoke test

`./script/build_and_run.sh`, then dictate several times, including one
dictation canceled with Esc mid-speech and one very short press-and-release.
Expected: transcriptions insert normally; no truncated word endings (the flush
tail still arrives); nothing in `log stream` (via
`./script/build_and_run.sh --logs`) shows "Audio conversion failed". If you
cannot drive the GUI, say so — the change is small enough that build + suite
+ review carry it.

## Test plan

Honest scoping: the race lives between a realtime CoreAudio tap callback and
the main thread — there is no deterministic way to fabricate an in-flight tap
callback in a unit test, and a sleeps-and-threads stress test would assert
nothing reliable. Therefore:

- **No new unit tests.** The existing converter tests
  (`Tests/DictaTests/AudioConverterTests.swift` — streaming reuse and flush
  behavior) must keep passing unchanged; they pin the single-threaded contract
  the lock now enforces.
- The full suite must stay green:
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`.
- If the operator later wants stronger evidence, running the *app* under the
  Thread Sanitizer while dictating is the right tool; that's an operator
  decision, not part of this plan.

## Done criteria

Machine-checkable. ALL must hold:

- [ ] `swift build` exits 0
- [ ] `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` exits 0 (no removed/changed tests)
- [ ] `grep -n "converter.convert\|converter.flush" Sources/Dicta/Audio/AudioRecorder.swift` → every match is inside a `converterLock.withLock` closure
- [ ] `grep -c "acceptingBuffers" Sources/Dicta/Audio/AudioRecorder.swift` → 4 (declaration + start + append + stop)
- [ ] `git status` shows no modified files outside the in-scope list
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- `AudioRecorder.stop()` / `append(buffer:)` don't match the "Current state"
  excerpts (drift).
- The 5.9 compiler rejects the throwing generic `converterLock.withLock`
  closure in Step 3 and you cannot fix it with an explicit
  `lock()`/`defer { unlock() }` pair — do not restructure the method further.
- You find any code path where `converterLock` and `lock` would be held
  simultaneously — that changes the deadlock analysis; report it.
- The fix seems to require modifying `AudioConverter.swift` — out of scope by
  design; report why you think it's needed.

## Maintenance notes

- The contract after this plan: **`DictaAudioConverter` is single-threaded;
  `AudioRecorder.converterLock` is what makes that true.** Anyone adding a new
  `converter` call site in `AudioRecorder` must take `converterLock`, and must
  not hold it while taking `lock`.
- The realtime caveat: the tap thread can now block briefly on
  `converterLock` while `stop()` flushes (~sub-millisecond). That's the same
  order of blocking the existing `lock` already imposes and is fine for a
  dictation recorder; don't extend the critical sections with heavier work.
- A late-arriving buffer after `stop()` is now *dropped* rather than appended
  out of order. That loses at most one 2048-frame buffer (~46 ms at 44.1 kHz
  input) of trailing audio that the old code would have (mis)appended after
  the flush tail — acceptable, and the flush tail itself still preserves the
  utterance ending.
