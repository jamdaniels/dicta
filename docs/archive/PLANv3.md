# Plan: Build Dicta - native macOS menu-bar speech-to-text app (v1)

> **ARCHIVED 2026-07-28 — v1 shipped.** All 8 milestones are implemented. Do not
> execute this plan again; it is kept for historical reference only.
>
> Verified at archive time: `swift build` exits 0; `swift test` passes 54 tests
> across 10 suites with no network or model download, including all 7 required
> suites; `./script/build_and_run.sh --verify` exits 0; `dist/Dicta.app` exists
> and is signed; `LSUIElement` reads `1`. Product decisions confirmed in code —
> 350 ms double-press (`HotkeyEngine.swift`), 240 s auto-stop
> (`AudioRecorder.swift`), 30-day prune (`HistoryStore.swift`), secure-input gate
> and 300 ms clipboard restore (`PasteService.swift`).
>
> Known deviations, all accepted by the owner:
>
> - **No `README.md`** (Milestone 8, step 4). Its required content — build/run
>   commands, permissions setup, the Globe "Do Nothing" instruction, and the
>   local-first model note — lives in `AGENTS.md` and `CLAUDE.md` instead.
>   Dicta is a private personal app, so a repo README was judged unnecessary.
> - **The "no language-picker UI" done-criterion no longer holds.** A language
>   picker exists in `SettingsView.swift` for the xAI provider. This is a
>   deliberate post-v1 scope expansion, alongside `XAITextCleaner` — both were
>   listed out of scope for v1 and were added later on purpose. The criterion is
>   obsolete, not violated.
> - **The Manual Release Checklist below was never formally recorded** as
>   completed. Its items were exercised through daily use rather than a tracked
>   pass. Signing also advanced past the plan's ad-hoc requirement to a full
>   Developer ID signature.
>
> Follow-on work from the 2026-07-07 audit is archived beside this file in
> `archive/plans/`.

> Executor instructions: Follow this plan milestone by milestone. Run the
> verification commands before moving on. If a STOP condition occurs, stop and
> report the exact blocker instead of changing product direction.
>
> Drift check, run first: this plan assumes a greenfield repo. If source code
> already exists outside `docs/*.md`, stop and report. If the directory is not
> already a git repo, run `git init` at `/Users/cem/Code/dicta` before creating
> source files.

## Status

- Priority: P1
- Effort: L
- Risk: MED-HIGH, because macOS TCC permissions, event taps, Fn/Globe behavior,
  and synthetic paste can only be fully verified in a real bundled app.
- Category: greenfield native macOS build
- Target: macOS 14+, Apple Silicon, direct-download distribution for v1.

## Product Scope

Dicta is a small local-first macOS dictation utility. The user presses a global
hotkey anywhere in macOS, speaks, and Dicta transcribes locally and inserts the
completed text at the current cursor.

V1 must:

- Ship as a menu-bar-only app using `MenuBarExtra`, with no Dock icon.
- Provide menu items: `Open`, `Settings`, `Quit`.
- Provide a main SwiftUI `NavigationSplitView` with Overview and History.
- Provide a native SwiftUI `Settings` scene/window for Hotkey, Microphone,
  Permissions, Model, and Sound.
- Use FluidAudio with `FluidInference/parakeet-tdt-0.6b-v3-coreml` as the only
  v1 ASR model.
- Rely on v3 multilingual/model-default automatic language behavior.
- Expose no language picker, model picker, or v2 English toggle in v1.
- Download the model on first use, cache it locally, and keep transcription
  fully local after download.
- Store local SQLite transcription history for 30 days and show daily word
  stats.

## Current External Facts To Re-Verify

FluidAudio is pre-1.0 and moves quickly. Before implementing transcription,
re-read the FluidAudio README and ASR docs.

As of 2026-06-10, the expected facts are:

- SPM dependency:
  `.package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.12.4")`
- Product:
  `.product(name: "FluidAudio", package: "FluidAudio")`
- Batch ASR model:
  `FluidInference/parakeet-tdt-0.6b-v3-coreml`
- Batch ASR load shape:
  `let models = try await AsrModels.downloadAndLoad(version: .v3)`
- Manager shape may be either `configure(models:)` or `loadModels(models)`
  depending on the current FluidAudio version. Use the current docs.
- Sample transcription shape currently includes a source argument:
  `try await asrManager.transcribe(samples, source: .system)`
- Audio contract:
  16 kHz mono `Float32` samples. Do not hand-parse WAV/PCM bytes.

If the current API has no v3 Parakeet model or no 16 kHz mono Float32 sample
transcription path, stop.

## Platform Realities

