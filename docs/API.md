# Watch ↔ Mac API contract (v1 + v2)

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
Error codes and statuses: `unauthorized` 401, `bad_request` 400 (404/405/413 for unknown route, wrong method, too large), `forbidden` 403 (hook endpoint, non-loopback), `unknown_session` 404, `busy` 409, `no_model` 503, `transcription_failed` 500 (`"No speech detected."` when there's no speech), `paste_failed`.

## Endpoints

### `GET /v1/status`  (no auth)
```json
{ "name": "Cemre's MacBook Pro", "apiVersion": 2, "model": "Parakeet TDT 0.6B v3", "ready": true,
  "features": ["streaming", "voiceRouting", "deliver", "replies"] }
```
`ready` is false while no model is installed or loaded. `apiVersion` is 2 for Macs that implement the v2 section below; `features` is absent on v1 Macs. Clients must ignore unknown fields.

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

### `POST /v1/dictations?target=<bundleId>&deliver=<paste|history>&recordedAt=<ISO8601>`
- The body is the raw audio file. Headers:
  - `Content-Type: audio/mp4` (AAC `.m4a`, what the watch sends) or `audio/wav`
  - `X-Audio-Duration: <seconds, float>` (optional; the Mac computes it if missing)
- `target` is optional. If it's left out, the text is pasted into the frontmost app.
- *(v2)* `deliver` is optional, default `paste`. `history` means: transcribe, save to History, copy to the clipboard and show the "sent later" card, but **don't paste** (used for queued recordings).
- *(v2)* `recordedAt` is optional: when the audio was recorded (ISO 8601 with time zone). History uses it as the dictation's date.
- *(v2)* Voice routing (WATCH_SPEC §2) applies, unless `deliver=history`.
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
*(v2)* Responses also include `"routedBy": "voice" | "target" | "frontmost" | "none"`, which says how the destination app was chosen (`none` for `deliver=history`). `targetApp` is the app actually used.

`pasted:false` (with a 200) means the text was transcribed and copied but couldn't be pasted, e.g. the Accessibility permission is missing or the app has quit. The watch shows "Copied to clipboard" in that case.

## v2: streaming sessions (live text)

One session per dictation. There's at most **one active session** at a time; creating a new one cancels any older active session. A session expires after 60 s without a request.

### `POST /v2/sessions`
Body (JSON): `{ "target": "<bundleId or null>", "sampleRate": 16000, "format": "pcm_s16le" }`
→ `201 { "sessionId": "<uuid>" }`. Returns `409 busy` if a Mac hotkey dictation or v1 upload is being transcribed right now.

### `POST /v2/sessions/<id>/audio?seq=<n>`
- Body: raw little-endian Int16 PCM, mono, 16 kHz (≈1 s ≈ 32 KB per chunk; any size up to 1 MB).
- `seq` starts at 0 and increases by 1 per chunk. A repeated `seq` (a retry) is acknowledged and not appended twice. A gap returns `409 {"error":"bad_request","message":"Missing chunk <n>"}`, and the client resends from that number.
- → `200 { "received": <n>, "partial": "text so far", "audioSec": 12.4 }`. `partial` may lag behind the audio by about a second; it is `""` until the first partial pass finishes.

### `POST /v2/sessions/<id>/finish`
Body (JSON): `{ "target": "<bundleId or null>", "deliver": "paste" | "history" }`. `target` here overrides the session's.
→ the same 200 body as `POST /v1/dictations` (including `routedBy`). The session is closed afterwards. The client should allow 120 s.

### `DELETE /v2/sessions/<id>`
Cancels and discards the audio. → `204`.

Unknown or expired session → `404 {"error":"unknown_session"}`.

## Claude Code replies (`replies` feature)

The Mac captures Claude Code's finished replies (via a `Stop` hook) and the watch fetches them. See `docs/READBACK_SPEC.md`.

### `GET /v1/replies?since=<replyId|empty>&wait=<seconds, max 25>`
Watch pairing token required. Long-poll: returns as soon as there is a reply newer than `since`, or after `wait` seconds with an empty list (`wait` defaults to 0). Other requests are not blocked while it waits.
- `since` is the `id` of the newest reply the client has. **Empty or missing means "only replies that arrive from now on".** An unknown `since` (e.g. evicted) returns every stored reply.
- The Mac keeps the last 20 replies, in memory only.
```json
{ "replies": [ { "id": "7C1F…", "createdAt": "2026-05-01T10:20:30Z", "title": "Claude · Voice2Text",
                 "text": "Done. I fixed the test and [code] …", "speech": "Done. I fixed the test and …" } ] }
```
- `text`: Markdown stripped, code blocks shown as `[code]`, at most 2,000 characters (ends with "…"). `speech`: the same without `[code]` markers and bullet glyphs, at most 1,000 characters. `title`: "Claude" plus the project folder name.
- Which replies are queued depends on the Mac setting "Send Claude Code replies to the watch" (Off / After a watch dictation, within 10 minutes, into a terminal or editor / Always).

### `POST /v1/hooks/claude-code`  (not for the watch)
Called by Claude Code's `Stop` hook on the Mac itself. Only accepted from loopback (`127.0.0.1` / `::1`; otherwise `403 forbidden`) and with the header `X-Voice2Text-Hook: <hook token>` (a random token, separate from the pairing code; wrong or missing → `401`). The body is Claude Code's hook JSON (`session_id`, `transcript_path`, `cwd`, `last_assistant_message`, …). Returns `202 {}` at once and processes in the background. A `transcript_path` is read only if it is a `.jsonl` file under `~/.claude/projects/`.

## Audio the watch sends

- v1: AAC `.m4a` or 16 kHz mono 16-bit `.wav`. The Mac decodes with AVFoundation and converts to what the engine needs (16 kHz mono Float32).
- v2 sessions: raw 16 kHz mono Int16 PCM chunks (above).

## WPM definition

`words` = the transcript split on whitespace (tokens with no letters/digits dropped). `wpm = words / (durationSec / 60)`. History and the dashboard use the same definition.
