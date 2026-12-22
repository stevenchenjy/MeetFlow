# MeetFlow 0.1.0 verification

This local build was exercised on an Apple M2 Mac with 8 GB of memory. All spoken examples were synthesized using macOS voices. No private recordings, existing meeting files, or live calls were used.

## Results

| Check | Observed result |
| --- | --- |
| Release build | Native arm64 executable on macOS 27.3. The compiled release was repackaged with a SHA-256 verified 574,041,195-byte Whisper model. |
| Swift test suite | 950 tests passed in 123 suites, including simulated call detection, source loss, manual stop, overlapping applications, app-only capture, configuration and per-session consent. |
| Fresh data folder | The packaged executable reported the five expected targets, app-only capture, bundled Whisper, English notes, a 3-second start delay and a 15-second stop delay. Calendar, auto-recording and notes were off. |
| Local audio import | Whisper on Apple Metal detected English and produced seven segments. New session folders were owner-only (0700) and files were 0600. The optional Core ML encoder was absent, and Whisper used the Metal backend successfully. |
| Codex notes | ChatGPT authentication passed with Codex CLI 0.144.1. On the synthetic product review, the output distinguished the failed test at 00:04 from the final 10% decision at 00:06, captured Alex’s Thursday afternoon deadline at 00:10 and left the full-release date open. |
| Two synthetic tracks | Separate recordings from macOS voices Samantha and Daniel were processed as mic and system inputs. The app attributed the budget to “me” and the follow-up to “them”. A decoded 14.98-second stereo archive had much stronger left-channel energy in the opening four seconds and right-channel energy during seconds 7–11. The offline session had no notes. |
| Timing limit | Whisper assigned the brief remote “Thank you” to the start of a segment containing seven seconds of leading silence. Its following sentence was timed correctly. Use timestamps to navigate and check the audio when the exact moment matters. |
| Packaging | The local ad-hoc signature passed deep verification. The staged app and a fresh extraction of the ZIP also passed strict deep verification. The synced Documents folder adds FinderInfo to the top-level app directory, which prevents strict verification there. The app ran directly in that folder. |

The supplied archive is **MeetFlow-mac-arm64.zip**. Its SHA-256 digest is `aa2c6fc83f81a27c67502ede41bc425c88591bbb65d5a4ac7e3151cd26fa4670`. The app has no Apple notarization. Grant access only to the copy you intend to use.

## Reproduce the checks

From the repository, run the following against the delivered bundle.

```sh
swift test --disable-automatic-resolution -j 4
codesign --verify --deep ../MeetFlow.app
python3 scripts/check-meetflow.py ../MeetFlow.app --two-tracks
```

The Python test creates an isolated data folder, checks the first-run switches, generates a fictional English meeting and transcribes it using the bundled model. It expects no notes. The two-track option also synthesizes a separate budget review, tests speaker labels and decodes the stereo archive to measure channel separation. The scripts use the macOS Samantha and Daniel voices. Add `--with-codex` to send that synthetic transcript through your ChatGPT login and check the returned notes. That optional test uses quota. Use `--keep <new-directory>` to inspect the artifacts afterward.

## Live acceptance checklist

Test one client at a time with a consenting partner or a second device. Use headphones, keep other Chrome tabs silent, and check the menu-bar timer before speaking. No platform below has been confirmed in a real call on this Mac yet.

| Client | Positive test | False-start check |
| --- | --- | --- |
| Zoom | Join, talk, mute, unmute, leave | Open preferences or test audio |
| Lark | Call, speak for 90 seconds, hang up | Record a voice message |
| Tencent Meeting and VooV | Test both clients independently | Open the lobby, then cancel |
| Google Meet | Grant Accessibility, use a visible Chrome window and leave | Use a pre-join screen and a non-Meet microphone tab |

In each call, say one phrase on each side, agree on an owner and deadline, and confirm the start and end time. Check the two stereo channels and compare timestamps and any notes with the recording. Repeat with a muted join and a headset switch. Pause and manually stop a call. Confirm a second call starts a new session. Keep automatic capture disabled for clients that start unexpectedly or lose a track.

## Limits

The detector uses application audio activity and, for Meet, browser accessibility signals. A client update, a hidden tab, a device change or a muted join can affect detection. The delay before capture can lose the opening seconds. The stop delay can include the seconds after a call. A voice message or mic test may look like a desktop meeting. The app cannot isolate a single Chrome tab or infer that everyone has consented.

These tests do not establish battery use or transcript quality for hours-long calls, multiple overlapping voices, accents or noisy rooms. During real meetings, verify names, deadlines, percentages and speaker labels. The app does not measure the accounting of individual Codex requests.
