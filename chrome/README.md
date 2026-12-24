# MeetFlow Slides for Chrome

Experimental companion for **MeetFlow 0.1.9** on macOS. It follows one approved Meet tab while you browse elsewhere. Use a visible dedicated window for important calls until you have tested with a remote presenter. Chrome transmits the tab as rendered, including any names or messages visible inside it. Other audible Chrome tabs can still enter the app’s audio.

### One-time setup

1. Keep this folder in a permanent location. With Chrome installed, double-click **Set up MeetFlow Slides.command**. It runs `python3 -I native/install.py`, opens Chrome’s extension page and reveals the extension folder. It requires a local Python 3.9+ interpreter.
2. On `chrome://extensions`, enable **Developer mode**, choose **Load unpacked**, select **extension** and pin **MeetFlow Slides**. The helper allows only this extension ID.
3. Quit older copies of MeetFlow after any call or processing ends. Launch the 0.1.9 app. Allow the usual microphone, screen and system audio, and Accessibility permissions if prompted. Keep Codex notes and automatic slides enabled.
4. In Meet, choose **More options → Settings → General → Automatic picture-in-picture → Never automatically show**. A floating call can leave the recorded tab without presentation content.

### Each meeting

Join a Google Meet room in a regular Chrome window. Approve recording in the Mac app. On the joined tab click **MeetFlow Slides** once or press **Option + Shift + M**. Switch tabs after the app says **Meet tab linked**. Select the extension again to disconnect. The Mac app controls recording and audio.

| Chrome badge | Meaning |
| --- | --- |
| MEET | Start from the full Google Meet tab. |
| APP | The Mac app has no approved recording for this room. |
| ON | Connected and waiting for a remote presentation. |
| SCAN | A presenter is visible. Waiting for a usable or changed slide. |
| LIVE | A candidate image is going to the local app for selection. |
| ! | Hover over the button for the reason. Keep the full meeting visible while disconnected. |

Recheck the Mac counter after a slide change. A reload, pause, room change, lost controls, critical heat or lost connection can require a fresh click. If the link drops, return to the full Meet tab immediately. The normal 15-second auto-stop countdown can resume. No background click is simulated. A disconnected extension cannot start or stop audio on its own.

### Privacy and cleanup

The extension uses temporary active-tab access with no permanent host permissions. It opens one video-only tab stream after authorization, checks the same top-level document around each sample, drops local shares and skips recognized picture-in-picture. Detection relies on visible English or Chinese controls. It can miss presentations and misread labels. It never writes a movie. The isolated helper stores one replaceable private packet in the same folder as the short-lived Mac grant. The packet includes the room code, session ID, heartbeat and at most one JPEG. Each JPEG is capped at 450,000 bytes. The app applies the existing six-image and 4 MB recap limits. Codex receives selected images only through the regular approved notes workflow. Abrupt crashes may leave stale local files. Expired grants cannot authorize new captures.

To remove, delete MeetFlow Slides from Chrome, then run `python3 -I native/install.py --uninstall` from this folder. This removes the host registration and executable and leaves your meeting library intact.

### Developer checks

Run `node --test tests/*.test.mjs` and `python3 -B native/test_host.py`. For the isolated browser fixture, install Playwright in a development environment and set `MEETFLOW_TEST_CHROME` to a recent Chrome for Testing executable. Run `node tests/chromium.cjs` on macOS. The script uses a temporary Chrome profile and temporary home, intercepts the mock room and decoy requests locally, and simulates the Mac grant. It never joins a real meeting.

For an end-to-end test on macOS, run `node tests/tab-recap.cjs` from this folder with the same browser setup. This starts a real Swift bridge in a temporary home. It checks that Vision reads two slides while the source tab is inactive. It also checks the decoy and size limits. No Codex request is made by default.

- Add `--with-codex /path/to/MeetFlow.app` to send the two fictional slides and a built-in fictional transcript through the installed Codex CLI. This uses allowance.
- To also test Whisper, append a path to the original fictional review clip. The script accepts only the specific SHA-256 pinned in the test. The clip is private to the test environment and excluded from Git. With both Whisper and Silero bundled, the test inserts 46 seconds of leading silence and 85 seconds of trailing silence and checks timestamps against the original timeline.
