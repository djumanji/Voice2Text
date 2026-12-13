# Watch ↔ Mac API contract (v1)

This file is the **only** coupling between `Mac/` and `Watch/`. Change it only on purpose, in both apps at once.

## Transport

- Plain HTTP on the home LAN. The Mac app listens on **port 47800**, on all interfaces.
- The watch calls `http://<host>:47800`, where `<host>` is what the user entered once at pairing: the Mac's Bonjour name (e.g. `Cemres-MacBook-Pro.local`) or its LAN IP.
- The Mac app's Settings / menu shows the host name, IP, port and pairing code, ready to type in.
- The Mac also advertises Bonjour `_voice2text._tcp` on 47800 for future clients. The watch doesn't depend on it.
- iCloud is **not** used, because free developer accounts can't use the iCloud capability.

## Auth

- Every request **except** `GET /v1/status` must send the header `X-Voice2Text-Token: <code>`.
- `<code>` is a 6-digit pairing code. The Mac generates it on first launch, keeps it until the user regenerates it, and shows it in Settings.
- Wrong or missing code → `401 {"error":"unauthorized"}`.

## Errors

Any non-2xx response has the JSON body `{"error": "<machine_code>", "message": "<human readable>"}`.
Error codes: `unauthorized`, `bad_request`, `no_model` (no speech model installed/selected), `transcription_failed`, `paste_failed`, `busy`.

## Endpoints

### `GET /v1/status`  (no auth)
```json
{ "name": "Cemre's MacBook Pro", "apiVersion": 1, "model": "Parakeet TDT 0.6B v3", "ready": true }
```
`ready` is false while no model is installed or loaded.

### `GET /v1/apps`
The regular (Dock-visible) apps open on the Mac, recently used first, not counting Voice2Text itself.
```json
{
  "apps": [
    { "bundleId": "com.tinyspeck.slackmacgap", "name": "Slack" },
    { "bundleId": "com.apple.Notes", "name": "Notes" }
  ],
  "lastUsedBundleId": "com.tinyspeck.slackmacgap"
}
```
`lastUsedBundleId` is the target of the last watch dictation (or null). The watch preselects it.

### `POST /v1/dictations?target=<bundleId>`
- The body is the raw audio file. Headers:
  - `Content-Type: audio/mp4` (AAC `.m4a`, what the watch sends) or `audio/wav`
  - `X-Audio-Duration: <seconds, float>` (optional; the Mac computes it if missing)
- `target` is optional. If it's left out, the text is pasted into the frontmost app.
- Synchronous: the Mac decodes → transcribes → saves to history → brings the target app forward → pastes (⌘V) → responds. The watch should allow up to 120 s.
- The text is always copied to the clipboard too, even when pasting fails.
- Max body size 50 MB (around 10+ minutes of AAC).

200 response:
```json
{
  "id": "5E2C…",
  "text": "Hey, I'll be there in ten minutes.",
  "words": 8,
  "durationSec": 2.9,
  "wpm": 165.5,
  "pasted": true,
  "targetApp": "Slack"
}
```
`pasted:false` (with a 200) means the text was transcribed and copied but couldn't be pasted, e.g. the Accessibility permission is missing or the app has quit. The watch shows "Copied to clipboard" in that case.

## Audio the watch sends

The watch records with AVAudioRecorder: AAC, 16 kHz, mono, `.m4a`. The Mac decodes with AVFoundation and converts to whatever the engine needs (16 kHz mono Float32).

## WPM definition

`words` = the transcript split on whitespace (tokens with no letters/digits dropped). `wpm = words / (durationSec / 60)`. History and the dashboard use the same definition.
