# MeetFlow · Personal meeting workflow

MeetFlow uses the same setup every day. Whisper detects the spoken language on this Mac. Your summary is in English when Codex notes are on.

## Record a floating Google Meet window

1. Join with computer audio in Google Chrome. Confirm consent and silence unrelated tabs. This captures your microphone and all audible Chrome tabs.
2. Pick **Google Meet / Chrome** under **Audio source**. If you see **Allow microphone**, click it and approve the macOS prompt. If you see **Open microphone settings**, enable MeetFlow there and return to the app.
3. Press **Record now**. Approve system audio if macOS asks. Look for the red timer and check that **Other side** moves when someone speaks. If Detect call cannot verify the Meet room, you may also see a **Record Chrome** confirmation.
4. Press **Stop recording** when you leave. Open **Recordings** to see your transcript and notes. The source choice applies to this window’s manual starts only.

## Add the slides to your recap

Set this up once, outside a call. Go to **Setup**, leave **Generate English notes with Codex** on, and enable **Capture shared screens automatically**. Click **Allow screen recording** if needed. In macOS, grant MeetFlow access to screen and system audio. If asked to relaunch, reopen Setup and confirm the switch is on. For Google Meet, also click **Request access** in the Google Meet row and grant Accessibility. Click **Save**. Automatic audio starts are a separate choice.

Once a recording starts, leave the meeting visible. For Google Meet, use the full call tab in its own Chrome window. A small floating speaker window alone will not work for automatic scenes. MeetFlow checks the recorded app for a single meeting window and reads presenter labels on this Mac. It keeps slides only after detecting a remote presenter. No window picker is required for automatic capture.

- **Watching for shares** means no remote presentation is confirmed. **Presenting** shows the current number of scenes. The counter can stay at zero until the slide is stable and legible.
- **Turn off** stops checking for the rest of this call. **Finish** stops checking and keeps selected scenes. **Remove** stops checking and clears them. A pause suspends automatic checks and resuming restarts them. Stopping the recording ends all checks.
- If the window is unrecognized or you miss a share, click **Turn off** or **Finish**, then **Add screen context…** or **Add more…** to choose a window manually. Manual sharing requires a fresh choice after a pause.

The detector uses the recorded app, window and sharing indicators. It can miss unusual window titles, hidden banners, multiple meetings or rapid slide changes. Keep unrelated messages out of view. It samples the meeting window locally even while looking for a presentation. A misleading label can produce a false detection.

MeetFlow checks the selected window about every three seconds. It looks for stable content and prefers distinct slides with text and numbers. It can miss short changes, diagrams with little text and presentations with many faces. The first text recognition pass can take longer while macOS loads its model. No full video is saved. Imported videos still use audio only.

Up to six still images, the text read on this Mac and timestamps go to OpenAI through Codex with the final recap request. A still can include participant names, faces or anything else shown in that window. Keep private information out of view. The recap uses references like **[Screen 00:12:30]** for useful on-screen details. Check the transcript for decisions. The local images are removed after notes succeed. If processing fails, they remain in the meeting folder in `.meetflow-scenes.json` for retries. Deleting that file prevents future image submissions. It cannot recall a request already sent.

## Read live captions

During a recording enable **Live transcript**. Click **Open** to expand a folded draft or **Hide** to collapse it. If a model is missing, use **Download** and wait for **Waiting for speech**. **Retry** restarts a failed download or caption stream. Captions begin after the live model is ready. The full transcript uses the separate bundled Whisper model after the call.

The **Other side** meter moves with incoming audio. **Untested** in Setup means the optional calibration tone has not been run. It is separate from what the meter is hearing now.

## One-time setup

Click **Setup** (⌘,). Automatic recording and notes are independent. Automatic screen context requires notes.

- **Record meetings automatically** watches Zoom, Lark, Tencent Meeting, VooV and Google Meet. Allow the microphone and click **Play test tone** first. Pause other playback during the short test. The test briefly captures system playback and deletes its file. Manual starts can skip the test.
- **Generate English notes with Codex** sends new transcripts and meeting context to OpenAI through your ChatGPT login. Audio stays local. Check workplace rules and participant consent before enabling either switch.

For automatic Google Meet detection, click **Request access** to grant Accessibility access to MeetFlow. Keep the full Meet tab visible in a separate Chrome window. The detector looks for a room URL and a leave button. A floating window alone can be missed. Manual Chrome audio recording works without Accessibility. Automatic screen detection for Chrome always needs it.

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
