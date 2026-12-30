# MeetFlow for Mac

A local menu-bar app that detects calls, records your microphone and the meeting app separately, and transcribes the audio on your Mac. Optional Codex notes are in English by default. Speech recognition detects the spoken language, including English and Chinese.

**[Set up the workflow](WORKFLOW.md)** · **[Check the validation results](VALIDATION.md)** · **[Review the defaults](Sources/amanu/MeetFlow/MeetFlowProfile.swift)**

## Read and organize your summaries

Open [**Meeting library**](WORKFLOW.md#read-and-organize-your-meetings) from the main panel or press **⌘L** there. Search titles, dates and the full text of your summaries. Pin a meeting for quick access or give it a more useful title. Each meeting opens in the summary reader, with the transcript one tab away. Existing local notes appear automatically.

## Use one setup across meeting apps

**Meeting apps** lists the configured clients. One prompt setting covers Lark, Zoom, Tencent Meeting, VooV and Google Meet in Chrome. Record one call at a time. **Chrome Accessibility** is the additional permission for detecting Meet.

With [**MeetFlow Slides 0.2.0**](WORKFLOW.md#keep-a-google-meet-tab-connected-in-the-background) installed, join Google Meet in Chrome and click **Record** in the Mac prompt. Wait for **Meet tab linked** before switching tabs. The extension can then follow the presenter’s video in the background. Leave automatic picture-in-picture off so the presentation stays in that tab. Other audible Chrome tabs can still enter the recording.

Without a link, [keep Meet visible in its own window](WORKFLOW.md#browse-during-a-google-meet-call). Switching tabs pauses automatic snapshots. A continuous Chrome microphone gives you up to a minute to return. Without that signal the usual 15-second countdown applies.

## Record only after approval

**Ask to record meetings** is on by default. Once MeetFlow has microphone access, it waits for about three seconds of activity from one meeting app, then shows a small prompt. **Record** starts capture after a fresh check. **Skip** or no reply within one minute leaves the call unrecorded. You can still start manually later. A previous unattended recording setting cannot bypass this prompt.

<img src="docs/meeting-prompt.png" width="342" alt="MeetFlow asks whether to record a Google Meet call with Skip and Record buttons">

Both prompted and manual recordings watch for the meeting to end. There is a 15-second reconnect window, followed by local transcription and optional Codex minutes. MeetFlow remembers your choice when Chrome hides the call controls. After a disconnect and a new join, it asks again. A switch to a different verified Meet room stops the previous recording immediately. [End detection and limits](WORKFLOW.md#after-a-call).

## Google Meet in a floating window

If prompted, click **Allow microphone** and approve the macOS request. Choose **Google Meet / Chrome** under **Audio source** in the main window and press **Record now**. Confirm the red timer. Auto-stop waits for Chrome audio to disconnect if the room cannot be verified. Stop manually if other tabs keep it active. This path can record a floating call without browser Accessibility. The recorder can pick up all audible Chrome tabs, so silence other playback first.

## Include key slides

In **Setup** enable **Capture shared screens automatically** under English Codex notes and grant screen recording access. For Meet allow Accessibility and keep the full Chrome meeting tab visible until linked. Click **Save** once. MeetFlow watches for remote presenter labels while recording and sends up to six selected stills with their text to Codex. The setting `summary.auto_scenes` defaults to false. You can stop checking or remove images on any call. [How selection and cleanup work](WORKFLOW.md#add-the-slides-to-your-recap).

During a recording, use **Live transcript** and the **Open** or **Hide** button. Use **Download** if the separate live model is missing. The full post-call transcript is independent.

## Personal recap style

[The personal recap brief](Resources/MeetFlowRecap.md) puts verified people, the outcome and distinctive cues for each item first. It preserves supporting detail below and limits follow-up to genuinely outstanding work. A fresh profile uses the concise default. Run `python3 scripts/personalize-recap.py` to apply the full brief to a profile without a custom template.

The in-app Codex request has no calendar or document tools. An optional, separate [local review helper](scripts/recap-review.py) lets a trusted local reviewer reconcile new notes with additional evidence. It has no network code or built-in schedule. Use only with explicit permission to review the selected calls and sources.

1. Run `python3 scripts/recap-review.py init` once. Existing meetings are excluded. Review uses the default local recording directory and stores only a cutoff and opaque folder IDs in the profile.
2. Use `pending` for the list of new, completed, approved recordings. Use `read ID STAMP` for one recap and its opening and closing lines, or append `--at SECONDS` for an excerpt. Imports and unapproved sessions stay excluded.
3. Pass a complete Markdown recap on standard input to `apply ID STAMP` or use `done ID STAMP` to leave it unchanged. The helper checks for changed files and consent, saves the prior text under `.meetflow-history/` before replacement and excludes reviewed sessions from future runs. Turning off notes disables review. Private backups remain local until removed.

See [long meetings](WORKFLOW.md#long-meetings) for the storage and thermal limits. The experimental [MeetFlow Slides extension](chrome/README.md) supports automatic presenter capture and a manual full-tab fallback. [Test results](VALIDATION.md#one-click-linking-in-meetflow-slides-020) distinguish the hidden-tab simulation from the earlier full-tab trial in a private Google Meet.

## First use

Open **MeetFlow.app** (version 0.1.10) once previous recordings and processing are finished and the older copy has quit. If building from the source here, use the [build instructions](#cli-and-development) to produce **dist/MeetFlow.app**. Choose a permanent location before granting permissions and run one copy at a time.

1. Click **Setup** (⌘,) and grant microphone access. **Play test tone** is optional. For Google Meet in Chrome, enable Accessibility and keep the call visible until linked.
2. Leave **Ask to record meetings** on. Optionally select **Open at login**. For a manual start, choose a client in Audio source or use Detect call.
3. For automatic English notes, check that `codex login status` says `Logged in using ChatGPT`. Enable **Generate English notes with Codex**, then click **Save**. Leave notes off for local-only transcription.

Recording always requires a click. Codex notes and automatic screen context are off on a fresh profile. The app does not notify other participants. Run a short, consented test with headphones in each client before using it for an important meeting.

| Client | Evidence for a prompt | Practical limit |
| --- | --- | --- |
| Zoom desktop | A matching Zoom process using the mic | An audio test can resemble a meeting |
| Lark desktop | Lark or a matching helper using the mic | Voice messages can resemble calls |
| Tencent Meeting and VooV desktop | A matching client using the mic | A muted join can delay detection |
| Google Meet in stable Chrome | Chrome audio plus a visible Meet room URL and leave button | Other audible Chrome tabs can enter the recording |

By default only audio is captured. Automatic scenes require one-time setup. The optional manual picker shares one window for a single recording. No full video, chat feed, mobile-only meetings or arbitrary browser clients are captured. A call in a desktop client can remain undetected if the app never opens the mic. The local track may keep recording even when the meeting client is muted. Pause or stop **MeetFlow** itself for private conversations.

## What stays on the Mac

- Each session has a folder in `~/Recordings/MeetFlow/`. New files are created with a private process mask. Recordings and transcripts are retained until you delete them. The files are ordinary local media and text. Check the backup and sync settings for that location.
- Preferences are in `~/.config/meetflow/config.json`. This app does not read an Amanu config. The workflow fixes audio capture to the selected app, transcription to Whisper, and the notes provider to Codex. Calendar access, product analytics and upstream updates are disabled.
- A session started with notes disabled stays excluded from automatic notes after you turn the switch on. For an authorized session, Codex receives the transcript and available context. Additional window sharing includes selected stills and their text. The private file `.meetflow-scenes.json` is removed after successful summarization and may persist locally for retries. The app uses the ChatGPT login in the Codex CLI’s file-based credential store. It checks login before each request and has no API-key fallback. Long meetings can use several requests. Login failure or a quota limit can leave notes pending while the transcript remains available.
- The app uses a local Whisper model. Optional speaker separation can download extra models. The packaged build omits the optional offline echo canceller. Headphones are recommended.

## CLI and development

From this repository, with the supplied app in the parent folder, run the following to inspect the workflow or import a file. The report never starts the recorder. The last line sends text to Codex and requires the notes switch to be on.

```sh
bin="../MeetFlow.app/Contents/MacOS/MeetFlow"
"$bin" workflow
"$bin" sessions --help
"$bin" transcribe --save-to-recordings ./example.m4a
"$bin" transcribe --save-to-recordings --summary ./approved-example.m4a
```

With the GUI running, `"$bin" record start` and `"$bin" record stop` ask that copy to start or stop. Check the menu-bar indicator to confirm a successful start. The CLI acknowledgement only confirms delivery of the request.

To rebuild locally on an Apple Silicon Mac, use Swift 6 with the macOS SDK, Python 3 and network access to resolve the pinned dependencies. From this repository run the following.

```sh
swift package resolve
swift test --disable-automatic-resolution -j 3 --no-parallel
python3 scripts/build-meetflow.py
```

The result is `dist/MeetFlow.app`. Download Whisper within Setup or pass `--model /path/to/ggml-large-v3-turbo-q5_0.bin` to the build script to bundle a verified local copy. The [model manifest](Sources/amanu/Transcription/WhisperModelStore.swift) pins the download URL, byte length and SHA-256. The script signs locally and verifies the bundle. This is a personal build without Apple notarization. Rebuilding can require a fresh permission grant.

For calls with long silent stretches, pass `--vad-model /path/to/ggml-silero-v6.2.0.bin` as well. This bundles the verified local speech detector and enables it by default in MeetFlow. An explicit `transcription.whisper.vad` value takes precedence. On existing builds without this model, enabling that option downloads the pinned 885 KB model once. Audio stays local.

## Lineage

Local fork of [Amanu v0.6.7](https://github.com/gsamat/amanu/tree/v0.6.7) at `934ce9a`. The Swift target is still named `amanu`. Use the MeetFlow packaging script above. The [archived upstream README](README.upstream.md) documents the inherited code and original configuration schema. Its installers, cloud providers and defaults do not apply to this app.

See [license](LICENSE), [third-party notices](THIRD-PARTY-NOTICES.md) and [model license](Resources/Licenses/whisper-model-LICENSE).
