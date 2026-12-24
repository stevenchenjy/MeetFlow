# MeetFlow Slides 0.2.0 for Chrome

With **MeetFlow 0.1.9** or newer, join a call in a regular Chrome window and click **Record** in the Mac prompt. Wait for **Meet tab linked** or a Meet tab slide count before switching tabs. The extension follows the presenter’s video while you browse. Use a visible dedicated Meet window for important calls until you have checked capture with a remote presenter.

### One-time setup

1. Keep this folder in a permanent location. Double-click **Set up MeetFlow Slides.command** or run `python3 -I native/install.py` on macOS with Python 3.9+. The helper accepts only this extension ID.
2. Open `chrome://extensions` in Google Chrome. Enable **Developer mode**, select **Load unpacked** and choose **extension**. Allow site access on **meet.google.com** and pin the button to see status. Choosing access only when clicked disables automatic linking.
3. In MeetFlow, allow microphone, screen and system audio, and Accessibility access. Enable Codex notes and automatic shared-screen capture. In Google Meet, set **More options → Settings → General → Automatic picture-in-picture** to **Never automatically show** so slides stay on the meeting tab.

**Upgrading from 0.1.0** — Update the files in the original folder between calls and run the updated helper installer once. On `chrome://extensions`, click the circular **Reload** arrow on **MeetFlow Slides** and approve access to **meet.google.com** if prompted. Confirm version **0.2.0** and open a fresh meeting tab. The existing Mac app and its permissions can stay in place.

### During the meeting

Keep the full meeting selected until the Mac confirms the link. The Chrome button is optional. The Mac controls recording and may pick up other audible Chrome tabs.

| Badge | Meaning |
| --- | --- |
| ON | Connected and waiting for a remote presentation. |
| SCAN | Checking for a stable or changed slide. |
| LIVE | Sending an image to the local selector. The Mac panel shows how many slides were kept. |
| TAB | The presenter’s video is unavailable. Return to the original Meet tab and click the button to switch to full-tab capture. |
| MEET | Select the joined viewer tab. Close duplicate views of the same meeting. |
| APP | Check that the app is recording this room with automatic slides enabled. |
| ! | Hover over the button for the reason. Keep the meeting visible while disconnected. |

While **ON**, **SCAN** or **LIVE**, click **MeetFlow Slides** to disconnect. A pause, reload, critical heat or lost link can require reconnection. Return to the full meeting before the 15-second auto-stop countdown ends. Click the button or press **Option + Shift + M** on the meeting tab to link manually. Manual capture can include faces, names and messages anywhere in that tab.

### Privacy and cleanup

The extension has ongoing site access only to `https://meet.google.com/*`. It checks the selected tab for a joined room and waits for the Mac’s matching approval. Only the Mac can start recording. The automatic path checks the grant before sampling and looks for one identifiable remote presentation video. It skips recognized self-shares and picture-in-picture. Labels and video rendering vary across layouts. If the source cannot be identified, the extension does not silently switch to full-tab capture. [Chrome requires a user gesture](https://developer.chrome.com/docs/extensions/reference/api/tabCapture) for that fallback.

No movie is saved. The browser keeps an opaque recording ID in extension session storage to avoid relinking after disconnect. The local helper maintains one replaceable private packet with the room code, recording ID, heartbeat and at most one JPEG of up to 450,000 bytes. The app applies the six-image and 4 MB recap limits. Codex receives selected images through the approved notes workflow. A crash can leave stale local files. Expired grants cannot authorize new captures.

To remove the extension, delete it from Chrome and run `python3 -I native/install.py --uninstall` from this folder. Your meeting library stays intact.

### Developer checks

From the source repository’s `chrome` directory, run `node --test tests/*.test.mjs` and `python3 -B native/test_host.py`. For macOS integration tests, install a recent Playwright with the `noDefaults` option and set `MEETFLOW_TEST_CHROME` to a Chrome for Testing executable. Each test uses a disposable profile, a temporary home and locally intercepted pages.

- `node tests/automatic.cjs` verifies delayed approval, a hidden meeting tab, two presenter video frames, decoy exclusion, self-share suppression and cleanup without a toolbar click.
- `node tests/chromium.cjs` verifies the **TAB** fallback and full-tab capture after a browser action.
- `node tests/tab-recap.cjs` runs the automatic path with a Swift bridge and Vision OCR. No Codex request is made by default.

- Add `--with-codex /path/to/MeetFlow.app` to send the two fictional slides and a built-in fictional transcript through the installed Codex CLI. This uses allowance.
- To also test Whisper, append a path to the original fictional review clip. The script accepts only the specific SHA-256 pinned in the test. The clip is private to the test environment and excluded from Git. With both Whisper and Silero bundled, the test inserts 46 seconds of leading silence and 85 seconds of trailing silence and checks timestamps against the original timeline.
