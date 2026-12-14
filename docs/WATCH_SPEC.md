# Watch experience v2 — spec

Goal: dictating from the Apple Watch (Series 7, watchOS 10+) should be **fast to start, instant to see, and never lost**.
Four features. The wire protocol is in [API.md](API.md) (v2 section). Mac-only behaviour is marked **Mac**; watch-only behaviour is marked **Watch**.

---

## 1. Live words as you speak

**What the user sees**
- **Watch:** while recording, the words appear on the watch screen within about 1–2 s of being spoken. The newest line stays in view and older lines scroll up. A level meter and a timer stay visible.
- **Mac:** the recording overlay (Panel / Notch / Capsule) shows the latest words under the waveform. This is true for watch dictations *and* hotkey dictations.
  - Panel: one line of text, newest words, truncated at the head ("…ten minutes late").
  - Capsule: grows into a wider pill with one line of text next to the bars.
  - Notch: the island grows a second row below the notch with one line of text.
- **When the user stops:** the final transcript (from the full recording, which is the most accurate) replaces the live text, then it's pasted as today.

**How it works**
- **Watch:** records with `AVAudioEngine` (input tap → 16 kHz mono Int16 PCM) instead of `AVAudioRecorder`.
  - It sends ~1 s chunks to the Mac over a v2 *session* (API.md §v2), one request at a time, in order.
  - Each chunk's response carries the current partial transcript.
  - It also keeps writing the PCM to a local file, so the whole recording survives a dropped connection (see §3).
- **Mac:** collects the chunks for a session. After each chunk, if no partial pass is already running, it re-transcribes the audio so far with the selected model and stores the result as `partial`.
  - Partial passes are throttled to at most one every 0.8 s and skipped while one is in progress.
  - For recordings over 60 s, partials only transcribe the **last 30 s**. The final pass always uses everything.
  - Speech trimming (Skip non-speech audio) applies to the final pass only.
- **Mac hotkey dictation:** the same throttled partial passes run over the mic buffer while recording, feeding the overlay.
- **Fallback:**
  - If `GET /v1/status` reports `apiVersion < 2`, the watch uses the v1 single upload, with no live text.
  - If streaming fails mid-recording (network error), the watch keeps recording locally. On stop it falls back to uploading the local file with `POST /v1/dictations`. If that fails too, the recording goes to the queue (§3).

**Acceptance**
- On localhost/LAN, the partial text updates at least every 2 s during speech.
- The final text equals what a v1 upload of the same audio would give.
- Killing the network mid-recording loses no audio.

---

## 2. Say the app name first ("voice routing")

**What the user sees:** they say *"Slack, running ten minutes late"*. "running ten minutes late" is pasted into Slack, whatever the picker on the watch says. The watch result shows "→ Slack (by voice)". This works the same from the Mac hotkey.

**Rules (Mac, applied to the final transcript)**
1. Only if Settings → *Route by saying the app name* is on (**default on**).
2. Candidates:
   - the names of running regular apps;
   - their **aliases** (Settings: a small editable table, e.g. "messages" → Messages, "chat" → Slack, "mail" → Mail; prefilled with sensible defaults);
   - app names with "app" removed.
3. **Matching:**
   - The transcript must **start** with an optional `to `, `in ` or `into `, then a candidate (case-insensitive, whole words, at most 3 words).
   - Then **punctuation** (`,` `:` `.` `—` `-`), or the spoken word "colon".
   - Example: "Slack, running late", "To Notes: buy milk", "Mail colon hi Sam".
   - "Notes from the meeting were…" does **not** match: there's no punctuation after "Notes".
4. **On a match:**
   - Strip the prefix, plus leading whitespace and punctuation.
   - Capitalise the first letter of what remains.
   - Use that app as the target, ignoring the picker and the frontmost app.
   - If the app isn't running, launch it (it's installed), wait until it's frontmost (≤ 3 s), then paste.
5. History stores the stripped text and the routed app.

**Acceptance:** unit tests cover:
- matching (the examples above, plus near-misses);
- alias lookup;
- stripping and capitalisation;
- "colon";
- running vs installed-but-not-running apps.

---

## 3. Never lose a dictation (offline queue)

**What the user sees**
- **Watch:** if the Mac can't be reached (wrong Wi-Fi, Mac asleep, app not running), the recording is **saved**. The status reads "Saved — will send when your Mac is reachable", with a gentle haptic. A small badge on the main screen shows the queue count ("2 waiting"). Tapping the badge opens the queue list, where each item shows date, duration and target, with **Send now** and **Delete**.
- When the Mac becomes reachable again, the queue sends itself, oldest first. The trigger is any of:
  - the app comes to the foreground;
  - a background refresh;
  - a successful status check;
  - the user taps Send now.
- **Mac:** queued items arrive with `deliver=history`. They are **not pasted**: pasting old text into whatever is in front would be surprising.
  - They're added to History (source `watch`, with the original recording time).
  - They're copied to the clipboard.
  - They show the transcript card "From watch · sent later" with Copy, using the existing card UI (15 s lifetime).
  - If several arrive together, the card shows the newest and says "+2 more in History".

**How it works (Watch)**
- The queue lives in the app's Documents folder: one `.wav` (16 kHz mono PCM, written while recording) plus one `.json` sidecar per item: `{id, recordedAt, durationSec, targetBundleId?, targetName?, attempts}`.
- Items are sent with `POST /v1/dictations?deliver=history&recordedAt=<ISO8601>&target=…` and `Content-Type: audio/wav`. After a 2xx response the files are deleted.
- `4xx` other than 401/409/503 (e.g. `transcription_failed: No speech detected`): drop the item and show it once in the list as "Couldn't transcribe".
- `401`: keep the item and prompt to re-pair. `409` / `503` / network errors: keep the item and retry later.
- Background: `WKApplication.shared().scheduleBackgroundRefresh` every ~15 min while the queue isn't empty. This is best effort, since watchOS decides when it runs.
- Cap: 50 items or 200 MB. When over the cap, the oldest item is deleted and the user is warned in the list.

**Acceptance:** with the Mac app quit, record → it's saved in the queue. Start the Mac app and foreground the watch app → it's sent, appears in Mac History with the original time, and isn't pasted.

---

## 4. One tap from the watch face

**What the user sees**
- A **"Dictate" complication** (accessoryCircular, accessoryCorner, accessoryInline, accessoryRectangular).
  - The rectangular one shows the last transcript snippet or "2 waiting".
  - Tapping any of them opens the app **already recording**. The recording haptic plays within ~0.5 s of the app appearing.
- **Shortcuts / Siri:** an App Intent "Start Dictation" (`openAppWhenRun = true`) that also opens the app recording. This lets the user say "Hey Siri, start dictation in Voice2Text" or add it to the Smart Stack.
- **Recording keeps going with the wrist down** (screen off). This uses the `audio` background mode (`WKBackgroundModes: [audio]`) with an active `AVAudioSession` (`.record` category).
  - Safety stop at **5 minutes** (Settings on the watch: 1 / 2 / 5 / 10 min), with a haptic 10 s before.
- **Stop:** tap the big button. Raising the wrist shows the live text and the stop button.

**Acceptance:**
- In the simulator, the URL `voice2text://record` (or the intent) starts recording on launch.
- On the device, recording continues with the screen off. *(Device-only checks are listed for the user; agents can't run them.)*

---

## Out of scope (later)
- Local AI clean-up and per-app styles.
- Spoken commands ("new line", "scratch that").
- iPhone relay.
- Noise processing on the watch mic.
