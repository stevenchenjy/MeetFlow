# MeetFlow · Personal meeting workflow

MeetFlow uses the same setup every day. Whisper detects the spoken language on this Mac. Your summary is in English when Codex notes are on.

## Record a floating Google Meet window

1. Join with computer audio in Google Chrome. Confirm consent and silence unrelated tabs. This captures your microphone and all audible Chrome tabs.
2. Pick **Google Meet / Chrome** under **Audio source**. If you see **Allow microphone**, click it and approve the macOS prompt. If you see **Open microphone settings**, enable MeetFlow there and return to the app.
3. Press **Record now**. Approve system audio if macOS asks. Look for the red timer and check that **Other side** moves when someone speaks. If Detect call cannot verify the Meet room, you may also see a **Record Chrome** confirmation.
4. Press **Stop recording** when you leave. Open **Recordings** to see your transcript and notes. The source choice applies to this window’s manual starts only.

## One-time setup

Click **Setup** (⌘,). The two switches are independent.

- **Record meetings automatically** watches Zoom, Lark, Tencent Meeting, VooV and Google Meet. Allow the microphone and click **Play test tone** first. Pause other playback during the short test. The test briefly captures system playback and deletes its file. Manual starts can skip the test.
- **Generate English notes with Codex** sends new transcripts and meeting context to OpenAI through your ChatGPT login. Audio stays local. Check workplace rules and participant consent before enabling either switch.

For automatic Google Meet detection, click **Request access** to grant Accessibility access to MeetFlow. Keep the full Meet tab visible in a separate Chrome window. The detector looks for a room URL and a leave button. A floating window alone can be missed. Manual Chrome recording does not require Accessibility.

Click **Save**. The main panel displays your current automatic recording and notes settings. **Open at login** is optional and applies immediately. If an update prompts for permission again, grant it to the current copy of MeetFlow.

## During a call

- For automatic starts, MeetFlow watches selected audio clients. Desktop clients require microphone activity. Chrome also needs a verified Meet call with input or output. A three-second start delay helps reject brief signals. If two unrelated meeting apps are active at once, detection waits.
- The menu bar shows elapsed recording time. **Pause** affects the local recorder. Muting the microphone inside a meeting app may leave the separate microphone track recording.
- Use headphones to limit echo. Close other audio sources in the same meeting app or Chrome. App-level capture cannot isolate individual browser tabs. If a target is missing, the recorder refuses to fall back to all playback.
- Turning off automatic recording ends any automatic session immediately. A manual recording needs an audio connection to the selected app. It can use the Mac’s default input when the client has no open microphone. Stop a manual recording yourself. A manual stop prevents automatic restart until the call has ended.

## After a call

The normal stop delay is about 15 seconds after the call releases the mic and the remote track goes quiet. Automatic recordings under 10 seconds may be discarded. Silence for 10 minutes, a 5-hour limit, sleep or losing the source can stop a recording. Check both ends of important calls.

Each meeting has its own folder under `~/Recordings/MeetFlow/`. Open **Recordings** to review, export or retry. A recorded meeting produces stereo `audio.m4a` (mic left, call right), `transcript.json`, `transcript.md`, `meta.json` and, if enabled and successful, `summary.md`. Imported files use `source.m4a`. Retain only the files you need.

Local Whisper handles speech recognition. Optional remote speaker separation uses another local model. Verify proper names, figures, assignments and timecodes against the transcript and audio. English notes contain an overview, decisions, action items with owners and deadlines, and open questions.

The app persists session state and recovers interrupted work. An offline-only session is excluded from automatic summarization even after you turn on Codex later. For authorized sessions, a network outage or a missing login leaves local artifacts available for retry. A retry can consume additional quota. Stop future sends by switching notes off. Requests already sent cannot be recalled.

## Before relying on automatic capture

Test a consented call in each client with two devices for 90 seconds. Say distinct phrases near both ends, assign an owner and due date, then leave. Confirm both tracks play back and the start, stop and notes are correct. Repeat while joining muted, switching headsets and joining back-to-back calls. Check that ordinary browser microphone use, Zoom audio tests and Lark voice messages do not start an unwanted recording. Avoid automatic recording on clients that fail these checks.
