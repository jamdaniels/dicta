# Dicta

Dicta is a local-first macOS menu-bar dictation app. Press the configured hotkey, speak, and Dicta transcribes locally with a model run by FluidAudio, then inserts the text at the current cursor.

## Build and Run

```bash
swift build --disable-keychain
swift test --disable-keychain
./script/build_and_run.sh --verify
```

Without `--disable-keychain`, SwiftPM asks for the GitHub login in the keychain before it downloads FluidAudio's binaries, and waits until someone answers. The downloads are public.

The tests need no permissions, keychain, microphone or network, and they leave the clipboard alone. Keep it that way: test the policies and services with stand-ins, and use the running app only for what needs a real microphone, hotkey or paste.

If `swift test` fails with `no such module 'Testing'`, the active developer directory is the Command Line Tools, which lack Swift Testing. Run with the full Xcode toolchain instead: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --disable-keychain` (or `sudo xcode-select -s /Applications/Xcode.app` once).

Use `./script/build_and_run.sh` for local app launches. It quits the installed Dicta, stages the debug build as `dist/Dicta Dev.app`, signs it with your Developer ID when available, and opens the bundle so macOS permissions attach to the app instead of a bare SwiftPM executable. Dicta Dev has its own bundle identifier, permissions, settings, history, models and API keys, so nothing is shared with the installed Dicta.

Use `./script/install.sh` to build the release app and install it in `/Applications`. `./script/release.sh [notes.md]` creates a signed and notarized `dist/Dicta.dmg` and its update feed `dist/appcast.xml`; it does not publish anything. Don't leave a `dist/Dicta.app` behind, because launchers list it as a second Dicta.

## Updates

Dicta updates itself with Sparkle. The installed app reads `appcast.xml` from the latest GitHub release, so every release needs both files from `release.sh`, and the repository must be public. For a release, raise only `CFBundleShortVersionString` in `Resources/Info.plist`.

Updates are signed with a key in the keychain (account `dicta`), whose public half is `SUPublicEDKey` in `Info.plist`. Without that entry the app has no updater, which is why `build_app.sh` strips it from every build that isn't made by `release.sh`, including `install.sh`: an update would replace a self-built app with the published one. Keep the bundle identifier and the Developer ID team, or an update loses the user's macOS permissions.

## Permissions

Dicta needs Microphone, Accessibility, and Input Monitoring permissions. macOS 27.0 calls Accessibility "Device Control and Data Access", and 27.3 "System & App Protection Override", which includes Input Monitoring; `Permission` picks the name and steps for the running version. Open Settings from the menu-bar icon and use the Permissions section to request them.

For the default Fn / Globe hotkey, open macOS Keyboard settings and set the Globe key action to "Do Nothing" when possible. macOS may otherwise also handle Globe key presses.

## Audio Capture

Don't use `AVAudioEngine` (or `AVCaptureSession`) to record the microphone, even if it looks simpler. On macOS 27.2, `AVAudioEngine` occasionally failed to select the microphone and then hung in `inputNode`, leaving the indicator loading for minutes. It is rare and doesn't reproduce on demand, so passing tests don't prove it is gone. `AVCaptureSession` uses the same audio unit internally. Keep `MicrophoneCapture`, which reads the device directly through CoreAudio, and the recorder timeout in `AppState`.

## Local Model

Cohere Transcribe 2 Nano (`FluidInference/cohere-transcribe-2.0-nano-coreml`), the default, is downloaded through FluidAudio. After that, transcription runs locally. A download only starts when the user clicks Download Model or Retry in Settings, never by choosing a model or dictating. Parakeet (`FluidInference/parakeet-tdt-0.6b-v3-coreml`) is the second local model. Only one of them is in memory at a time.

`ModelFiles` pins the version of each model and the SHA-256 of every file, and Dicta refuses to load anything else. To move to a newer version, change the revision and checksums together. Check this when updating FluidAudio too, because it may ask for other files.

FluidAudio is used with `traits: []`, which leaves out its text-to-speech files, some of them GPL. Keep it that way. After changing traits, delete `.build` if linking fails.

xAI and OpenRouter are optional cloud providers. They need an API key (stored in the Keychain) and send recordings off the Mac.

## Licenses

`Resources/ThirdPartyNotices.txt` ships inside the app, because the licenses require their texts to come with it. About Dicta only names the licenses. Update both, and the README, when dependencies or models change.
