# MeetFlow 0.1.10 verification

## Google Meet repeat prompts

The Mac test suite passed 1,027 tests in 139 suites. These checks simulated call signals and used the actual meeting watcher and recording controller. They did not require joining a live call or playing audio.

- Two joins to the same room, separated by a real audio disconnect, produced two prompts and two recording starts. Briefly missing controls around each click and repeatedly hiding the linked tab did not add prompts.
- After **Skip**, a manual stop or a lost link, hiding and showing a room while Chrome audio stayed active did not repeat the question. Another verified room still required its own approval.
- A brief delay between clicking **Record** and seeing the room again started recording only after the same room returned. A stale approval did not start recording.
- Without a live link, the same continuous Chrome microphone allowed up to a minute to recover. Playback alone, a changed input, a lost permission or an interrupted input did not extend the normal countdown. A different verified room stopped the previous recording immediately.
- The notification test selected a single completion title for each finished job and suppressed a success banner after an unverified-room warning.

## Earlier 0.1.9 checks

Tested on an Apple M2 Mac with 8 GB of memory. The live check used a private Google Meet with a Companion presentation and a prerecorded fictional product review. The independent scene test used an isolated local profile and a fictional slide.

## One-click linking in MeetFlow Slides 0.2.0

These tests used a temporary Chrome for Testing profile, a simulated Meet page and fictional content. A live Google Meet trial of the new automatic path is pending. The private call below used the earlier manual extension.

- The browser received no toolbar action. A missing recording grant and a grant for another room produced no heartbeat. The correct grant linked the existing call. With the meeting page reporting `document.visibilityState === "hidden"` and a red page selected in the same window, the presenter began sharing and changed slides. The helper received both 800 × 450 video images and no red page or surrounding controls. The full-tab capture document stayed closed.
- A local share suppressed images. Reloading disconnected the tab and did not reuse the old approval. A new recording could link again. Navigating away cleared the packet.
- In a separate test with a presentation banner and no readable video, **TAB** appeared. Full-tab capture began after a toolbar action and delivered two different slides from the background tab.
- The production Swift bridge accepted two pairs from the hidden presenter video. Vision read both slides. The installed 0.1.9 app transcribed a fictional clip and Codex cited the Osaka warehouse, 420 accounts and CEDAR-81 from the slides alongside the spoken release decision and Thursday deadline. The temporary images and their metadata were removed.
- Eighteen Node tests, fifteen Python host tests and twenty-two targeted Swift tests passed. Meet layouts and video behavior in a real background call can differ from the fixture.

## Manual Google Meet tab companion in 0.1.9

The [optional extension](chrome/README.md) was exercised in a temporary Chrome for Testing profile with two simulated pages served by the test harness. The browser invoked the toolbar action and used actual tab capture, an offscreen video document and the installed test copy of the native messaging host. A simulated recording grant replaced the running Mac app for this test.

- Before the grant, the extension refused to open a capture stream. After the grant, a red decoy tab was selected in the same window. The host received a blue frame from the background meeting tab and a new green frame when its slide changed. It sent no decoy image. A local presenter label stopped forwarding images. Navigating the original tab away ended the stream and cleared the packet.
- A fully static fixture initially stalled because Chrome did not advance the video frame counter. Requesting one update per second fixed both slide arrivals in the static fixture. A frozen source still fails closed.
- Thirteen Node tests cover the extension, ten Python tests cover the host, and five new Swift tests cover native integration, room identity and call-end behavior. The Swift suite separately fed an approved JPEG through the native selector and checked pause, renewal and revocation.

### Live background tab check

