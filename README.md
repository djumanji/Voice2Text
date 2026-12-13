# Voice2Text

Local, private voice-to-text for macOS, with an Apple Watch remote. Dictate from anywhere in the house and have the text pasted into the Mac app you pick.

## How it works

| Start from | Mic used | Where the text goes |
|---|---|---|
| **Apple Watch** button | Watch mic (audio is sent to the Mac over Wi-Fi) | The Mac app you pick on the watch (defaults to the last one used) |
| **Mac hotkey** | Mac mic | The app in front |

All transcription runs on the Mac with open-source / on-device models. No cloud.

## Components

- **Mac menu-bar app** (SwiftUI)
  - Global hotkey dictation
  - Local HTTP server the watch talks to (one-time pairing: Mac name + 6-digit code; see docs/API.md)
  - Pastes into the chosen app (needs Accessibility permission); also copies to the clipboard
  - Model catalog: install / use / delete (Apple SpeechAnalyzer, Parakeet via FluidAudio, Whisper via WhisperKit, …)
  - History (search, copy, re-paste)
  - Dashboard: speaking words per minute, totals, trend
- **watchOS app** (SwiftUI)
  - Record button, picker for the target Mac app, status ("Transcribing…" → "Pasted ✓")

## Roadmap

1. Mac app: hotkey, Parakeet transcription, paste, history
2. Model catalog
3. Watch app + pairing
4. Dashboard
5. *(Later)* Typing-speed comparison

## Requirements

- macOS 26+ on Apple Silicon, Xcode 26+
- Apple Watch on watchOS 10+, on the same home network as the Mac
- Free Apple developer account works, but the watch app must be reinstalled from Xcode every 7 days
