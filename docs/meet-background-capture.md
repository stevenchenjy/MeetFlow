# Keeping shared slides when switching Chrome tabs

The first [experimental companion](../chrome/README.md) is available with MeetFlow 0.1.9. A live remote presentation remains an acceptance test.

**Without the companion**, keep Meet selected in its own visible, unminimized window and browse in another. Automatic capture verifies the room and window before and after each snapshot. Switching tabs in the Meet window can suspend snapshots and end a verified recording after roughly 15 seconds without call controls. The manual window picker can capture any visible tab in that window. See the [current workflow](../WORKFLOW.md#browse-during-a-google-meet-call).

## Chrome companion design

Bind capture to one rendered Meet tab using a Manifest V3 extension on Chrome 116 or newer. The stream can follow the tab into the background. Slide visibility still depends on Meet’s layout, which [automatic picture-in-picture](https://support.google.com/meet/answer/13665919?hl=en) can change. A live stream alone cannot guarantee fresh slides.

1. **Approve once per call.** Offer a Chrome action to record with slides while Meet is selected. [Chrome requires the user to invoke the extension](https://developer.chrome.com/docs/extensions/reference/api/tabCapture). The Mac app’s automatic detection alone cannot start tab capture.
2. **Pin the source.** Verify the HTTPS Meet origin, room, top-level document and active call. In the service worker call `chrome.tabCapture.getMediaStreamId({targetTabId})` for that tab. Follow [Chrome’s background capture guide](https://developer.chrome.com/docs/extensions/how-to/web-platform/screen-capture) to consume the ID immediately in an offscreen document using `USER_MEDIA`. Request video only. Existing app audio capture can hear other audible Chrome tabs.
3. **Verify every sample.** A Meet-only content script must confirm the same room, document and remote presentation before and after each sample. Drop local shares and ambiguous frames. Use the verified call heartbeat to prevent a false stop while Meet is hidden. On heartbeat loss, suspend sampling immediately and start the reconnect countdown.
4. **Keep the handoff local.** Use [native messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging) with one allowlisted extension ID. Accept only bounded, fresh messages for the current approved recording. Never fall back to the active tab or desktop.
5. **Stop safely.** Tab capture can survive navigation. Invalidate pending frames and stop tracks on navigation, room change, leave, tab closure, capture loss, revoked consent, pause or bridge failure. Require a new gesture to restart a stopped stream. Preserve separate approval for Codex.

## Limit cost during long meetings

Request a low frame rate and bounded dimensions. Check actual stream settings since Chrome may still render at full rate. Compare small thumbnails in memory and process one candidate at a time. Forward only stable changes to the native selector. Respect thermal limits, skip OCR during critical heat and never write video.

Reuse [the scene limits](../Sources/amanu/MeetFlow/MeetingScenes.swift) of six JPEGs, at most 450,000 bytes each, and a 4,000,000-byte total file including text and encoding. Remove it after a successful recap.

## Tests before enabling

- Have a remote presenter change slide A to B and C while the viewer spends several minutes on a decoy tab. Require B and C in the saved scenes and no decoy pixels or text. Repeat with picture-in-picture on and off and with Meet minimized.
- Test local sharing, pause, revoked consent, navigation to a decoy page, room changes, bridge loss and leaving while another tab plays audio. Check for leaked frames and incorrect stops.
- Compare two-hour calls with slides off, native sampling and the extension. Measure CPU, energy, memory and peak disk use across Chrome and MeetFlow. Include static and changing slides and Low Power Mode. Verify file limits and cleanup. Measure audio separately.