- **Call and audio.** The built-in tone test passed. A private Google Meet triggered the recording prompt. The successful recording used **Record now** on the verified call with auto-stop active. Both connections used the same account on one Mac, with the cameras off and a second window in Companion mode. Automatic picture-in-picture was set to **Never automatically show**.
- **Presentation.** With the extension linked and a red decoy active in the viewer window, the companion presented two different fictional slides and returned to the first. MeetFlow retained three scenes. The automatic recap cited the first slide at 00:00:51 and the second at 00:01:31, including both distinct sets of figures and codes. It contained no decoy marker. The grant, packet and temporary scene file cleared. Leaving Meet triggered automatic stop. A 151-second recording compressed from roughly 41 MB of raw audio to a 2.2 MiB stereo archive.
- **Speech recovery.** The initial automatic transcript repeated a short phrase at 30-second intervals and missed the spoken decision. Reprocessing the same saved audio with local Silero voice detection recovered the decision and deadline. One owner's name was still wrong on the system channel. The second channel and original test clip confirmed it. The reviewed recap combined the corrected transcript with the screen details preserved in the first recap. This was a supervised correction.
- **Repeatable check.** The [isolated browser test](chrome/tests/tab-recap.cjs) then ran with the packaged speech detector, two hidden slides and a prerecorded clip padded with 46 seconds of silence before speech and 85 seconds after. The unattended recap kept the 10% decision, the correct owner and deadline, and both screen references at the original offsets. The scene file and its metadata were removed.
- **Limits.** The live test used a single account. A second person on another device, continuous captions and long calls remain unverified. Check names on important calls. A lost link still requires attention.

## Recaps and long meetings in 0.1.8

- **Essay recap.** An isolated fictional transcript contained a suggested cut, the completed edit, a repeated transcription error and a booked follow-up. The first brief added unnecessary qualifications. An intermediate version dropped the meeting. With the revised brief, the packaged Codex workflow named the two participants, gave both prompt labels, cues and word counts, marked the drafts ready and retained the weekday without assigning edits. Model output varies.
- **Optional local review.** Seven Python tests used temporary home directories. They cover the initial exclusion of old recordings, opt-in and revocation, imports, stale work, file changes, symlinks, excerpts, private backups and marking a review complete. They exercise the helper locally. Connector availability depends on the separate review environment.
- **Screen sampling.** An accelerated two-hour test fed 2,400 synthetic frames to the slide selector. With 120 distinct slides it made 120 calls to the simulated full-slide text reader and kept at most six stills. The test excludes window acquisition, presenter detection, actual OCR, call audio and browser load. It measures selection and storage behavior. A live two-hour CPU and battery benchmark remains open.
- **Heat and power.** Tests simulate reduced polling under Low Power Mode or serious thermal pressure. Critical thermal pressure skips new automatic captures. Resumption requires fresh, stable frames.
- **Controlled presentation.** A separate isolated check used a fictional presenter banner, real macOS text recognition, local transcription of prerecorded speech and a Codex request. The recap kept the spoken decision, owner and deadline, cited slide-only facts at the correct offset and cleared the temporary scene file. The test bypassed live window selection.

## App coverage and tab switching

Version 0.1.7 was tested with simulated call signals. In one run, each configured client prompted for approval, recorded only the approved source and stopped on disconnect. Tests also covered Zoom’s meeting helper and verified that unrelated windows stay excluded. The packaged workflow matched the existing profile and reproduced the expected app list for restricted profiles.

In the simulated Chrome call, losing the verified page started a countdown. Reacquiring the same room in time kept the original recording. Losing it for the entire 15 seconds stopped recording even with Chrome audio playing. These simulated tests exercise the watcher independently of live presentation capture. The live and controlled tests below are separate.

## Google Meet and Codex

- **Audio and automatic stop, 0.1.5.** The built-in audio test passed. In a 74-second Meet recording started with **Record now**, the Chrome audio meter responded to the test clip. Leaving the room triggered the countdown and saved the call with `call-ended`. Local transcription and Codex notes completed automatically. The recap retained the 10% rollout decision and Alex’s Thursday deadline. A product name was misheard. This single-computer check did not establish two-person audio quality or prompt acceptance.
- **Automatic scenes, 0.1.5.** The receiving Meet tab showed an active presentation. MeetFlow could not verify the window and saved no scene. Version 0.1.6 checks grouped tabs and crops the verified Meet page before text recognition. The new tests cover viewport changes, competing documents and misleading controls outside the page.
- **Independent scene check.** The sampler, local text recognition and an actual Codex recap ran on a controlled presentation with a simulated presenter signal. The recap cited all three visual-only facts at the correct timestamp, distinguished the proposed scope from the spoken decision and cleared the scene data after success. This check bypassed live window acquisition.

