<p align="center">
  <img src="assets/icon.png" width="128" alt="Dicta app icon">
</p>

<h1 align="center">Dicta</h1>

<p align="center">A menu bar app that types what you say, in any Mac app.</p>

<!-- Screenshot goes here, saved as assets/screenshot.jpg. Use made-up dictations only.
<p align="center">
  <img src="assets/screenshot.jpg" width="640" alt="Dicta's Overview, with words today, a 30-day heat map and time saved">
</p>
-->

## Usage

- **Hold** Fn (the Globe key) and speak. Release it, and the text appears at your cursor.
- **Double-press** Fn to dictate hands-free. Press it again to stop.
- **Press Esc** to cancel.
- **Click** the menu bar icon to open your history, choose a microphone or change settings, such as the shortcut.

## Transcription

Dicta transcribes on your Mac by default. You can switch in **Settings > Transcription**.

| Option | Where it runs | What it needs |
| --- | --- | --- |
| Parakeet (default) | On your Mac | A one-time download |
| Cohere Transcribe 2 Nano | On your Mac | A one-time download |
| xAI | Cloud | Your own API key |
| OpenRouter | Cloud | Your own API key |

## Good to know

- With Parakeet or Cohere, your audio stays on your Mac. With xAI or OpenRouter, each recording is sent to that service. xAI's optional **Cleanup** also sends it the text.
- Dicta keeps transcripts and recordings on your Mac for 30 days, then deletes them. They aren't encrypted by Dicta, and there is no setting to turn this off yet.
- API keys are stored in your macOS Keychain.
- No tracking. Dicta goes online only to download a model or to use a cloud service you chose.
- A dictation can be up to 5 minutes long.
- If macOS also reacts to the Globe key, set it to **Do Nothing** in System Settings > Keyboard.

## Install

Requires a Mac with Apple silicon, macOS 14 or later, and the full Xcode 26 or later, not just the Command Line Tools. There is no ready-made download yet, so you build Dicta yourself.

```sh
git clone https://github.com/jamdaniels/dicta.git
cd dicta
./script/install.sh
```

This builds Dicta, installs it in Applications and opens it. Then:

1. Allow the three permissions Dicta asks for:
   - **Microphone** to record your voice
   - **Input Monitoring** to notice the shortcut
   - **Accessibility** to insert the text
2. In **Settings > Transcription**, click **Download Model**.

To update, run `git pull` and then `./script/install.sh` again. Without a signing certificate, macOS may ask for the permissions again after each update.

## Uninstall

Quit Dicta and delete it from Applications. To remove its data too, delete these folders in `~/Library/Application Support`:

- `Dicta`: your transcripts and recordings
- `FluidAudio`: the downloaded models, which other apps built on FluidAudio may share

Remove any API keys in **Settings > Transcription** before you uninstall.

## Contributing

Bug reports are welcome. Please open an issue before a pull request, and leave private dictations out of both.

## License

[MIT](LICENSE). The transcription models are downloaded separately and have their own licenses:

- [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), [converted to Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) by FluidInference
- [Cohere Transcribe 2 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) by Cohere, Apache 2.0, converted to Core ML by FluidInference
