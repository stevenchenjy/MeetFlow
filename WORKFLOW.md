# MeetFlow · Personal meeting workflow

MeetFlow uses the same setup every day. Whisper detects the spoken language on this Mac. Your summary is in English when Codex notes are on.

## Record a meeting

**Meeting apps** in Setup lists the clients enabled in this profile. The defaults are Lark, Zoom, Tencent Meeting and VooV on the desktop, plus Google Meet in Chrome. One prompt setting covers them all. MeetFlow records one call at a time. If two apps are active, choose one under **Audio source**. **Chrome Accessibility** shows the extra permission for Meet detection only. It does not confirm that a slide was captured.

Open MeetFlow and allow microphone access. Leave **Ask to record meetings** on in **Setup**. The app checks supported meeting apps locally while it runs. For Google Meet, allow Accessibility and keep the full call tab visible until linked. For a prompt after each login, enable **Open at login**.

1. Join your meeting. After about three seconds of a stable call signal, a small **Record this meeting?** panel appears near the top right of the display with the pointer. It leaves keyboard focus with your call.
2. Once everyone agrees, click **Record**. Recording starts when the next check confirms that meeting. If Meet briefly hides its controls, MeetFlow waits up to four seconds for the same room. Check for the red timer. Nothing before approval is recorded. **Skip** or a minute without an answer dismisses the prompt. Use **Record now** if you change your mind.
3. Leave the meeting normally. A countdown gives the call about 15 seconds to reconnect. If it stays disconnected, MeetFlow stops and saves your recording, then starts the local transcript and any enabled notes. A change to a different verified Google Meet room stops the old recording immediately.
4. A single notification tells you when the recap or transcript is ready. Open **Meeting library** to read it. You can always click **Stop recording** yourself.

## Read and organize your meetings

Click **Meeting library** in the main panel or press **⌘L** while the panel is active. Select a meeting on the left to read its **Summary**. Switch to **Transcript** to check the original wording. If the summary is still processing, the reader shows its status and refreshes when it finishes.

- Choose **Summaries** to see meetings with notes. Search for a title, date or words from a recap. Combine terms to narrow the list.
- **Pin** keeps a meeting at the top. **Pinned** shows only your pins. **Rename** changes the title in the library. Clear the name to restore the original.
- **Copy summary** copies the original Markdown. You can read earlier summaries immediately. Each meeting still has one local `summary.md`, with its title and pin saved separately in `.meetflow-library.json`. Organizing and reading your library use no Codex quota.

## Keep a Google Meet tab connected in the background