1. TCC permissions need a real app bundle. Microphone, Accessibility, and Input
   Monitoring prompts are unreliable for bare `swift run` executables. All
   permissioned manual testing must use the staged `Dicta.app`.
2. Fn/Globe is a modifier, not a regular key. It cannot be implemented with
   only `RegisterEventHotKey`. Detect it with a `CGEventTap` on `flagsChanged`
   and `CGEventFlags.maskSecondaryFn`.
3. Fn/Globe may conflict with the system "Press Globe key to" action. Dicta
   cannot reliably suppress that system behavior. Settings must show a notice
   and a button opening Keyboard settings with instructions to set Globe to
   "Do Nothing".
4. No App Sandbox for v1. Global event taps and synthetic Cmd+V are not a good
   fit for sandboxed distribution. Use direct download; Developer ID,
   notarization, and update delivery are deferred.
5. Paste injection can fail or be unsafe in secure input fields. Detect
   `IsSecureEventInputEnabled()`. In that case, put the transcript on the
   clipboard, skip pasteboard restore, do not synthesize Cmd+V, and show a
   notification explaining that secure input blocked insertion.
6. Missing Input Monitoring or Accessibility can prevent the hotkey from
   firing at all. Permission onboarding must be available from first launch and
   from the menu bar, not only after a failed hotkey press.

## Product Decisions

- Default hotkey: Fn/Globe.
- Assignable hotkeys: Fn/Globe, any supported single key except Esc, or one
  two-key modifier+key combination. Esc is never assignable.
- Push-to-talk: press and hold the hotkey, release to stop and transcribe.
- Hands-free mode: double-press the hotkey within 350 ms to toggle recording
  on/off.
- Single short tap: does nothing after the 350 ms double-press window expires.
  This avoids accidental hands-free recording and preserves the original spec.
- Esc while recording: cancel, discard audio, create no history entry.
- Auto-stop: 4 minutes, then stop and transcribe.
- Transcription mode: batch/file-style. Accumulate converted samples in memory,
  then call FluidAudio once on stop. Four minutes at 16 kHz Float32 is about
  3.84 million samples, roughly 15 MB before collection overhead.
- SQLite layer: GRDB. DB path:
  `~/Library/Application Support/Dicta/history.sqlite`.
- Word count: `text.split(whereSeparator: \.isWhitespace).count`.
- Retention: delete rows older than 30 days at launch and every 24 hours while
  running.
- Pasteboard restore: snapshot `NSPasteboard.general`, write transcript, post
  Cmd+V via `CGEvent(keyboardEventSource:)`, restore the snapshot after 300 ms.
- Menu bar icon: `waveform`; switch to `waveform.badge.mic` or a clear tinted
  variant while recording.

## Build And Run Workflow

Use the Build macOS Apps workflow from the start.

Primary commands:

| Purpose | Command | Expected result |
|---|---|---|
| Build | `swift build` | exit 0 |
| Tests | `swift test` | exit 0, no network/model download |
| Build and launch app bundle | `./script/build_and_run.sh` | stages and opens `dist/Dicta.app` |
| Verify process launch | `./script/build_and_run.sh --verify` | exit 0, `Dicta` process exists |
| Inspect logs | `./script/build_and_run.sh --logs` | app opens, process logs stream |
| Inspect telemetry | `./script/build_and_run.sh --telemetry` | app opens, Dicta subsystem logs stream |

Do not use raw `swift run` for GUI or permission testing. It is acceptable only
for narrow compiler/debug experiments that do not involve TCC, windows, event
taps, or paste.

## Scope

In scope:

- `Package.swift`
- `Resources/Info.plist`
- `Resources/blip.wav` or `Resources/blip.aiff`
- `Sources/Dicta/**`
- `Tests/DictaTests/**`
- `script/build_and_run.sh`
- `.codex/environments/environment.toml`
- `.gitignore`
- `README.md`

Out of scope:

- Editing `docs/PLAN.md` or `docs/PLANv2.md`
- Language picker, model picker, or v2 English model toggle
- Streaming/partial transcription UI
- Mac App Store packaging or sandboxing
- Developer ID signing, notarization, Sparkle, login item
- History encryption or iCloud sync
- LLM cleanup or post-processing

## Architecture

Target shape:

