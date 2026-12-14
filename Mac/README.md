# Voice2Text for macOS

Menu-bar app: press a hotkey, speak, and the transcript is pasted into the app in front. It also runs the local HTTP server the Apple Watch app talks to (see [`docs/API.md`](../docs/API.md)). All transcription runs on this Mac.

## Install

```sh
./install.sh   # builds Release, copies to /Applications, launches it
```

Then open it like any app (Spotlight, Launchpad, the Dock). Re-run the script after pulling changes.
Turn off "Show Voice2Text in the Dock" in Settings for a menu-bar-only app.

## Build and run

Requirements: macOS 26+ on Apple Silicon, Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd Mac
xcodegen generate            # creates Voice2Text.xcodeproj from project.yml
open Voice2Text.xcodeproj    # then Run (⌘R)
```

From the command line:

```sh
xcodebuild -project Voice2Text.xcodeproj -scheme Voice2Text -destination 'platform=macOS' \
  -configuration Debug build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
xcodebuild -project Voice2Text.xcodeproj -scheme Voice2Text -destination 'platform=macOS' test \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
```

The first build downloads the Swift packages (FluidAudio, WhisperKit, KeyboardShortcuts), which takes a few minutes.

The window (History, Dashboard, Models, Settings) opens at launch and from the Dock icon. The microphone in the menu bar shows the dictation state and has the same shortcuts.

## First launch

1. **Install a model**: Models → *Parakeet TDT 0.6B v3* → Install (about 470 MB from Hugging Face, stored in `~/Library/Application Support/Voice2Text/Models`). It is selected by default.
2. **Microphone**: macOS asks the first time you dictate. You can change it later in System Settings → Privacy & Security → Microphone.
3. **Accessibility** (needed to paste with ⌘V): the app asks on launch. Turn on *Voice2Text* in System Settings → Privacy & Security → Accessibility. Settings in the app shows whether it's granted. Without it, the text is only copied to the clipboard.
4. **Local Network**: macOS may ask the first time the watch connects. Allow it.

## Dictating

- **⌥Space** (change it in Settings): press to start, press again to stop. Or hold it down while you speak and let go to stop.
- The menu-bar icon shows the state: mic (ready), filled mic (recording), ellipsis (transcribing).
- The transcript is pasted into the frontmost app and stays on the clipboard (Settings can restore your previous clipboard instead).

## Apple Watch

Settings → *Apple Watch* shows the host name (e.g. `Cemres-MacBook-Pro.local`), the IP address, port 47800 and a 6-digit pairing code. Enter them once in the watch app. *Regenerate* makes a new code (the watch then needs the new one). The Mac also advertises Bonjour `_voice2text._tcp`.

Quick check from Terminal:

```sh
curl http://localhost:47800/v1/status
curl -H "X-Voice2Text-Token: <code>" http://localhost:47800/v1/apps
say -o /tmp/x.wav --data-format=LEI16@16000 "hello world this is a test"
curl -H "X-Voice2Text-Token: <code>" -H "Content-Type: audio/wav" \
  --data-binary @/tmp/x.wav "http://localhost:47800/v1/dictations?target=com.apple.TextEdit"
```

Developer launch options: `-serverPort 47801` uses another port (when 47800 is busy), `-installModel <id>` installs and selects a catalog model (ids are in `Voice2Text/Models/models.json`).

## Signing with a free Apple account

The app is not sandboxed (it posts ⌘V and activates other apps), so it can't go on the App Store. It runs fine with a free *Personal Team*:

1. Xcode → Settings → Accounts → add your Apple ID.
2. Select the **Voice2Text** target → *Signing & Capabilities* → Team: *(Your Name) (Personal Team)*. Keep *Automatically manage signing* on. Do the same for **Voice2TextTests** if Xcode asks.
3. Don't add iCloud, push or other capabilities; free accounts can't use them and the app doesn't need them.

Why sign at all: macOS ties the Accessibility and Microphone permissions to the app's signature. With ad-hoc signing (`CODE_SIGN_IDENTITY=-`) every rebuild looks like a new app, so you have to turn Accessibility off and on again. A Personal Team signature keeps the permission across rebuilds. If pasting stops working after a rebuild, remove Voice2Text from the Accessibility list and add it again.

## Models

The catalog is `Voice2Text/Models/models.json`:

| Model | Engine | Size | Languages |
|---|---|---|---|
| Parakeet TDT 0.6B v3 (default) | FluidAudio (Core ML) | ~470 MB | 25 European |
| Parakeet TDT 0.6B v2 | FluidAudio | ~470 MB | English |
| Apple Speech | SpeechAnalyzer (built in) | managed by macOS | system language |
| Cohere Transcribe 2.0 Nano (beta) | FluidAudio (Core ML) | ~570 MB | 14 |
| Whisper Large v3 Turbo | WhisperKit | ~650 MB | 99 |
| Whisper Small | WhisperKit | ~220 MB | 99 |
| Whisper Base | WhisperKit | ~150 MB | 99 |

## Code layout

```
Voice2Text/
  App/            app entry, menu bar, main window, AppState (wiring)
  Audio/          mic recording (AVAudioEngine) and file decoding → 16 kHz mono Float32
  Dictation/      hotkey flow, watch flow, paste (⌘V) and Accessibility
  Transcription/  TranscriptionEngine protocol + Parakeet, Cohere, WhisperKit, Apple Speech
  Models/         catalog (models.json), install/select/delete, Models screen
  History/        SwiftData store and History screen
  Dashboard/      WPM stats and charts
  Server/         NWListener HTTP server, parser, API router, Bonjour, pairing code
  Settings/       preferences and Settings screen
Voice2TextTests/  parser, word count / WPM, auth, API JSON shapes, stats, audio decoding
```