## Results

| Check | Observed result |
| --- | --- |
| Release build | Native arm64 executable on macOS 27.3. The compiled release was repackaged with a SHA-256 verified 574,041,195-byte Whisper model. |
| Swift test suite | 1018 tests passed in 138 suites in a serial run, including simulated call detection, source loss, manual stop, overlapping applications, app-only capture, configuration and per-session consent. |
| Meeting library | An isolated AppKit test opened the summary, switched to the transcript, changed meetings, pinned a meeting and searched its contents. A separate check reopened the library to verify pins and names persist without changing the transcript or original metadata. |
| Meeting prompt | The offscreen panel has Record and Skip buttons, no default keyboard acceptance and no key focus. Simulations covered a skipped question, a 60-second timeout, a stale click, simultaneous callers, a failed start and lost permissions. The packaged workflow was checked against fresh, legacy, disabled and malformed settings. |
| Automatic stop | Simulated calls included manual and approved starts, a reconnect during the countdown, a muted participant with an active output stream, an unavailable device list, a different active app, two Meet rooms and Chrome playback after leaving. The separate Google Meet result is documented above. |
| Manual recording | A simulated call started both tracks without browser Accessibility when Chrome was selected. A missing Chrome source did not trigger a system-wide fallback. Inline errors survived the next idle update. |
| Setup | Tests verify the setup draft leaves preferences unchanged until Save, preserves the saved app list, and fits the initial window. |
| Automatic presentation checks | Synthetic badges and window fixtures covered a remote presenter, own screen, generic share controls, unrecognized windows and tab changes. No live meeting windows were sampled in these checks. |
| Live captions | All 22 model assets for the 1120 ms multilingual variant passed hash and length verification. The Swift model store reported ready. Tests exercised Open, Hide, Download, Retry and the distinct final transcript. The model was not run on a real call here. |
| Scene selection | A local Vision check recognized the amounts on eight synthetic budget slides. Repeated frames were skipped and six separate JPEGs were kept. The sampler tests check blank frames, changes, the count limit, timestamps, and image decoding. |
| Scene controls | A simulated recording showed the live count, Finish and Remove. A late picker callback could not reopen a stopped selection. The window picker has not been exercised in a live call. |
| Codex attachments | An offline stand-in checked image order, timestamps, the instruction to treat screen content as untrusted, and 0600 attachments in a 0700 directory. Only the final pass got images. The app removed temporary attachments on success and failure and kept the session copy for a failed recap. A separate image request with a fictional slide is documented above. |
| Fresh data folder | The packaged executable reported the five expected targets, app-only capture, bundled Whisper, English notes, a 3-second start delay and a 15-second stop delay. Prompts were on. Unattended recording, calendar, notes and screen sharing were off. |
| Local audio import | Whisper on Apple Metal detected English and produced seven segments. New session folders were owner-only (0700) and files were 0600. The optional Core ML encoder was absent, and Whisper used the Metal backend successfully. |
| Personalized English minutes (0.1.4 baseline) | The packaged app generated an English recap through Codex after a deferred first attempt. The fictional library meeting produced an overview, numbered sections, comparisons, an open review date, a conditional pilot and a seven-row follow-up table. The first draft grouped two assignments under one time. The reviewed example separates those references and the saved instructions now specify one offset per commitment. The revised wording was checked locally without a second successful model call. |
| Codex notes (0.1.0 baseline) | ChatGPT authentication passed with Codex CLI 0.144.1. On the synthetic product review, the output distinguished the failed test at 00:04 from the final 10% decision at 00:06, captured Alex’s Thursday afternoon deadline at 00:10 and left the full-release date open. |
| Two synthetic tracks | Separate recordings from macOS voices Samantha and Daniel were processed as mic and system inputs. The app attributed the budget to “me” and the follow-up to “them”. A decoded 14.98-second stereo archive had much stronger left-channel energy in the opening four seconds and right-channel energy during seconds 7–11. The offline session had no notes. |
| Timing limit | Whisper assigned the brief remote “Thank you” to the start of a segment containing seven seconds of leading silence. Its following sentence was timed correctly. Use timestamps to navigate and check the audio when the exact moment matters. |
| Packaging | The local ad-hoc signature passed deep verification. The staged app and a fresh extraction of the ZIP also passed strict deep verification. The synced Documents folder adds FinderInfo to the top-level app directory, which prevents strict verification there. The app ran directly in that folder. |

