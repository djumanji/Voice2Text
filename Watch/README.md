# Voice2Text for Apple Watch

A watch-only app (no iPhone app). Tap the button, speak into the watch, tap again. The audio goes to the Voice2Text app on your Mac over Wi-Fi. The Mac transcribes it and pastes the text into the app you picked on the watch. The HTTP contract is in [`../docs/API.md`](../docs/API.md).

```
Watch/
  project.yml              XcodeGen spec → Voice2TextWatch.xcodeproj
  Config/Base.xcconfig     shared settings; put your own in Config/Local.xcconfig (git-ignored)
  Voice2TextWatch/
    App/                   app entry, dictation flow, target list model
    API/                   URLSession client, request builder, models, error messages
    Recording/             AVAudioRecorder (AAC 16 kHz mono .m4a), debug smoke hooks
    Settings/              pairing (host + code), number pad, UserDefaults store
    Views/                 main screen, record button, status, target picker
  Voice2TextComplication/  watch-face complication / Smart Stack widget, opens straight into recording
  Package.swift + Tests/   `swift test` harness for the API layer (runs on the Mac)
```

## Build

Requires Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd Watch
xcodegen generate
xcodebuild -project Voice2TextWatch.xcodeproj -scheme Voice2TextWatch \
  -destination 'platform=watchOS Simulator,name=Apple Watch Series 12 (46mm)' \
  build CODE_SIGNING_ALLOWED=NO
swift test            # unit tests for request building, JSON decoding, error messages
```

Run `xcodegen generate` again after adding or removing files. The deployment target is watchOS 10.0.

## Install on your Apple Watch (free Personal Team)

1. Create `Watch/Config/Local.xcconfig` with your team and a bundle ID prefix nobody else uses:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   V2T_BUNDLE_ID_PREFIX = com.yourname
   ```
   Find the Team ID in Xcode ▸ Settings ▸ Accounts (sign in with your Apple ID first), or pick the team once under Signing & Capabilities and copy it from the build settings. Then run `xcodegen generate`.
2. Turn on **Developer Mode** on the iPhone (Settings ▸ Privacy & Security ▸ Developer Mode). Then on the watch (Settings ▸ Privacy & Security ▸ Developer Mode). Both restart.
3. Connect the iPhone to the Mac by cable (or have it on the same Wi-Fi), unlock it, and trust the Mac. Keep the watch unlocked, on its charger or on your wrist, near the phone. In Xcode ▸ Window ▸ Devices and Simulators, wait until the watch shows up and finishes "Preparing". This can take a few minutes the first time.
4. Open `Voice2TextWatch.xcodeproj`, choose the **Voice2TextWatch** scheme and your watch as the destination, and press Run.
5. The first time, trust the developer on the watch (Settings ▸ General ▸ VPN & Device Management) if it asks.

**7-day limit:** apps signed by a free Personal Team expire after 7 days. Run from Xcode again to re-sign (your pairing settings are kept).

## Pair with the Mac

1. Start Voice2Text on the Mac and open its Settings. It shows the host name (e.g. `Cemres-MacBook-Pro.local`), IP address, port and a 6-digit pairing code.
2. On the watch, the first launch opens **Pair with your Mac**. Type the address (the `.local` name or the IP; `:port` is optional and defaults to 47800). Tap **Code** to enter the 6 digits on the number pad.
3. Tap **Test & save**. It shows the Mac's name, model and whether it's ready, then opens the dictation screen. If the Mac is off right now, use **Save anyway**.

The watch and Mac must be on the same network. If the `.local` name doesn't resolve (this can happen when the watch reaches the network through the iPhone), use the Mac's IP instead. Giving the Mac a fixed IP in your router keeps it from changing.

## Use

- **App strip (top):** swipe left/right or turn the Digital Crown to choose the Mac app that receives the text ("Front app" = whatever is in front). Your choice is remembered.
- **Dictate button:** tap to record. The screen shows a listening animation, the timer and "→ Slack". Tap anywhere to stop and send, X to cancel. No transcript is shown on the watch.
- **After stop:** the rings contract into a spinner, then a check ("Sent to Slack", "... by voice", "Copied on Mac", "Saved, will send later") and the watch returns to the idle screen after ~2 s.
- **Errors** (Mac unreachable, wrong code, no model, busy, timeout) show what to fix. **Retry** re-sends the same recording without re-recording. The audio is deleted after a successful send.
- **Complication:** add "Dictate" (Voice2Text) to a watch face or the Smart Stack. Tapping it opens the app and starts recording right away (via `voice2text://record`; not yet tested on a real watch).

## Debug hooks (Debug builds only)

Launch arguments override the saved settings for one run, so the simulator can test without typing anything:

```sh
xcrun simctl launch <udid> com.cemreuludag.voice2text.watch \
  -v2t.host localhost -v2t.code 123456 -V2TSmokeTest YES    # sends 1 s of generated silent AAC
#                                     -V2TRecordTest YES    # records 3 s from the mic, then sends
```

The simulator shares the Mac's network, so `localhost` reaches a Mac app (or a mock server) on port 47800.

## Watch experience v2 (see `../docs/WATCH_SPEC.md`)

- **Live words:** recording uses `AVAudioEngine` (16 kHz mono Int16), streams ~1 s chunks over a v2 session and shows `partial` live. The same PCM is written to a `.wav`. If streaming fails, or the Mac reports `apiVersion < 2`, the wav is uploaded with `POST /v1/dictations`, then queued.
- **Offline queue:** `Documents/Queue/<id>.wav` + `<id>.json`, max 50 items / 200 MB, sent oldest first with `deliver=history&recordedAt=…` on foreground, after a successful status check, and from a ~15 min background refresh.
- **One tap:** `voice2text://record` and the "Start Dictation" App Intent start recording on launch; `WKBackgroundModes: audio` keeps recording with the screen off; the safety stop (1/2/5/10 min, Settings) buzzes 10 s before.
- The rectangular complication is a static label: showing the last snippet or "N waiting" needs an App Group, which a free Personal Team can't be relied on to provision.
- Extra debug launch args: `-V2TToneInput YES` (generated tone instead of the mic), `-V2TRecordSeconds n`, `-V2TShowQueue YES`, `-V2TSimulateURL YES`. `simctl openurl voice2text://record` fails with error 115 in the simulator.
