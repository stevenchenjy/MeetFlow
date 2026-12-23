# MeetFlow 0.1.5 verification

This local build was exercised on an Apple M2 Mac with 8 GB of memory. All spoken examples were synthesized using macOS voices. No private recordings, existing meeting files, or live calls were used.

## Results

| Check | Observed result |
| --- | --- |
| Release build | Native arm64 executable on macOS 27.3. The compiled release was repackaged with a SHA-256 verified 574,041,195-byte Whisper model. |
| Swift test suite | 998 tests passed in 136 suites in a serial run, including simulated call detection, source loss, manual stop, overlapping applications, app-only capture, configuration and per-session consent. |
| Meeting prompt | The offscreen panel has Record and Skip buttons, no default keyboard acceptance and no key focus. Simulations covered a skipped question, a 60-second timeout, a stale click, simultaneous callers, a failed start and lost permissions. The packaged workflow was checked against fresh, legacy, disabled and malformed settings. |
| Automatic stop | Simulated calls included manual and approved starts, a reconnect during the countdown, a muted participant with an active output stream, an unavailable device list, a different active app, two Meet rooms and Chrome playback after leaving. Live calls were not used for testing. |
| Manual recording | A simulated call started both tracks without browser Accessibility when Chrome was selected. A missing Chrome source did not trigger a system-wide fallback. Inline errors survived the next idle update. |
| Setup | Tests verify the setup draft leaves preferences unchanged until Save, preserves the saved app list, and fits the initial window. |
| Automatic presentation checks | Synthetic badges and window fixtures covered a remote presenter, own screen, generic share controls, unrecognized windows and tab changes. No live meeting windows were sampled in these checks. |
| Live captions | All 22 model assets for the 1120 ms multilingual variant passed hash and length verification. The Swift model store reported ready. Tests exercised Open, Hide, Download, Retry and the distinct final transcript. The model was not run on a real call here. |
| Scene selection | A local Vision check recognized the amounts on eight synthetic budget slides. Repeated frames were skipped and six separate JPEGs were kept. The sampler tests check blank frames, changes, the count limit, timestamps, and image decoding. |
| Scene controls | A simulated recording showed the live count, Finish and Remove. A late picker callback could not reopen a stopped selection. The window picker has not been exercised in a live call. |
| Codex attachments | An offline stand-in checked image order, timestamps, the instruction to treat screen content as untrusted, and 0600 attachments in a 0700 directory. Only the final pass got images. The app removed temporary attachments on success and failure and kept the session copy for a failed recap. No live image request was sent. |
| Fresh data folder | The packaged executable reported the five expected targets, app-only capture, bundled Whisper, English notes, a 3-second start delay and a 15-second stop delay. Prompts were on. Unattended recording, calendar, notes and screen sharing were off. |
| Local audio import | Whisper on Apple Metal detected English and produced seven segments. New session folders were owner-only (0700) and files were 0600. The optional Core ML encoder was absent, and Whisper used the Metal backend successfully. |
| Personalized English minutes (0.1.4 baseline) | The packaged app generated an English recap through Codex after a deferred first attempt. The fictional library meeting produced an overview, numbered sections, comparisons, an open review date, a conditional pilot and a seven-row follow-up table. The first draft grouped two assignments under one time. The reviewed example separates those references and the saved instructions now specify one offset per commitment. The revised wording was checked locally without a second successful model call. |
| Codex notes (0.1.0 baseline) | ChatGPT authentication passed with Codex CLI 0.144.1. On the synthetic product review, the output distinguished the failed test at 00:04 from the final 10% decision at 00:06, captured Alex’s Thursday afternoon deadline at 00:10 and left the full-release date open. |
| Two synthetic tracks | Separate recordings from macOS voices Samantha and Daniel were processed as mic and system inputs. The app attributed the budget to “me” and the follow-up to “them”. A decoded 14.98-second stereo archive had much stronger left-channel energy in the opening four seconds and right-channel energy during seconds 7–11. The offline session had no notes. |
| Timing limit | Whisper assigned the brief remote “Thank you” to the start of a segment containing seven seconds of leading silence. Its following sentence was timed correctly. Use timestamps to navigate and check the audio when the exact moment matters. |
| Packaging | The local ad-hoc signature passed deep verification. The staged app and a fresh extraction of the ZIP also passed strict deep verification. The synced Documents folder adds FinderInfo to the top-level app directory, which prevents strict verification there. The app ran directly in that folder. |

The locally packaged archive is **MeetFlow-mac-arm64.zip**. Its SHA-256 digest is `ad1ddf3cf0205e6878aea235873e36b33878ef0941bda06dc99791f00f961289`. The app has no Apple notarization. Grant access only to the copy you intend to use.

## Reproduce the checks

From the repository, run the following against the delivered bundle.

```sh
swift test --disable-automatic-resolution -j 3 --no-parallel
codesign --verify --deep ../MeetFlow.app
python3 scripts/check-meetflow.py ../MeetFlow.app --two-tracks
```

The Python test creates an isolated data folder, checks the first-run switches, generates a fictional English meeting and transcribes it using the bundled model. It expects no notes. The two-track option also synthesizes a separate budget review, tests speaker labels and decodes the stereo archive to measure channel separation. The scripts use the macOS Samantha and Daniel voices. Add `--with-codex` to send that synthetic transcript through your ChatGPT login and check the returned notes. That optional test uses quota. Use `--keep <new-directory>` to inspect the artifacts afterward.

## Live acceptance checklist

Test one client at a time with a consenting partner or a second device. First choose Skip and check that no file appears. Leave, wait for detection to reset, rejoin and click Record. Disconnect for five seconds, return, then leave completely. Confirm the final stop and that no second prompt appears in the same call. Use headphones, keep other Chrome tabs silent, and check the menu-bar timer before speaking. No platform below has been confirmed in a real call on this Mac yet.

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

The detector uses application audio activity and, for Meet, browser accessibility signals. A client update, a hidden tab, a device change or a muted join can affect detection. Any speech before clicking Record is excluded. The stop delay can include the seconds after a call. A voice message or mic test may look like a desktop meeting. The app cannot isolate a single Chrome tab or infer that everyone has consented.

These tests do not establish battery use or transcript quality for hours-long calls, multiple overlapping voices, accents or noisy rooms. During real meetings, verify names, deadlines, percentages and speaker labels. The app does not measure the accounting of individual Codex requests.
