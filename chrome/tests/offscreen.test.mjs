import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL("../extension/offscreen.js", import.meta.url), "utf8");
const jpeg = "/9j/2Q==";

function fixture({ deferred = false, giant = false } = {}) {
  let listener, timer, now = 0, stopped = 0, frame = 1, image = "a", encoded = 0;
  let requested, release, pagehide;
  const notices = [];
  const listeners = {};
  const track = {
    readyState: "live",
    stop() { stopped++; this.readyState = "ended"; },
    addEventListener(name, handler) { listeners[name] = handler; },
  };
  const stream = { getTracks: () => [track], getVideoTracks: () => [track] };
  const video = {
    videoWidth: 2560, videoHeight: 1600, readyState: 4,
    play: async () => {}, pause() {}, addEventListener() {},
    getVideoPlaybackQuality: () => ({ totalVideoFrames: frame, droppedVideoFrames: frame - 1 }),
  };
  const canvas = () => ({
    getContext: () => ({
      drawImage() {},
      getImageData(x, y, w, h) {
        const data = new Uint8Array(w * h * 4);
        if (image !== "blank") {
          const middle = data.length / 2;
          data.fill(240, image === "a" ? 0 : middle, image === "a" ? middle : data.length);
        }
        return { data };
      },
    }),
    toDataURL(format) {
      assert.equal(format, "image/jpeg");
      assert.equal(this.width, 1440);
      assert.equal(this.height, 900);
      encoded++;
      return "data:image/jpeg;base64," + (giant ? "A".repeat(600004) : jpeg);
    },
  });
  const chrome = { runtime: {
    id: "fixture", onMessage: { addListener(fn) { listener = fn; } },
    async sendMessage(message) { notices.push(message); },
  } };
  runInNewContext(source, {
    chrome,
    navigator: { mediaDevices: { getUserMedia(options) {
      requested = options;
      return deferred ? new Promise(resolve => { release = () => resolve(stream); }) : stream;
    } } },
    document: { createElement: tag => tag === "video" ? video : canvas() },
    Date: { now: () => now }, performance: { now: () => now },
    setTimeout(fn, wait) { assert.equal(wait, 8000); timer = fn; },
    clearTimeout() { timer = undefined; },
    window: { addEventListener(name, fn) { if (name === "pagehide") pagehide = fn; } },
  });
  function send(op, extras = {}) {
    return new Promise(resolve => {
      const body = { to: "offscreen", token: "session", op, ...extras };
      assert.equal(listener(body, { id: "fixture" }, resolve), true);
    });
  }
  return {
    start: () => send("start", { streamId: "tab-stream" }),
    pulse(ms, extras = {}, fresh = true) {
      now += ms;
      if (fresh) frame++;
      return send("pulse", { presenting: true, pace: "regular", ...extras });
    },
    send, notices, listeners, track, listener,
    setImage(value) { image = value; },
    stats: () => ({ encoded, stopped, requested }),
    release: () => release(), expire: () => timer(), hide: () => pagehide(),
  };
}

test("only the worker can bind a single video-only stream with bounded constraints", async () => {
  const f = fixture();
  const msg = { to: "offscreen", op: "start", token: "session", streamId: "tab-stream" };
  for (const sender of [{ id: "foreign" }, { id: "fixture", tab: { id: 4 } }]) {
    assert.equal(f.listener(msg, sender, () => assert.fail()), undefined);
  }
  assert.equal(f.stats().requested, undefined);
  assert.equal((await f.start()).ok, true);
  const request = f.stats().requested;
  assert.equal(request.audio, false);
  assert.equal(request.video.mandatory.chromeMediaSource, "tab");
  assert.equal(request.video.mandatory.chromeMediaSourceId, "tab-stream");
  assert.equal(request.video.mandatory.maxFrameRate, 1);
  assert.equal((await f.start()).ok, false);
  assert.equal((await f.send("stop", { token: "old" })).ok, false);
  assert.equal((await f.send("stop")).ok, true);
  assert.equal(f.stats().stopped, 1);
  assert.equal(f.notices.length, 0);
});