```text
Sources/Dicta/
  App/
    DictaApp.swift
    AppDelegate.swift
    AppState.swift
  Hotkey/
    HotkeyEngine.swift
    EventTapMonitor.swift
    HotkeySpec.swift
  Audio/
    AudioRecorder.swift
    AudioConverter.swift
  Transcription/
    Transcriber.swift
    FluidAudioTranscriber.swift
  Paste/
    PasteService.swift
  History/
    HistoryStore.swift
    Transcript.swift
  Permissions/
    PermissionsService.swift
  UI/
    MainWindow.swift
    OverviewView.swift
    HistoryView.swift
    SettingsView.swift
    RecordingPillWindow.swift
  Support/
    AppPaths.swift
    Notifications.swift
    Logger.swift
```

Test-only helpers live under `Tests/DictaTests/**`, including
`MockTranscriber`.

Conventions:

- SwiftUI owns app UI and state composition.
- AppKit is allowed only at platform edges: app activation/menu behavior,
  `CGEventTap`, `NSPanel`, pasteboard/synthetic key events, notifications, and
  any window bridge SwiftUI cannot express cleanly.
- Keep `HotkeyEngine`, `HotkeySpec`, word counting, retention logic, and the
  paste decision policy testable without AppKit singletons.
- Keep `AudioConverter` testable with synthetic buffers.
- Use `@AppStorage` for durable preferences and explicit app-level state for
  services. Avoid one huge `ContentView`.

## Milestones

### Milestone 1: Scaffold, bundle, and run button

1. Run `git rev-parse --is-inside-work-tree`. If false, run `git init` at the
   workspace root.
2. Create `Package.swift` with Swift tools 5.9, platform `.macOS(.v14)`,
   executable product `Dicta`, executable target `Dicta`, test target
   `DictaTests`, and dependencies FluidAudio and GRDB.
3. Create the source folder structure above.
4. Create `Resources/Info.plist` with:
   - `CFBundleIdentifier = com.jamdaniels.dicta`
   - `CFBundleName = Dicta`
   - `CFBundleExecutable = Dicta`
   - `CFBundlePackageType = APPL`
   - `LSUIElement = true`
   - `LSMinimumSystemVersion = 14.0`
   - `NSPrincipalClass = NSApplication`
   - `NSMicrophoneUsageDescription`
5. Create `script/build_and_run.sh` as the single local run entrypoint. It must
   stop any running `Dicta`, run `swift build`, stage `dist/Dicta.app`, copy the
   built binary and `Resources/Info.plist`, copy SwiftPM resource bundles if
   present, ad-hoc sign the app, and launch with `/usr/bin/open -n`.
6. Add modes `--debug`, `--logs`, `--telemetry`, and `--verify`.
7. Create `.codex/environments/environment.toml` with a `Run` action pointing
   to `./script/build_and_run.sh`.
8. Create a minimal `DictaApp` with `MenuBarExtra("Dicta", systemImage:
   "waveform")`, menu items `Open`, `Settings`, and `Quit`, a main window, and
   a dedicated SwiftUI `Settings` scene.
9. Because the app is `LSUIElement`, make `Open` and `Settings` explicitly show
   and activate their windows using the narrowest AppKit bridge needed.

Verify:

- `swift build`
- `swift test`
- `./script/build_and_run.sh --verify`
- Manual: menu bar icon appears, no Dock icon appears, `Open` shows the main
  window, `Settings` shows settings, `Quit` exits.

### Milestone 2: Permissions and first-run onboarding

1. Implement `PermissionsService` for:
   - Microphone:
     `AVCaptureDevice.authorizationStatus(for: .audio)` and `requestAccess`
   - Accessibility:
     `AXIsProcessTrustedWithOptions`
   - Input Monitoring:
     `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` and `IOHIDRequestAccess`
2. Add Settings -> Permissions rows with live status and request/open buttons.
3. Add a first-run permissions section in the main window or settings launch
   path so missing Input Monitoring/Accessibility is visible before any hotkey
   works.
4. Add the Globe-key conflict notice and a button that opens Keyboard settings.
5. Add menu bar access to Settings/Permissions even when no permission is
   granted.

Verify:

- `swift build`
- `./script/build_and_run.sh --verify`
- Manual: each permission row shows current status; request/open buttons work
  from the bundled app; missing hotkey permissions are visible without relying
  on a hotkey press.

### Milestone 3: Hotkey model and event tap

1. Implement `HotkeySpec` with Fn default, Codable round trip, display name, and
   type-level Esc rejection.
2. Implement `HotkeyEngine` as a pure, clock-injected state machine.
3. Inputs: `keyDown(spec, now)`, `keyUp(spec, now)`, `escPressed(now)`,
   `timeout(now)`.
4. Outputs: `startRecording`, `stopAndTranscribe`, `cancelRecording`.
5. Behavior:
   - hold beyond 350 ms starts push-to-talk if not already recording
   - release after a hold stops and transcribes
   - two presses within 350 ms toggle hands-free recording on or off
   - one short tap with no second press does nothing
   - Esc while recording cancels
