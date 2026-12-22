# Plan 008: Add OpenRouter as a transcription provider (MAI-Transcribe 2.5)

## Status

- **Priority**: P1
- **Effort**: M (3 new files, 7 edited files)
- **Risk**: LOW. Local Parakeet and direct xAI keep their behavior.
- **Depends on**: none. Plan 006 also edits `AppState.swift`; land one at a time.
- **Planned at**: commit `b14f11e`, 2026-12-22

`Sources/Dicta/App/DictaApp.swift` has an uncommitted change (constant menu-bar
icon). It is unrelated: leave it alone and keep it out of this plan's commit.

## Goal

Pick "OpenRouter" in Settings, paste a key, and dictate through MAI-Transcribe
2.5. A model picker allows comparing it with Grok STT 2.0 and Scribe v3.

## Decisions

| Topic | Decision |
|---|---|
| Access | OpenRouter, using the existing account. No Azure subscription. |
| Models | MAI-Transcribe 2.5 (default), Grok STT 2.0, Scribe v3 |
| Direct xAI provider | Stays unchanged |
| Language | English by default, with "Automatic" as the other option |
| On failure | Same as xAI: use local Parakeet if it is downloaded, else show the error |
| Not included | Text cleanup, custom dictionary, streaming, diarization |

## API facts (checked 2026-12-22)

- `POST https://openrouter.ai/api/v1/audio/transcriptions`,
  `Authorization: Bearer <key>`, `multipart/form-data`.
- Parts used here: `model`, `language` (ISO-639-1; omit for automatic),
  `provider` (one text part holding a JSON object), `file`.
- Response: `{"text": "...", "usage": {"seconds": 9.2, "cost": 0.000508}}`.
- Upload limit is 25 MB. Dicta's longest recording (240 s, 16 kHz mono PCM16
  WAV) is about 7.7 MB, so no chunking or compression is needed.

| Model ID | Price per audio hour | On OpenRouter's zero-data-retention list |
|---|---|---|
| `microsoft/mai-transcribe-2.5` | $0.10 | yes |
| `x-ai/grok-stt-2.0` | about $0.10 | no |
| `elevenlabs/scribe-v3` | from about $0.20 | yes |

Send `provider={"zdr":true}` for the two models on that list. Sending it for
Grok would leave no provider to route to.

## Step 0: Smoke test before writing code

Checks the request shape, `language`, `zdr` and the real round-trip time. The
owner runs it, because it needs their key. `sample.wav` is any short 16 kHz
mono recording.

```bash
read -rs OPENROUTER_API_KEY && export OPENROUTER_API_KEY
```

```bash
curl -sS -w '\n%{http_code} %{time_total}s\n' https://openrouter.ai/api/v1/audio/transcriptions -H "Authorization: Bearer $OPENROUTER_API_KEY" -F model=microsoft/mai-transcribe-2.5 -F language=en -F 'provider={"zdr":true}' -F file=@sample.wav
```

Expect 200 and a `text` field. Repeat with the other two models, without the
`provider` part for Grok. **Stop** and revisit this plan if MAI rejects
`language` or `zdr`, or if short clips regularly take more than about 2 s.

## Step 1: Share the key store

- Rename `XAIAPIKeyStore` to `APIKeyStore` (file too). The struct is already
  generic.
- Keep the xAI entry's service string `com.jamdaniels.dicta.xai` exactly as it
  is, or the saved key is lost. Rename `.standard` to `.xai`.
- Add `.openRouter` with service `com.jamdaniels.dicta.openrouter`.

## Step 2: Add the client

New `Sources/Dicta/Transcription/OpenRouterModel.swift`: a `String` enum with
the three model IDs, `displayName` and `supportsZeroDataRetention`.

New `Sources/Dicta/Transcription/OpenRouterTranscriber.swift`, modeled on
`XAITranscriber`:

- Reuse `MultipartFormData` and `WAVEncoder.encodeMonoPCM16`.
- Config: `model`, `languageCode: String?`, retry count and delay.
- Request timeout 20 s. Retry once on 429, 5xx or a dropped connection. Do not
  retry a timeout: go straight to the fallback, so the pill never hangs.
- `OpenRouterTranscriberError`:

| Status | Case | User must fix it |
|---|---|---|
| no key, 401, 403 | `missingAPIKey`, `rejectedAPIKey` | yes |
| 402 | `insufficientCredits` | yes |
| 429 | `rateLimited` | no |
| 400, 404, 413 | `badRequest` | no |
| 5xx | `serverError` | no |
| other | `network`, `invalidResponse`, `emptyTranscript` | no |

- Never log the key or the transcript. Log the HTTP status only.

## Step 3: Wire it into the app

`TranscriptionProvider.swift`: add `case openRouter`, shown as "OpenRouter".

`AppState.swift`:

- `@AppStorage` values `openRouterModel` (default MAI 2.5) and
  `openRouterLanguageCode` (default `en`, empty means automatic).
- Key saved/error state and save/remove methods, next to the xAI ones.
- Handle the new case in `refreshSelectedProviderState`, `currentTranscriber`
  and `friendlyMessage`.
- In `transcribeWithSelectedProvider`, let `.xai` and `.openRouter` share the
  existing fallback branch. Read `isAuthFailure` through a small
  `CloudTranscriberError` protocol that both error types adopt.
- Add provider, model and elapsed milliseconds to the existing
  `transcription length=` log line, so speed can be compared.

`Notifications.swift`: give `xaiKeyFailedFellBackToLocal` a provider name
parameter, and mention missing credits.

`TranscriptionFallbackPolicy.swift`: logic unchanged; update the comments that
name only xAI.

## Step 4: Settings

`SettingsView.swift`:

- `openRouterRows`: API key, Status, Model picker, Language picker
  (English / Automatic).
- Turn `XAIAPIKeySheet` into an `APIKeySheet` that takes the provider name,
  placeholder and save action. Both providers use it.
- Footer: "OpenRouter sends each completed recording to the selected model's
  provider."

`OverviewView.swift`: the `.notDownloaded` notice says the model isn't
downloaded even when a cloud provider only lacks its key. Show "Add an API key
in Settings." for cloud providers.

`AGENTS.md`: one line saying cloud providers are optional and send audio off
the Mac.

## Step 5: Tests

New `Tests/DictaTests/OpenRouterTranscriberTests.swift`, only what can break:

- Request: URL, auth header, `model` and `language` parts; no `language` part
  for automatic; `zdr` sent for MAI and not for Grok.
- Status codes map to the right errors, including 402.
- One retry on 5xx, none on a timeout.

`URLProtocolMock` is private to `XAITranscriberTests` and stores its handler in
a static. Suites run in parallel, so give the new suite its own mock class.

Extend the existing key-failure mapping test with 402.

## Done when

- `swift build` is clean and
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` passes
  (57 tests today, plus the new ones).
- The owner has checked, in the running app, with Fing and Fing Lab quit
  (they share the right Command hotkey with Dicta):
  1. A dictation with each of the three models inserts text.
  2. A wrong key falls back to local Parakeet and shows the notification.
  3. With Wi-Fi off, dictation still works locally.
  4. Local Parakeet and direct xAI still work, and the saved xAI key is intact.

## Later, not part of this plan

- **Custom dictionary**, as in Fing: one word list, sent as `keyterms[]` (up to
  1000 terms; providers may charge extra) and used to correct Parakeet output.
- Launch at login (`SMAppService`) and a history on/off setting.
- Typing text directly instead of using the clipboard, as Fing does. This would
  remove the clipboard-restore race noted in `plans/README.md`.
