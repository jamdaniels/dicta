<p align="center">
  <img src="assets/icon.png" width="128" alt="Dicta app icon">
</p>

<h1 align="center">Dicta</h1>

<p align="center">A menu bar app that types what you say, in any Mac app.</p>

<p align="center">
  <img src="assets/screenshot.png" width="640" alt="Dicta's Overview, with words today, a 30-day heat map and time saved">
</p>

## Usage

- **Hold** Fn (the Globe key) and speak. Release it, and the text appears at your cursor.
- **Double-press** Fn to dictate hands-free. Press it again to stop.
- **Press Esc** to cancel.
- **Click** the menu bar icon to open your history, choose a microphone or change settings, such as the shortcut.

## Transcription

Dicta transcribes on your Mac by default. You can switch in **Settings > Transcription**.

| Option | Where it runs | What it needs |
| --- | --- | --- |
| Cohere Transcribe 2 Nano (default) | On your Mac | A one-time download (455 MB) |
| Parakeet | On your Mac | A one-time download (485 MB) |
| xAI | Cloud | Your own API key |
| OpenRouter | Cloud | Your own API key |

Cohere supports 14 languages and starts with English; choose yours or **Automatic** in the same place. Parakeet detects 25 European languages by itself.

## Good to know

- With Cohere or Parakeet, your audio stays on your Mac. With xAI or OpenRouter, each recording is sent to that service. xAI's optional **Cleanup** sends it the transcript in a second request.
- Dicta keeps transcripts and recordings on your Mac for 30 days, then deletes them. They aren't encrypted by Dicta. You can turn this off or delete everything in **Settings > History**.
- Dicta downloads fixed versions of the models and checks every file before using it.
- API keys are stored in your macOS Keychain.
- No tracking. Dicta goes online only to download a model or to use a cloud service you chose.
- A dictation can be up to 5 minutes long.
- If macOS also reacts to the Globe key, set it to **Do Nothing** in System Settings > Keyboard.

## Install

Requires a Mac with Apple silicon and macOS 14 or later.

The first release isn't out yet. Once it is, download `Dicta.dmg` from this repository's Releases, open it and drag Dicta to Applications. Until then, [build it yourself](#build-it-yourself).

When you open Dicta for the first time:

1. Allow the three permissions Dicta asks for:
   - **Microphone** to record your voice
   - **Input Monitoring** to notice the shortcut
   - **Accessibility** to insert the text
2. In **Settings > Transcription**, click **Download Model**.

### Build it yourself

This is optional and needs the full Xcode 26 or later, not just the Command Line Tools.

```sh
git clone https://github.com/jamdaniels/dicta.git
cd dicta
./script/install.sh
```

This builds Dicta, installs it in Applications and opens it. To update, run `git pull` and then `./script/install.sh` again. Without a signing certificate, macOS may ask for the permissions again after each update.

## Uninstall

Quit Dicta and delete it from Applications. To remove its data too, delete these folders in `~/Library/Application Support`:

- `Dicta`: your transcripts and recordings
- `FluidAudio`: the downloaded models, which other apps built on FluidAudio may share

Remove any API keys in **Settings > Transcription** before you uninstall.

## Contributing

Bug reports are welcome. Please open an issue before a pull request, and leave private dictations out of both.

## License

[MIT](LICENSE). The licenses of everything Dicta includes are in [ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt), and in the app under **Dicta > About Dicta**. The transcription models are downloaded separately and have their own licenses:

- [Cohere Transcribe 2 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) by Cohere, Apache 2.0, converted to Core ML by FluidInference
- [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), [converted to Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) by FluidInference