6. Implement `EventTapMonitor` with `CGEventTap` for `flagsChanged`, `keyDown`,
   and `keyUp`. Map `.maskSecondaryFn` transitions to Fn hotkey down/up.
7. Re-enable the tap on `tapDisabledByTimeout`.
8. Add Settings -> Hotkey capture UI for supported single keys and one
   modifier+key combination.

Tests:

- hold/release starts and stops
- double-press toggles on
- second double-press toggles off
- short single tap does nothing
- Esc cancels while recording
- Esc cannot be assigned
- Codable round trip for Fn and one custom combo

Verify:

- `swift test`
- Manual, bundled app with permissions: Fn hold, Fn double-press, Esc cancel,
  custom reassignment.

### Milestone 4: Audio capture, conversion, and auto-stop

1. Implement `AudioConverter` with `AVAudioConverter` to produce 16 kHz mono
   `[Float]`.
2. Implement `AudioRecorder` with `AVAudioEngine` input tap.
3. Enumerate input devices via Core Audio and support selecting a microphone.
4. Apply microphone changes on the next recording.
5. Publish RMS level for the recording pill.
6. Accumulate converted samples while recording.
7. Enforce the 4-minute cap and call `onAutoStop`.
8. Add Settings -> Microphone picker.

Tests:

- 1 second 440 Hz synthetic 48 kHz stereo input converts to about 16,000
  non-silent mono samples.
- auto-stop fires at 4 minutes using injected clock/sample counting, without
  waiting in real time.
- selected device preference round trips.

Verify:

- `swift test`
- Manual: record through a temporary debug action or controlled UI path and
  confirm sample counts are about `16000 * seconds`.

### Milestone 5: Transcription protocol and model UX

1. Re-read FluidAudio README and ASR docs before coding this milestone.
2. Add `Transcriber` protocol:
   `func transcribe(samples: [Float]) async throws -> String`.
3. Add `FluidAudioTranscriber` using the current v3 FluidAudio API.
4. Keep model download lazy and stateful: not downloaded, downloading with
   progress if the API exposes progress, ready, failed with retry.
5. Offline first run must show failure state and retry, not crash.
6. Add Settings -> Model status.
7. Add `MockTranscriber` in tests. Automated tests must never download or load
   the real model.

Tests:

- app-flow test with `MockTranscriber`: stop recording -> transcribe -> insert
  history source text.
- offline/model failure state maps to user-visible retry state, using a fake
  transcriber/loader.

Verify:

- `swift test` with no network and no model download.
- Manual: first real model download shows progress/state; one recording can be
  transcribed and logged.

### Milestone 6: Paste insertion, secure fallback, sound, and pill

1. Implement `PasteService` with a testable policy layer:
   - ordinary target: snapshot pasteboard, write transcript, synthesize Cmd+V,
     restore after 300 ms
   - secure input: write transcript to clipboard, skip Cmd+V, skip restore,
     notify user
2. Add focused tests for paste policy and pasteboard copy behavior. Keep
   synthetic key event tests manual.
3. Bundle a short `blip` sound and play it on recording start.
4. Implement `RecordingPillWindow` as a borderless non-activating `NSPanel` at
   status-bar level, bottom-center on the active screen.
5. The pill must never steal focus and must hide when recording ends or cancels.
6. Wire full app flow:
   hotkey -> sound + pill + record -> stop -> transcribe -> paste -> history.

Verify:

- `swift test`
- Manual: dictate into TextEdit, Notes, Safari, and Slack; text appears at the
  cursor; previous clipboard is restored.
- Manual: password/secure field leaves transcript on clipboard and shows a
  notice.
- Manual: pill appears, animates with voice level, and hides.

### Milestone 7: History and overview

1. Add GRDB migration:
   `transcripts(id, createdAt, text, wordCount, durationSec)`.
2. Implement `HistoryStore`: insert, fetch recent, copy source text, prune older
   than 30 days, `todayWordCount(calendar:)`, last 7 daily totals.
3. Run prune at launch and every 24 hours while running.
4. Main window:
   - Overview: today's word count and simple last-7-day totals
   - History: recent list with relative dates and per-row Copy

Tests:

- insert/fetch
- prune removes 31-day-old rows and keeps 29-day-old rows
- `todayWordCount` uses local calendar day
- word counting follows the product decision
- copy action copies the original transcript text

Verify:

- `swift test`
- Manual: completed dictations appear in History; Copy places the text on the
  clipboard.

### Milestone 8: Polish, telemetry, and release gate

