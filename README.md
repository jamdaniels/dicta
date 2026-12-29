<p align="center">
  <img src="assets/icon.png" width="128" alt="Dicta app icon">
</p>

<h1 align="center">Dicta</h1>

<p align="center">Fast, native dictation for Mac. Runs locally by default and types into any app.</p>

<p align="center">
  <a href="https://github.com/jamdaniels/dicta/releases/latest">Download latest release</a> · Apple silicon · macOS 26 or later
</p>

<p align="center">
  <img src="assets/screenshot.png" width="640" alt="Dicta's Overview, with words today, a calendar of the month and time saved">
</p>

## Install

1. [Download the latest release](https://github.com/jamdaniels/dicta/releases/latest), open `Dicta.dmg` and drag Dicta to Applications.
2. Open Dicta and allow Microphone, Accessibility and Input Monitoring so it can listen for your shortcut and insert text. On macOS 27.3 and later, allow Microphone and System & App Protection Override; Dicta shows you the steps.
3. In **Settings > Transcription**, click **Download Model** (or add a cloud API key).

Releases are signed and notarized.

## Usage

- **Hold** Fn (the Globe key) and speak. Release to insert text at your cursor.
- **Double-press** Fn to dictate hands-free. Press again to stop.
- **Press Esc** to cancel.

You can set up to two shortcuts in **Settings > Dictation**. **Right ⌘** is another great option. Search past dictations and replay recordings in **History**.

If macOS also reacts to the Globe key, set it to **Do Nothing** in System Settings > Keyboard.

## Transcription

| Option | Runs | Needs | Notes |
| --- | --- | --- | --- |
| Cohere Transcribe 2 Nano *(default)* | On your Mac | 455 MB download | 14 languages (starts with English), filler-word removal |
| Parakeet v3 | On your Mac | 485 MB download | 25 European languages (auto-detect), custom words |
| xAI | In the cloud | Your own API key | Custom words, filler-word removal, optional text cleanup |
| OpenRouter | In the cloud | Your own API key | MAI-Transcribe, Grok STT, Scribe; custom words, filler-word removal |

**Custom words** let you list names and terms to recognize better.

## Privacy

- With Cohere or Parakeet, your audio stays on your Mac. Local models are pinned and SHA-256 verified.
- With a cloud option, recordings and **Custom words** go to that service. xAI's optional **Cleanup** also sends the transcript.
- Transcripts and recordings are kept on your Mac for 30 days, unencrypted and left out of Time Machine backups. Turn this off or delete them in **Settings > History**.
- API keys are stored in your Keychain. There is no tracking.
- If you allow automatic update checks, Dicta asks GitHub for a new version once a day. Change this in **Settings > General**.

## Build from source

Optional, and needs Xcode 26 or later:

```sh
git clone https://github.com/jamdaniels/dicta.git
cd dicta
./script/install.sh
```

A self-built Dicta doesn't update itself.

## Uninstall

Remove any API keys in **Settings > Transcription**, quit Dicta and delete the app. Its history and models are in `~/Library/Application Support/Dicta`.

## License

Dicta is open source under the [MIT License](LICENSE). The models have their own licenses:

- [Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) by Cohere: [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0)
- [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

Both were converted to Core ML by [FluidInference](https://huggingface.co/FluidInference). The packages Dicta uses are listed in [ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt).