The locally packaged archive is **MeetFlow-mac-arm64.zip**. Its SHA-256 digest is `5f7f7661aa16f4ef8ef99451c6aa789fa5e963022cc7ad7a0b3d5b15e3ec3b99`. The app has no Apple notarization. Grant access only to the copy you intend to use.

## Reproduce the checks

From the repository, set the path to your 0.1.9 bundle and run the following.

```sh
swift test --disable-automatic-resolution -j 3 --no-parallel
python3 -B scripts/test_recap_review.py
app=../MeetFlow-0.1.9/MeetFlow.app
codesign --verify --deep "$app"
python3 scripts/check-meetflow.py "$app" --two-tracks
```

The Python test creates an isolated data folder, checks the first-run switches, generates a fictional English meeting and transcribes it using the bundled model. It expects no notes. The two-track option also synthesizes a separate budget review, tests speaker labels and decodes the stereo archive to measure channel separation. The scripts use the macOS Samantha and Daniel voices. Add `--with-codex` to send that synthetic transcript through your ChatGPT login and check the returned notes. That optional test uses quota. Use `--keep <new-directory>` to inspect the artifacts afterward.

## Live acceptance checklist

Test one client at a time with a consenting partner or a second device. First choose Skip and check that no file appears. Leave, wait for detection to reset, rejoin and click Record. Disconnect for five seconds, return, then leave completely. Confirm the final stop and that no second prompt appears in the same call. Use headphones, keep other Chrome tabs silent, and check the menu-bar timer before speaking. Other platforms still need live verification.

| Client | Positive test | False-start check |
| --- | --- | --- |
| Zoom | Join, talk, mute, unmute, leave | Open preferences or test audio |
| Lark | Call, speak for 90 seconds, hang up | Record a voice message |
| Tencent Meeting and VooV | Test both clients independently | Open the lobby, then cancel |
| Google Meet, prompted | Grant Accessibility, use a visible Chrome window and leave | Use a pre-join screen and a non-Meet microphone tab |
| Google Meet, manual | Select Google Meet / Chrome in a floating call, record, check both meters and stop manually | Close Chrome and verify a clear error with no recording |

In each call, say one phrase on each side, agree on an owner and deadline, and confirm the start and end time. Check the two stereo channels and compare timestamps and any notes with the recording. Repeat with a muted join and a headset switch. Pause and manually stop a call. Confirm a second call starts a new session. Keep automatic capture disabled for clients that start unexpectedly or lose a track.

## Check a presentation

With consent, enable automatic screen context in Setup, then start a meeting with notes on. Leave the full meeting window visible. Verify that **Watching for shares** becomes **Presenting** when a second device presents. Present two slides with different figures for 15 seconds each after the text reader warms up. Leave a proposal visible and verbally reject it. Confirm the scene count increases, then click **Finish**. After the call check for a screen citation at the right time and confirm the proposal was not recorded as a decision. Check that `.meetflow-scenes.json` disappears when notes succeed. Test **Remove** and confirm it stops sampling for this call. In a separate test confirm **Pause** suspends automatic checks and **Resume** restarts them. Manual window sharing still needs a new choice after a pause.

## Limits

The detector uses application audio activity and, for Meet, browser accessibility signals. A client update, a hidden tab, a device change or a muted join can affect detection. Any speech before clicking Record is excluded. The stop delay can include the seconds after a call. A voice message or mic test may look like a desktop meeting. Chrome audio capture cannot isolate a single tab. The app cannot infer that everyone has consented.

These tests do not establish battery use or transcript quality for hours-long calls, multiple overlapping voices, accents or noisy rooms. During real meetings, verify names, deadlines, percentages and speaker labels. The app does not measure the accounting of individual Codex requests.
