# Dicta

Dicta is a local-first macOS menu-bar dictation app. Press a hotkey, speak, and it transcribes on the Mac and inserts the text at the cursor. Cloud transcription is optional.

- Test with `swift test --disable-keychain`. Without the flag, SwiftPM can hang on a keychain prompt.
- Tests must not need permissions, the keychain, a microphone or the network, or touch the clipboard.
- Run the app with `./script/build_and_run.sh`. It opens Dicta Dev, which shares no data or permissions with the installed Dicta. `./script/install.sh` replaces the installed one.
- Never change the bundle identifier or the Developer ID team. Updates would lose the user's macOS permissions.
- When a dependency or model changes, update `Resources/ThirdPartyNotices.txt` and the README (and About Dicta for models).
