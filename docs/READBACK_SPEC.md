# Read-back: Claude Code replies on the watch — spec

Goal: dictate to Claude Code from the watch, then **see (and hear) Claude's reply on the watch**, and dictate the next message. A conversation from your wrist.

Two stages:
- **Stage 1 (Mac):** capture replies, decide which go to the watch, and serve them.
- **Stage 2 (Watch):** show, speak and reply. This builds on the redesigned watch UI.

---

## How replies reach the Mac

Claude Code runs **hooks** on events. A `Stop` hook runs when Claude finishes a response and receives JSON on stdin (`session_id`, `transcript_path`, `cwd`, `hook_event_name`, …).

The hook is a one-line `curl` that forwards that JSON to the Mac app, so there's no script file to ship and nothing that needs Python:
```
curl -s -m 2 -X POST -H 'Content-Type: application/json' -H 'X-Voice2Text-Hook: <hookToken>' --data-binary @- http://127.0.0.1:47800/v1/hooks/claude-code >/dev/null 2>&1 || true
```
The app then reads `transcript_path` (JSONL), takes the **last assistant message's text blocks** and ignores tool calls. That is the reply.

- **Endpoint security:**
  - Accept only from loopback (`127.0.0.1` / `::1`).
  - Require `X-Voice2Text-Hook` = a random token stored in UserDefaults (separate from the watch pairing code).
  - Only read `transcript_path` if it's under `~/.claude/projects/` and ends with `.jsonl`.
- **The hook must never block or break Claude Code:** curl with a 2 s timeout, always exits 0, and the endpoint responds immediately (it processes asynchronously).

## Which replies go to the watch

Setting **"Send Claude Code replies to the watch"**: Off / **After a watch dictation (default)** / Always.
- "After a watch dictation": forward replies that finish within **10 minutes** of the last watch dictation pasted into a terminal or editor app. Terminal, iTerm, Ghostty, Warp, VS Code, Cursor, Zed, Xcode, plus Claude's own desktop app if present: keep a small list of bundle ids, and make it editable later.
- The window restarts with each watch dictation.

## Text for the watch

- **`text`:** cleaned for display.
  - Strip Markdown: headings, emphasis and links become their text.
  - Fenced code blocks become `[code]`; inline code backticks are removed.
  - Collapse blank lines.
  - Cap at 2,000 characters, ending with "…".
- **`speech`:** the same without `[code]` markers and bullet glyphs, suitable for `AVSpeechSynthesizer`. Cap at 1,000 characters.
- **`title`:** "Claude" plus the project folder name from `cwd` (e.g. "Claude · Voice2Text").

## API additions (add to docs/API.md)

- `POST /v1/hooks/claude-code`: loopback and hook token only; body is Claude Code's hook JSON. Returns `202 {}` at once.
- `GET /v1/replies?since=<replyId|empty>&wait=<seconds ≤ 25>`: the watch's pairing token. Long-poll:
  - Returns as soon as there's a reply newer than `since`, or after `wait` seconds with an empty list.
  - Response: `{ "replies": [ { "id": "…", "createdAt": "ISO8601", "title": "Claude · Voice2Text", "text": "…", "speech": "…" } ] }`.
  - Keep the last 20 replies in memory only.
- `GET /v1/status` `features` gains `"replies"`.

## Mac UI (Settings → Apple Watch, or a new "Claude Code" section)

- **"Connect Claude Code"** button. It installs the Stop hook into `~/.claude/settings.json`:
  - Merge JSON safely, preserving all existing settings and hooks.
  - Make a timestamped backup first (`settings.json.voice2text-backup-<date>`).
  - Mark our entry so it can be found again.
  - Show what will change before writing (a confirmation sheet with the exact JSON entry).
  - **Disconnect** removes only our entry.
- **Status:**
  - "Connected" / "Not connected", detected by reading the settings file.
  - The time of the last reply received.
  - A **"Send test reply"** button that pushes a sample reply to the watch queue.
- **The setting:** Off / After a watch dictation / Always.

## Watch (Stage 2, after the redesign is merged)

- **After a successful dictation**, if the Mac reports the `replies` feature, the app keeps long-polling `GET /v1/replies` while it's in the foreground. Stop after 3 minutes without a reply, or when the user leaves.
- **When a reply arrives:**
  - haptic;
  - a **reply card**: title, text scrollable with the Digital Crown, a **Play** button (`AVSpeechSynthesizer`, interruptible), and a **Reply** button (Dictate to the same target);
  - Done returns to idle.
- **Watch setting:** "Read replies aloud automatically" (default off).
- **Only while the app is open:** there are no push notifications (free developer account).

## Acceptance

- **Stage 1:**
  - Unit tests: transcript parsing (sample JSONL with tool calls and text blocks), Markdown cleaning, forwarding rules (time window, app list, Off/Always), and the long-poll (returns on new reply / on timeout).
  - Settings-file merge/unmerge tests: preserves existing content, idempotent, with backup.
  - A live loopback test with curl against a test instance.
- **Stage 2:** the simulator shows the reply card from a mock; device checks are listed for the user.