1. Swap the menu bar icon while recording.
2. If a recording action is attempted with missing permissions, open Settings
   to Permissions and show the missing items. Do not rely only on this path for
   first-run onboarding.
3. Add lightweight `Logger` events for permission status, recording lifecycle,
   transcription success/failure, paste success/fallback, and model state.
4. Write `README.md`: build/run commands, permissions setup, Globe "Do
   Nothing" instruction, local-first model note.
5. Run the manual checklist below and fix what it surfaces.

Verify:

- `swift test`
- `./script/build_and_run.sh --verify`
- `./script/build_and_run.sh --telemetry` during one manual recording flow.
- Manual checklist passes.

## Automated Test Plan

`swift test` must run without network, permissions, real microphone, or model
download.

Required suites:

- `HotkeySpecTests`
- `HotkeyEngineTests`
- `AudioConverterTests`
- `AudioRecorderPolicyTests` or equivalent timeout tests
- `TranscriberFlowTests` with `MockTranscriber`
- `PastePolicyTests`
- `HistoryStoreTests`

Minimum automated coverage:

- Esc cannot be assigned.
- Fn and custom combo encode/decode.
- Hold/release starts and stops.
- Double-press toggles hands-free on/off.
- Single short tap does nothing.
- Esc cancels recording.
- 4-minute auto-stop fires.
- Audio converts to 16 kHz mono Float32.
- Model failure exposes retry state.
- Mock app flow stores transcript text in history.
- Paste policy restores clipboard for ordinary fields.
- Paste policy leaves transcript on clipboard for secure input.
- History retention and today word count work.
- History Copy copies source text.

## Manual Release Checklist

Run only with the bundled app from `./script/build_and_run.sh`.

- Menu bar icon appears; no Dock icon appears.
- `Open`, `Settings`, and `Quit` work.
- Microphone, Accessibility, and Input Monitoring prompts/statuses work and
  persist across relaunches.
- First-run permission onboarding is visible before hotkey capture works.
- Fn hold-to-talk works.
- Fn double-press hands-free toggle works.
- Esc cancels without history insertion.
- Custom hotkey reassignment works.
- Globe-key conflict notice opens Keyboard settings.
- Microphone device switching takes effect on next recording.
- Model download progress/state, offline failure, and retry work.
- Pill appears during recording, animates with voice, hides after.
- Paste works in TextEdit, Notes, Safari, and Slack.
- Clipboard is restored after ordinary paste.
- Secure-input field leaves transcript on clipboard and shows notice.
- 4-minute auto-stop fires and transcribes.
- `--logs` and `--telemetry` produce useful app-scoped output.

## Done Criteria

All must hold:

- [ ] `swift build` exits 0.
- [ ] `swift test` exits 0 with the required suites and no network/model use.
- [ ] `./script/build_and_run.sh --verify` exits 0.
- [ ] `dist/Dicta.app` exists and is ad-hoc signed.
- [ ] `defaults read "$(pwd)/dist/Dicta.app/Contents/Info" LSUIElement`
      prints `1`.
- [ ] `grep -R "language" Sources/Dicta/UI` shows no language-picker UI.
- [ ] Manual release checklist is complete and recorded in the final
      implementation notes.
- [ ] No files outside the in-scope list were created or edited, except
      expected build outputs ignored by `.gitignore`.

## STOP Conditions

Stop and report if:

- Source code already exists before Milestone 1.
- FluidAudio's current API has no v3 Parakeet model or no 16 kHz mono Float32
  transcription path.
- FluidAudio or GRDB fails to resolve/build on macOS 14/current Xcode after one
  reasonable pin adjustment.
- `CGEventTap` cannot observe Fn `flagsChanged` even with Input Monitoring and
  Accessibility granted to the bundled app.
- Synthetic Cmd+V is blocked in ordinary non-secure fields with Accessibility
  granted.
- The 4-minute sample buffer causes real memory pressure.
- `LSUIElement` prevents reliable `Open`/`Settings` window activation after a
  focused AppKit bridge attempt.
- Any milestone's verification fails twice after a reasonable fix attempt.

## Maintenance Notes

- `Transcriber` is the extension point for future model choices; do not fork
  the audio pipeline for v2 English or language selection later.
- `EventTapMonitor`, `PasteService`, and `RecordingPillWindow` are
  OS-coupled shells. Re-run the manual checklist on every macOS major version.
- Keep the app unsandboxed until a separate distribution plan proves the event
  tap and paste requirements can survive sandbox constraints.
- Deferred deliberately: notarization, Sparkle, login item, history encryption,
  streaming transcription, language/model picker, and LLM cleanup.
