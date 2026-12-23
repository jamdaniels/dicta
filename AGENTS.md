# Dicta

Dicta is a local-first macOS menu-bar dictation app. Press the configured hotkey, speak, and Dicta transcribes locally with FluidAudio's v3 Parakeet model, then inserts the text at the current cursor.

## Build and Run

```bash
swift build
swift test
./script/build_and_run.sh --verify
```

If `swift test` fails with `no such module 'Testing'`, the active developer directory is the Command Line Tools, which lack Swift Testing. Run with the full Xcode toolchain instead: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` (or `sudo xcode-select -s /Applications/Xcode.app` once).

Use `./script/build_and_run.sh` for local app launches. It stages `dist/Dicta.app`, signs it with your Developer ID when available, and opens the bundle so macOS permissions attach to the app instead of a bare SwiftPM executable.

Use `./script/install.sh` to build the release app and install it in `/Applications`. `./script/release.sh` creates a signed and notarized `dist/Dicta.dmg`; it does not publish anything.

## Permissions

Dicta needs Microphone, Accessibility, and Input Monitoring permissions. Open Settings from the menu-bar icon and use the Permissions section to request them.

For the default Fn / Globe hotkey, open macOS Keyboard settings and set the Globe key action to "Do Nothing" when possible. macOS may otherwise also handle Globe key presses.

## Audio Capture

Don't use `AVAudioEngine` (or `AVCaptureSession`) to record the microphone, even if it looks simpler. On macOS 27.2, `AVAudioEngine` occasionally failed to select the microphone and then hung in `inputNode`, leaving the indicator loading for minutes. It is rare and doesn't reproduce on demand, so passing tests don't prove it is gone. `AVCaptureSession` uses the same audio unit internally. Keep `MicrophoneCapture`, which reads the device directly through CoreAudio, and the recorder timeout in `AppState`.

## Local Model

The first transcription downloads `FluidInference/parakeet-tdt-0.6b-v3-coreml` through FluidAudio. After the model is cached, transcription runs locally.

Cohere Transcribe 2 Nano (`FluidInference/cohere-transcribe-2.0-nano-coreml`) is an optional second local model, also run through FluidAudio on Core ML.

xAI and OpenRouter are optional cloud providers. They need an API key (stored in the Keychain) and send recordings off the Mac.
