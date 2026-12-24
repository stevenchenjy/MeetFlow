import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createContext, runInContext } from 'node:vm'
import { samplePresentation } from '../extension/presenter.mjs'

const room = 'abc-defg-hij'
const jpeg = '/9j/2Q=='

function fixture() {
  let now = 0, frame = 1, encodes = 0
  const scene = { image: 'a', jpeg }
  const track = { enabled: true, muted: false, readyState: 'live' }
  const tile = makeElement({ label: 'Presentation' })
  const title = makeElement({ textContent: 'Robin (Presenting)' })
  function makeElement(extras) {
    return {
      closest() { return this.excluded ? this : null },
      matches(selector) {
        return (this.boundary && selector.includes('body')) ||
          (this.participant && selector.includes('data-participant-id'))
      },
      getAttribute(key) { return key === 'aria-label' ? this.label : null },
      getClientRects() { return this.noLayout ? [] : [{}] },
      checkVisibility() { return !this.hidden },
      querySelectorAll(selector) {
        if (selector === 'video') return this.videos ?? []
        return this.headings ?? []
      },
      ...extras
    }
  }
  const video = makeElement({
    parentElement: tile,
    videoWidth: 2560, videoHeight: 1600, readyState: 4, paused: false, ended: false,
    getVideoPlaybackQuality: () => ({ totalVideoFrames: frame }),
    srcObject: { getVideoTracks: () => [track] },
    getBoundingClientRect: () => ({ left: 0, top: 0, right: 640, bottom: 400, width: 640, height: 400 })
  })
  tile.videos = [video]
  tile.headings = [title]
  const document = {
    videos: [video],
    controls: [makeElement({ label: 'Leave call' }), makeElement({ label: 'Robin is presenting' })],
    querySelectorAll(selector) { return selector === 'video' ? this.videos : this.controls },
    createElement(type) {
      assert.equal(type, 'canvas')
      return {
        getContext: () => ({
          drawImage(source) {
            if (source !== video) scene.wrongSource = true
            scene.draws = (scene.draws || 0) + 1
          },
          getImageData(x, y, w, h) {
            if (scene.tainted) throw Error('cannot read')
            const data = new Uint8ClampedArray(w * h * 4)
            if (scene.image === 'a') data.fill(220, 0, data.length / 2)
            if (scene.image === 'b') data.fill(190, data.length / 2)
            return { data }
          }
        }),
        toDataURL(format) {
          encodes++
          scene.output = [format, this.width, this.height]
          return 'data:image/jpeg;base64,' + scene.jpeg
        }
      }
    }
  }
  const window = { innerWidth: 1200, innerHeight: 800 }
  window.top = window
  const location = new URL('https://meet.google.com/' + room + '?authuser=2')
  const context = createContext({ document, window, location, performance: { now: () => now } })
  const sample = runInContext('(' + samplePresentation.toString() + ')', context)
  return { document, tile, title, video, track, window, scene, location, makeElement,
    pulse(ms = 0, { token = 'session', pace = 'regular', fresh = true } = {}) {
      now += ms
      if (fresh) frame++
      return sample(room, token, pace)
    }, encodes: () => encodes }
}

test('only the uniquely labelled presentation video contributes pixels', () => {
  for (const variant of ['heading', 'region', 'both']) {
    const f = fixture()
    if (variant === 'heading') f.tile.label = ''
    if (variant === 'region') f.tile.headings = []
    f.document.videos.unshift(f.makeElement({ ...f.video, parentElement: f.makeElement({ participant: true }) }))
    assert.equal(f.pulse().jpeg, undefined)
    assert.equal(f.pulse(2000).jpeg, undefined)
    assert.equal(f.pulse(2000).jpeg, jpeg)
    assert.equal(f.scene.wrongSource, undefined)
    assert.deepEqual(f.scene.output, ['image/jpeg', 1440, 900])
  }
})

