# MeetFlow · Personal meeting workflow

The default notes language is English. The local speech recognizer detects language automatically. You can pin the input language to English or Chinese separately from the language of the notes.

## Before the first call

1. Open MeetFlow. In **Settings** (⌘,), select the desktop apps you use. Microphone and system audio access are separate. Click **Allow**, then pause other playback and click **Play test tone**. The test briefly captures all system playback and deletes its temporary file. The meeting recorder itself only targets the selected call app.
2. For Google Meet in Chrome, open **Accessibility settings** and grant access to MeetFlow. If the app is missing from the list, use **+** to add the actual app bundle and relaunch it. Keep Meet in a separate visible window and silence other tabs. MeetFlow checks the meeting URL and a leave button through macOS Accessibility. It does not save browser content.
3. Get participants' consent and confirm workplace recording and cloud-processing rules. Turn on **Start and stop recording automatically**. If your first test should stay entirely local, leave **Generate notes with Codex** off. Click **Save workflow**.
4. To get automatic notes for new meetings, check ChatGPT sign-in with `codex login status`, enable **Generate notes with Codex**, select English and save. This sends transcripts and meeting context to OpenAI through Codex. Audio stays local. The **Open at login** button is optional and applies immediately.

## During a call

- MeetFlow watches selected audio clients. Desktop clients require microphone activity. Chrome also needs a verified Meet call with input or output. A three-second start delay helps reject brief signals. If two unrelated meeting apps are active at once, detection waits.
- The menu bar shows elapsed recording time. **Pause** affects the local recorder. Muting the microphone inside a meeting app may leave the separate microphone track recording.
- Use headphones to limit echo. Close other audio sources in the same meeting app or Chrome. App-level capture cannot isolate individual browser tabs. If a target is missing, the recorder refuses to fall back to all playback.
- Turning off automatic recording ends any automatic session immediately. A manual recording still needs a recognized call. Stop a manual recording yourself. A manual stop prevents automatic restart until the call has ended.

## After a call

The normal stop delay is about 15 seconds after the call releases the mic and the remote track goes quiet. Automatic recordings under 10 seconds may be discarded. Silence for 10 minutes, a 5-hour limit, sleep or losing the source can stop a recording. Check both ends of important calls.

Each meeting has its own folder under `~/Recordings/MeetFlow/`. Open **Manage recordings** to review, export or retry. A recorded meeting produces stereo `audio.m4a` (mic left, call right), `transcript.json`, `transcript.md`, `meta.json` and, if enabled and successful, `summary.md`. Imported files use `source.m4a`. Retain only the files you need.

Local Whisper handles speech recognition. Optional remote speaker separation uses another local model. Verify proper names, figures, assignments and timecodes against the transcript and audio. English notes contain an overview, decisions, action items with owners and deadlines, and open questions.

The app persists session state and recovers interrupted work. An offline-only session is excluded from automatic summarization even after you turn on Codex later. For authorized sessions, a network outage or a missing login leaves local artifacts available for retry. A retry can consume additional quota. Stop future sends by switching notes off. Requests already sent cannot be recalled.

## Before relying on automatic capture

Test a consented call in each client with two devices for 90 seconds. Say distinct phrases near both ends, assign an owner and due date, then leave. Confirm both tracks play back and the start, stop and notes are correct. Repeat while joining muted, switching headsets and joining back-to-back calls. Check that ordinary browser microphone use, Zoom audio tests and Lark voice messages do not start an unwanted recording. Avoid automatic recording on clients that fail these checks.