[MeetFlow Slides 0.2.0](chrome/README.md) needs MeetFlow 0.1.9 or newer. Follow the [one-time setup](chrome/README.md#one-time-setup) to allow access to `meet.google.com`. If upgrading an existing unpacked install, update the helper and reload the extension once. In Meet, set **More options → Settings → General → Automatic picture-in-picture** to **Never automatically show**. A floating window can take the slides out of the tab.

1. Join the call and keep the full Meet tab selected. With everyone’s consent, click **Record** in MeetFlow. The Mac grants access to the approved room while automatic screen capture is enabled.
2. Wait for **Meet tab linked** or a Meet tab slide count in the Mac panel. Now you can switch tabs. **ON** waits for a presenter, **SCAN** checks for a stable slide and **LIVE** sends a candidate to the Mac. Check the Mac’s count to see how many it kept.
3. If the badge says **TAB**, return to the meeting. Click **MeetFlow Slides** once to use full-tab capture, or keep Meet visible in a separate window. Full-tab capture may include names, faces and chat. While linked normally, clicking the extension disconnects slides. After a reload or disconnection, click the extension on the original meeting to reconnect manually.

Automatic linking checks the room, call controls and remote presenter labels. It samples the identified presentation video. Hidden controls, a frozen video or changes to Meet can cause missed slides. The helper holds a short-lived grant, room code and at most one current image under `~/.config/meetflow/chrome-bridge/`. The recap keeps its usual six-image limit. Stopping the recording revokes the grant. The Mac still controls audio and can hear other audible Chrome tabs.

## Browse during a Google Meet call

Without a linked extension, [drag the Meet tab into its own Chrome window](https://support.google.com/chrome/answer/2391819?co=GENIE.Platform%3DDesktop&hl=en). Keep that window visible with Meet selected and browse in a second window. Silence other Chrome audio. The recorder can hear other tabs in either window.

| Situation | What happens |
| --- | --- |
| Meet stays visible in a dedicated window | MeetFlow can keep checking that window for stable shared slides while you work elsewhere. It saves up to six stills from the meeting view. |
| **Meet tab linked** appears | You can switch tabs. The extension continues checking the approved Meet tab. Keep the presentation in that tab. |
| You switch tabs without a link | Automatic snapshots pause. Return to the same Meet tab. If the same Chrome microphone stays connected, MeetFlow allows up to a minute to recover the room. Otherwise the usual 15-second countdown applies. |
| You use the manual window picker | Any tab shown in that window can enter the recap. Keep unrelated content out of that window. |

## Record a floating Google Meet window

1. Join with computer audio in Google Chrome. Confirm consent and silence unrelated tabs. This captures your microphone and all audible Chrome tabs.
2. Pick **Google Meet / Chrome** under **Audio source**. If you see **Allow microphone**, click it and approve the macOS prompt. If you see **Open microphone settings**, enable MeetFlow there and return to the app.
3. Press **Record now**. Approve system audio if macOS asks. Look for the red timer and check that **Other side** moves when someone speaks. If Detect call cannot verify the Meet room, you may also see a **Record Chrome** confirmation.
4. When MeetFlow cannot verify the room, **Auto-stop on audio disconnect** waits for Chrome audio to disconnect. Other tabs may keep it active. If the timer keeps running after you leave, click **Stop recording**. The source choice applies to this window’s manual starts only.

## Add the slides to your recap

Set this up once, outside a call. Go to **Setup**, leave **Generate English notes with Codex** on, and enable **Capture shared screens automatically**. Click **Allow screen recording** if needed. In macOS, grant MeetFlow access to screen and system audio. If asked to relaunch, reopen Setup and confirm the switch is on. For Google Meet, also click **Request access** in the Chrome Accessibility row and grant Accessibility. Click **Save**. Screen capture starts only during a recording you approve or start yourself.

Keep the meeting visible unless you have linked the Google Meet tab. A small floating speaker window alone will not work for automatic scenes. MeetFlow checks the recorded app for a single meeting window and reads presenter labels on this Mac. It keeps slides only after detecting a remote presenter. No window picker is required for automatic capture.

- **Watching for shares** means no remote presentation is confirmed. **Presenting** shows the current number of scenes. The counter can stay at zero until the slide is stable and legible.
- **Waiting for meeting window** means MeetFlow could not verify a single window for capture. Snapshots pause. Keep the full call visible and close any duplicate view of the same meeting. If you see a countdown, return to the same Meet tab before it expires.
- **Turn off** stops checking for the rest of this call. **Finish** stops checking and keeps selected scenes. **Remove** stops checking and clears them. A pause suspends automatic checks and resuming restarts them. Stopping the recording ends all checks.
- If the window is unrecognized or you miss a share, click **Turn off** or **Finish**, then **Add screen context…** or **Add more…** to choose a window manually. Manual sharing requires a fresh choice after a pause.

The detector uses the recorded app, window and sharing indicators. It can miss unusual window titles, hidden banners, multiple meetings or rapid slide changes. Keep unrelated messages out of view. It samples the meeting window locally even while looking for a presentation. A misleading label can produce a false detection.

MeetFlow looks for automatic shares about every six seconds, then checks about every three seconds during a presentation. In Low Power Mode or under serious thermal pressure, those intervals double. **Slides paused while Mac cools** means automatic checks have stopped under critical thermal pressure. They resume after the Mac cools. Audio continues independently. A manually selected window uses its own sampling loop. It looks for stable content and prefers distinct slides with text and numbers. It can miss short changes, diagrams with little text and presentations with many faces. The first text recognition pass can take longer while macOS loads its model. No full video is saved. Imported videos still use audio only.

The temporary screen file is capped at 4 MB per meeting, including the text and encoded images. Up to six still images, the text read on this Mac and timestamps go to OpenAI through Codex with the final recap request. A still can include participant names, faces or anything else shown in that window. Keep private information out of view. The recap uses references like **[Screen 00:12:30]** for useful on-screen details. Check the transcript for decisions. The local images are removed after notes succeed. If processing fails, they remain in the meeting folder in `.meetflow-scenes.json` for retries. Deleting that file prevents future image submissions. It cannot recall a request already sent.

## Long meetings

Audio takes most of the recording space. The two raw tracks grow until local transcription and archiving finish, and the compressed archive can briefly coexist with them. Allow extra disk space for processing. File size varies with the devices and duration. A failed archive can leave the raw tracks in the meeting folder. The six-image limit stays the same regardless of meeting length.

To reduce work during a call, leave **Live transcript** off when you only need the final transcript. If needed, select **Finish** under screen context to keep existing stills and end visual checks early.

## Read live captions

During a recording enable **Live transcript**. Click **Open** to expand a folded draft or **Hide** to collapse it. If a model is missing, use **Download** and wait for **Waiting for speech**. **Retry** restarts a failed download or caption stream. Captions begin after the live model is ready. The full transcript uses the separate bundled Whisper model after the call.

The **Other side** meter moves with incoming audio. **Untested** in Setup means the optional calibration tone has not been run. It is separate from what the meter is hearing now.

## One-time setup

Click **Setup** (⌘,). Meeting prompts and notes are independent. Automatic screen context requires notes.

- **Ask to record meetings** watches Zoom, Lark, Tencent Meeting, VooV and Google Meet. Allow microphone access. **Play test tone** is optional. Pause other playback during the short test. The test briefly captures system playback and deletes its file. Manual starts can skip the test.
- **Generate English notes with Codex** sends new transcripts and meeting context to OpenAI through your ChatGPT login. Audio stays local. Check workplace rules and participant consent before enabling either switch.

For automatic Google Meet detection, click **Request access** to grant Accessibility access to MeetFlow. Keep the full Meet tab visible until linked. The detector looks for a room URL and a leave button. A floating window alone can be missed. Manual Chrome audio recording works without Accessibility. Automatic screen detection for Chrome always needs it.

Click **Save**. The main panel displays your current prompt and notes settings. **Open at login** is optional and applies immediately. If an update prompts for permission again, grant it to the current copy of MeetFlow.

## During a call

- To offer a recording, MeetFlow checks for an active call in a supported app. Desktop clients require microphone activity. Chrome also needs a verified Meet call with input or output. A three-second delay helps reject brief signals. If two unrelated meeting apps are active at once, detection waits.
- The menu bar shows elapsed recording time. **Pause** affects the local recorder. Muting the microphone inside a meeting app may leave the separate microphone track recording.
- Use headphones to limit echo. Close other audio sources in the same meeting app or Chrome. App-level capture cannot isolate individual browser tabs. If a target is missing, the recorder refuses to fall back to all playback.
- Turning off **Ask to record meetings** silences prompts. End detection still applies to new manual recordings. A manual stop or Skip suppresses another invitation for that call. A failed start requires another explicit click.
- If **No call signal · Stop manually** appears, the app is waiting for an audio connection it can track. Use **Stop recording** if the meeting finishes before the signal appears.

## After a call

For a desktop client, the app checks that the original client’s input and output streams have stopped and that remote audio is quiet. A quiet conversation alone does not end the recording. A client that keeps audio devices open after leaving can delay detection. For Google Meet, a live link to the same room and Chrome audio keep the recording active when the tab is hidden. Without that link, the same uninterrupted Chrome microphone can extend the recovery window to one minute, including the countdown. Chrome audio output alone cannot extend it. If another tab keeps the same microphone open after you leave, use **Stop recording** to end promptly.

A missing Meet window while Chrome still has audio does not reset your choice. If MeetFlow loses the room and stops, it saves your audio and sends one recovery notice. Return to the call and click **Record now** to start a new file. A sustained Chrome audio disconnect clears the previous choice so a genuine rejoin can prompt again. A new verified room always requires fresh approval.

Even short approved recordings are kept. The duration limit, sleep or a lost audio source can end a session. Check both ends of important calls.

Each meeting has its own folder under `~/Recordings/MeetFlow/`. Open **Meeting library** to review, export or retry. A recorded meeting produces stereo `audio.m4a` (mic left, call right), `transcript.json`, `transcript.md`, `meta.json` and, if enabled and successful, `summary.md`. Imported files use `source.m4a`. Retain only the files you need.

Local Whisper handles speech recognition. Optional remote speaker separation uses another local model. Verify proper names, figures, assignments and timecodes against the transcript and audio. English notes lead with the meeting subject and outcome. The personal recap format pairs each item with a few memory cues. Changes made during the call count as completed work. Only agreed actions still open at the end belong in follow-up. The in-app recap uses supplied meeting evidence. It does not search calendars or cloud documents.

The app persists session state and recovers interrupted work. An offline-only session is excluded from automatic summarization even after you turn on Codex later. For authorized sessions, a network outage or a missing login leaves local artifacts available for retry. A retry can consume additional quota. Stop future sends by switching notes off. Requests already sent cannot be recalled.

## Before relying on detection

Test a consented call in each client with two devices for 90 seconds. Say distinct phrases near both ends, assign an owner and due date, then leave. Confirm both tracks play back and the start, stop and notes are correct. Repeat while joining muted, switching headsets and joining back-to-back calls. Check that ordinary browser microphone use, Zoom audio tests and Lark voice messages do not start an unwanted recording. Avoid automatic recording on clients that fail these checks.