test('a banner alone, a gallery, a local share or hidden media cannot authorize a sample', () => {
  for (const alter of [
    f => { f.tile.headings = []; f.tile.label = 'Camera' },
    f => { f.tile.videos.push({}) },
    f => { f.document.videos.push(f.video) },
    f => { f.tile.boundary = true },
    f => { f.video.participant = true },
    f => { f.video.excluded = true },
    f => { f.video.hidden = true },
    f => { f.video.noLayout = true },
    f => { f.tile.label = ''; f.title.excluded = true },
    f => { f.tile.label = ''; f.title.textContent = 'Taylor is presenting today' },
    f => { f.title.textContent = 'Robin (Camera)' },
    f => { f.title.textContent = 'Robin (You, presenting)' },
    f => { f.title.textContent = 'You (Presenting)' },
    f => { f.document.controls.push(f.makeElement({ textContent: 'Stop presenting' })) },
    f => { f.document.pictureInPictureElement = {} },
    f => { f.window.documentPictureInPicture = { window: {} } },
    f => { f.window.top = {} },
    f => { f.location.pathname = '/abc-defg-hii' },
    f => { f.location.hostname = 'example.test' },
    f => { f.video.paused = true },
    f => { f.video.ended = true },
    f => { f.video.readyState = 1 },
    f => { f.video.srcObject = null },
    f => { f.track.muted = true },
    f => { f.track.readyState = 'ended' },
    f => { f.track.enabled = false }
  ]) {
    const f = fixture()
    alter(f)
    assert.equal(f.pulse().reason, 'unavailable', String(alter))
    assert.equal(f.scene.draws, undefined, String(alter))
  }
})

test('static content emits fresh JPEGs in one short burst and waits for a changed slide', () => {
  for (const pace of ['regular', 'reduced']) {
    const f = fixture()
    const interval = pace === 'regular' ? 4000 : 6000
    const pulse = ms => f.pulse(ms, { pace })
    assert.equal(pulse(0).jpeg, undefined)
    assert.equal(pulse(interval - 2000).jpeg, undefined)
    assert.equal(pulse(2000).jpeg, jpeg)
    for (let i = 2; i <= 32; i += 2) {
      assert.equal(pulse(2000).jpeg, i < 18 ? jpeg : undefined)
    }
    f.scene.image = 'b'
    assert.equal(pulse(interval).jpeg, undefined)
    assert.equal(pulse(interval).jpeg, jpeg)
  }
})

test('stale or interrupted samples cannot count as a second frame', () => {
  const f = fixture()
  assert.equal(f.pulse().jpeg, undefined)
  assert.equal(f.pulse(4000, { fresh: false }).jpeg, undefined)
  assert.equal(f.pulse(4000, { fresh: false }).reason, 'unavailable')
  for (let n = 0; n < 5; n++) {
    assert.equal(f.pulse(2000, { fresh: false }).reason, 'unavailable')
  }
  assert.equal(f.scene.draws, 1)
  assert.equal(f.pulse(4000).jpeg, undefined)
  assert.equal(f.pulse(4000).jpeg, jpeg)
  assert.equal(f.pulse(2000, { fresh: false }).jpeg, undefined)
  assert.equal(f.pulse(4000, { pace: 'paused' }).reason, 'unavailable')
  assert.equal(f.pulse(4000).jpeg, undefined)
  assert.equal(f.pulse(4000, { pace: 'reset' }).jpeg, undefined)
  assert.equal(f.pulse(4000).jpeg, undefined)
  assert.equal(f.pulse(4000, { token: 'new' }).jpeg, undefined)
  assert.equal(f.pulse(4000, { token: 'new' }).jpeg, jpeg)
  assert.equal(f.pulse(9500, { token: 'new' }).jpeg, undefined)
  const replacement = { ...f.track }
  f.video.srcObject = { getVideoTracks: () => [replacement] }
  assert.equal(f.pulse(4000, { token: 'new' }).jpeg, undefined)
})

test('blank, tainted and oversized frames are discarded', () => {
  const f = fixture()
  f.scene.image = 'blank'
  assert.equal(f.pulse().reason, 'unavailable')
  f.scene.image = 'a'
  f.scene.tainted = true
  assert.equal(f.pulse(4000).reason, 'unavailable')
  f.scene.tainted = false
  f.scene.jpeg = '/9j/' + 'A'.repeat(600000)
  assert.equal(f.pulse(4000).jpeg, undefined)
  assert.equal(f.pulse(4000).reason, 'unavailable')
  assert.equal(f.encodes(), 2)
})