test("stable frames reuse one bounded JPEG and a changed, blank or unapproved frame clears it", async () => {
  const f = fixture();
  await f.start();
  assert.equal((await f.pulse(0)).jpeg, undefined);
  assert.equal((await f.pulse(2000)).jpeg, undefined);
  assert.equal((await f.pulse(2000)).jpeg, jpeg);
  assert.equal((await f.pulse(2000)).jpeg, jpeg);
  assert.equal((await f.pulse(2000)).jpeg, jpeg);
  assert.equal(f.stats().encoded, 1);
  f.setImage("b");
  assert.equal((await f.pulse(4000)).jpeg, undefined);
  assert.equal((await f.pulse(4000)).jpeg, jpeg);
  f.setImage("blank");
  assert.equal((await f.pulse(4000)).jpeg, undefined);
  f.setImage("a");
  for (const extra of [{ presenting: false }, { presenting: "yes" }, { pace: "paused" }, { pace: "unknown" }]) {
    assert.equal((await f.pulse(4000)).jpeg, undefined);
    assert.equal((await f.pulse(4000)).jpeg, jpeg);
    assert.equal((await f.pulse(500, extra)).jpeg, undefined);
  }
});

test("reduced pace waits six seconds and rejects oversized encodings", async () => {
  const f = fixture({ giant: true });
  await f.start();
  for (let i = 0; i < 3; i++) assert.equal((await f.pulse(2000, { pace: "reduced" })).jpeg, undefined);
  assert.equal(f.stats().encoded, 0);
  assert.equal((await f.pulse(2000, { pace: "reduced" })).jpeg, undefined);
  assert.equal(f.stats().encoded, 2);
});

test("a frozen or muted stream cannot keep supplying the previous image", async () => {
  const f = fixture();
  await f.start();
  await f.pulse(0);
  assert.equal((await f.pulse(4000)).jpeg, jpeg);
  await f.pulse(4000, {}, false);
  assert.equal((await f.pulse(4000, {}, false)).jpeg, undefined);
  assert.equal((await f.pulse(4000)).jpeg, undefined);
  assert.equal((await f.pulse(4000)).jpeg, jpeg);
  f.track.muted = true;
  f.listeners.mute();
  assert.equal((await f.pulse(1000)).jpeg, undefined);
});

test("watchdog, delayed messages, pagehide and track loss all release the track", async () => {
  for (const action of ["timeout", "late", "pagehide", "ended"]) {
    const f = fixture();
    await f.start();
    if (action === "timeout") f.expire();
    if (action === "late") assert.equal((await f.pulse(8500)).ok, false);
    if (action === "pagehide") f.hide();
    if (action === "ended") f.listeners.ended();
    assert.equal(f.stats().stopped, 1);
    assert.equal((await f.pulse(0)).ok, false);
    if (action !== "pagehide") {
      assert.equal(f.notices[0].op, "ended");
      assert.equal(f.notices[0].token, "session");
    }
  }
});

test("a stream granted after stop is immediately discarded", async () => {
  const f = fixture({ deferred: true });
  const pending = f.start();
  await f.send("stop");
  f.release();
  assert.equal((await pending).ok, false);
  assert.equal(f.stats().stopped, 1);
  assert.equal((await f.pulse(0)).ok, false);
});

test("a static slide has one 18-second burst, then only heartbeats until a new slide", async () => {
  for (const pace of ["regular", "reduced"]) {
    const f = fixture();
    await f.start();
    const interval = pace === "regular" ? 4000 : 6000;
    const pulse = ms => f.pulse(ms, { pace });
    assert.equal((await pulse(0)).jpeg, undefined);
    assert.equal((await pulse(interval)).jpeg, jpeg);
    for (let ms = 2000; ms <= 70000; ms += 2000) {
      const reply = await pulse(2000);
      assert.equal(reply.ok, true);
      if (ms < 18000) assert.equal(reply.jpeg, jpeg);
      else assert.equal(Object.hasOwn(reply, "jpeg"), false);
    }
    assert.equal(f.stats().encoded, 1);
    f.setImage("b");
    assert.equal((await pulse(interval)).jpeg, undefined);
    assert.equal((await pulse(interval)).jpeg, jpeg);
    assert.equal(f.stats().encoded, 2);
  }
});

test("a held first frame is insufficient to confirm a stable slide", async () => {
  const f = fixture();
  await f.start();
  for (let i = 0; i < 6; i++) {
    assert.equal((await f.pulse(2000, {}, false)).jpeg, undefined);
  }
  assert.equal(f.stats().encoded, 0);
});
