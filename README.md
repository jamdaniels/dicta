# Dicta

A menu bar dictation app for macOS. Press the hotkey, speak, and Dicta inserts the text at your cursor.

## Transcription

- **Local:** Parakeet v3 or Cohere Transcribe 2 Nano. The model downloads once, then audio stays on your Mac.
- **Cloud (optional):** xAI or OpenRouter with your own API key. Recordings are sent to the provider.

## Requirements

- Apple silicon Mac (Intel is not supported)
- macOS 14 or later
- Microphone, Accessibility and Input Monitoring permissions

## Install from source

Requires the full Xcode.

```sh
./script/install.sh
```

This builds Dicta, installs it in Applications and opens it. Run it again to update.
