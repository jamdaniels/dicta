# Dicta

Dicta is a local-first macOS menu-bar dictation app. Press the configured hotkey, speak, and Dicta transcribes locally with FluidAudio's v3 Parakeet model, then inserts the text at the current cursor.

## Build and Run

```bash
swift build
swift test
./script/build_and_run.sh --verify
```

Use `./script/build_and_run.sh` for local app launches. It stages `dist/Dicta.app`, ad-hoc signs it, and opens the bundle so macOS permissions attach to the app instead of a bare SwiftPM executable.

## Permissions

Dicta needs Microphone, Accessibility, and Input Monitoring permissions. Open Dicta Settings from the menu-bar icon and use the Permissions tab to request or refresh status.

For the default Fn / Globe hotkey, open macOS Keyboard settings and set the Globe key action to "Do Nothing" when possible. macOS may otherwise also handle Globe key presses.

## Local Model

The first transcription downloads `FluidInference/parakeet-tdt-0.6b-v3-coreml` through FluidAudio. After the model is cached, transcription runs locally.
