// One video-only stream, bound to the user-selected tab by Chrome. The worker
// verifies the room and presenter on both sides of each sampling request.
(() => {
  "use strict";

  const MAX_WIDTH = 1440, MAX_HEIGHT = 900, MAX_BYTES = 450000;
  const EXPIRES_MS = 8000;
  // Allow two independent native checks even when the Mac is sampling slowly.
  // After this burst, a static slide requires only a tiny heartbeat.
  const BURST_MS = 18000;
  const INTERVAL = { regular: 3000, reduced: 6000 };
  let current;

  function clearSamples(session) {
    session.previous = session.encoded = session.jpeg = undefined;
    session.sampledFrame = undefined;
    // Releasing both backing stores also discards the last rendered pixels.
    session.thumbnail.width = session.output.width = 0;
  }

  function stop(session, unexpected = false) {
    if (session !== current) return;
    current = undefined;
    clearTimeout(session.timer);
    for (const track of session.stream?.getTracks() ?? []) track.stop();
    session.video.pause();
    session.video.srcObject = null;
    clearSamples(session);
    if (unexpected) {
      chrome.runtime.sendMessage({ to: "worker", op: "ended", token: session.token }).catch(() => {});
    }
  }

  function watchdog(session) {
    clearTimeout(session.timer);
    session.expires = Date.now() + EXPIRES_MS;
    session.timer = setTimeout(() => stop(session, true), EXPIRES_MS);
  }

  async function start({ token, streamId }) {
    if (current || typeof streamId !== "string" || !streamId) {
      return { ok: false, error: "invalid-start" };
    }
    const session = current = {
      token,
      video: document.createElement("video"),
      thumbnail: document.createElement("canvas"),
      output: document.createElement("canvas"),
      sampledAt: -Infinity,
    };
    watchdog(session);
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: false,
        video: {
          mandatory: {
            chromeMediaSource: "tab", chromeMediaSourceId: streamId,
            maxWidth: MAX_WIDTH, maxHeight: MAX_HEIGHT, maxFrameRate: 1,
          },
        },
      });
      // The worker may have stopped or replaced the session while Chrome
      // resolved the stream ID. Never attach a late stream to a new session.
      if (current !== session || Date.now() >= session.expires) {
        for (const track of stream.getTracks()) track.stop();
        stop(session, true);
        return { ok: false, error: "expired" };
      }
      session.stream = stream;
      const [track] = stream.getVideoTracks();
      if (stream.getTracks().length !== 1 || track?.readyState !== "live") {
        throw new Error("Expected a single live video track");
      }
      // Ask Chrome to refresh a completely static tab at the same low rate.
      // If it cannot, the frame counter still rejects held frames.
      if (track.applyConstraints) {
        try { await track.applyConstraints({frameRate: {min: 1, max: 1}}); } catch {}
        if (current !== session) return {ok: false, error: "expired"};
      }
      session.track = track;
      track.addEventListener("ended", () => stop(session, true), { once: true });
      track.addEventListener("mute", () => clearSamples(session));
      session.video.muted = true;
      session.video.playsInline = true;
      session.video.srcObject = stream;
      session.video.addEventListener("error", () => stop(session, true), { once: true });
      // Never block the heartbeat waiting for a first frame in a hidden tab.
      session.video.play().catch(() => stop(session, true));
      watchdog(session);
      return { ok: true };
    } catch {
      stop(session, true);
      return { ok: false, error: "stream-unavailable" };
    }
  }

  function draw(canvas, video, width, height, readOften = false) {
    if (canvas.width !== width) canvas.width = width;
    if (canvas.height !== height) canvas.height = height;
    const ctx = canvas.getContext("2d", { alpha: false, willReadFrequently: readOften });
    ctx.drawImage(video, 0, 0, width, height);
    return ctx;
  }

  function fingerprint(session) {
    const w = 160, h = 96;
    const ctx = draw(session.thumbnail, session.video, w, h, true);
    const rgba = ctx.getImageData(0, 0, w, h).data;
    const pixels = new Uint8Array(w * h);
    let low = 255, high = 0;
    for (let i = 0; i < pixels.length; i++) {
      const j = i * 4;
      const gray = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
      pixels[i] = gray;
      low = Math.min(low, gray);
      high = Math.max(high, gray);
    }
    return high - low > 32 ? pixels : undefined;
  }

  function difference(a, b) {
    if (!a || !b) return 1;
    let changed = 0;
    for (let i = 0; i < a.length; i++) {
      if (Math.abs(a[i] - b[i]) > 12) changed++;
    }
    return changed / a.length;
  }

  function encode(session) {
    const { video, output } = session;
    const scale = Math.min(1, MAX_WIDTH / video.videoWidth, MAX_HEIGHT / video.videoHeight);
    draw(output, video, Math.floor(video.videoWidth * scale), Math.floor(video.videoHeight * scale));
    try {
      for (const quality of [0.78, 0.53]) {
        const data = output.toDataURL("image/jpeg", quality);
        const prefix = "data:image/jpeg;base64,";
        if (data.startsWith(prefix) && data.length - prefix.length <= MAX_BYTES / 3 * 4) {
          return data.slice(prefix.length);
        }
      }
    } finally {
      // Retain only the small fingerprint and bounded JPEG between pulses.
      output.width = 0;
    }
  }

  function sample(session, presenting, pace) {
    const { video, track } = session;
    if (presenting !== true || !Object.hasOwn(INTERVAL, pace) ||
        track.muted || video.paused || video.readyState < 2 ||
        video.videoWidth < 320 || video.videoHeight < 180) {
      clearSamples(session);
      return;
    }
    const now = performance.now();
    // Detached video elements can report every frame as dropped by the
    // compositor even when drawImage can read them. Count arriving frames.
    const frame = video.getVideoPlaybackQuality().totalVideoFrames;
    if (!Number.isFinite(frame) || frame < 1) {
      clearSamples(session);
      return;
    }
    if (session.lastFrame !== frame) {
      session.lastFrame = frame;
      session.lastFrameAt = now;
    } else if (now - session.lastFrameAt >= EXPIRES_MS) {
      clearSamples(session);
      return;
    }
    if (now >= session.burstUntil) session.jpeg = undefined;
    if (now - session.sampledAt < INTERVAL[pace]) return session.jpeg;
    // A held frame cannot count as a second observation of a stable slide.
    if (session.sampledFrame === frame) return;
    session.sampledFrame = frame;
    session.sampledAt = now;
    const signature = fingerprint(session);
    const stable = difference(signature, session.previous) < 0.035;
    session.previous = signature;
    if (!stable) {
      session.jpeg = session.encoded = undefined;
      return;
    }
    if (difference(signature, session.encoded) >= 0.0004) {
      session.jpeg = encode(session);
      session.encoded = session.jpeg ? signature : undefined;
      session.burstUntil = now + BURST_MS;
    }
    return session.jpeg;
  }

  async function handle(message) {
    if (typeof message.token !== "string" || !message.token) return { ok: false, error: "token" };
    if (message.op === "start") return start(message);
    const session = current;
    if (!session || session.token !== message.token) return { ok: false, error: "inactive" };
    if (message.op === "stop") {
      stop(session);
      return { ok: true };
    }
    if (message.op !== "pulse" || Date.now() >= session.expires ||
        session.track?.readyState !== "live") {
      stop(session, true);
      return { ok: false, error: "inactive" };
    }
    watchdog(session);
    try {
      // The small, synchronous sample is serialized by this document's event
      // loop. There is no video recorder, I/O queue or asynchronous encoder.
      const jpeg = sample(session, message.presenting, message.pace);
      return jpeg ? { ok: true, jpeg } : { ok: true };
    } catch {
      stop(session, true);
      return { ok: false, error: "sample-failed" };
    }
  }

  chrome.runtime.onMessage.addListener((message, sender, reply) => {
    if (sender.id !== chrome.runtime.id || sender.tab || message?.to !== "offscreen") return;
    handle(message).then(reply, () => reply({ ok: false, error: "capture-failed" }));
    return true;
  });
  window.addEventListener("pagehide", () => { if (current) stop(current); });
})();
