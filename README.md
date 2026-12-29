<p align="center">
  <img src="assets/icon.png" width="128" alt="Dicta app icon">
</p>

<h1 align="center">Dicta</h1>

<p align="center">A menu bar app that types what you say, in any Mac app.</p>

<p align="center">
  <img src="assets/screenshot.png" width="640" alt="Dicta's Overview, with words today, a calendar of the month and time saved">
</p>

## Install

1. [Download the latest release](https://github.com/jamdaniels/dicta/releases/latest), open `Dicta.dmg` and drag Dicta to Applications.
2. Open Dicta and allow Microphone, Accessibility and Input Monitoring. On macOS 27.3 and later, allow Microphone and System & App Protection Override; Dicta shows you the steps.
3. In **Settings > Transcription**, click **Download Model**.

Requires a Mac with Apple silicon and macOS 26 or later.

## Usage

- **Hold** Fn (the Globe key) and speak. Release it to insert the text at your cursor.
- **Double-press** Fn to dictate hands-free. Press it again to stop.
- **Press Esc** to cancel.

You can change the shortcut in Settings. If macOS also reacts to the Globe key, set it to **Do Nothing** in System Settings > Keyboard.

## Transcription

| Option | Runs | Needs |
| --- | --- | --- |
| Cohere Transcribe 2 Nano (default) | On your Mac | 455 MB download |
| Parakeet v3 | On your Mac | 485 MB download |
| xAI, OpenRouter | In the cloud | Your own API key |

Cohere supports 14 languages and starts with English. Parakeet detects 25 European languages by itself.

All but Cohere can use **Custom words**, a list of names and terms to recognize better. All but Parakeet have an option to remove filler words.

## Privacy

- With Cohere or Parakeet, your audio stays on your Mac. With a cloud option, recordings go to that service, along with your **Custom words**. xAI's optional **Cleanup** also sends the transcript.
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

- [Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) by Cohere: Apache 2.0
- [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

Both were converted to Core ML by [FluidInference](https://huggingface.co/FluidInference). The packages Dicta uses are listed in [ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt).
