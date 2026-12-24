// Chrome serializes this function into an isolated world in the verified Meet
// document. The worker checks the call and remote presenter before and after
// injection. Do not close over module state or read a canvas from the page.
export function samplePresentation(room, token, pace) {
  const key = Symbol.for('meetflow.presentation.v1')
  let state = globalThis[key]
  const reset = () => {
    if (state?.token === token) delete globalThis[key]
  }
  const unavailable = () => {
    reset()
    return { ok: true, reason: 'unavailable' }
  }
  if (pace === 'reset') {
    reset()
    return { ok: true }
  }
  if (window !== window.top || location.origin !== 'https://meet.google.com' ||
      location.protocol !== 'https:' || location.username || location.password ||
      typeof room !== 'string' || !/^[a-z]{3}-[a-z]{4}-[a-z]{3}$/.test(room) ||
      location.pathname.replace(/\/$/, '') !== '/' + room ||
      !token || typeof token !== 'string' || !['regular', 'reduced'].includes(pace) ||
      document.pictureInPictureElement || window.documentPictureInPicture?.window) return unavailable()

  // An active call can have a presentation, a camera and a chat with very
  // similar labels. Only consider one live video explicitly inside a named
  // presentation tile. A page-wide banner never identifies a video by itself.
  const excluded = 'aside,nav,[role="complementary"],[role="log"],[role="textbox"],[contenteditable="true"],[hidden],[aria-hidden="true"],[inert]'
  const boundary = 'body,main,[role="main"],[role="grid"],[role="list"],[role="toolbar"]'
  const tile = '[data-participant-id],[data-requested-participant-id],[role="gridcell"],[role="listitem"]'
  const heading = 'h1,h2,h3,h4,h5,h6,[role="heading"]'
  const local = /^(?:(?:you(?: are|'re)?|me) (?:\(.*\b(?:presenting|presentation)\)|(?:currently )?(?:presenting|sharing)\b.*)|stop (?:presenting|sharing).*|(?:你|您|我)正在(?:共享|分享|演示|共用).*|停止(?:共享|分享|演示|共用).*)$/iu
  const presenter = /^(?:[\p{L}\p{N}][\p{L}\p{N}.'-]{0,30} ){1,5}(?:\((?:guest|external)\) )?\((?:presenting|presentation|sharing screen)\)$/iu
  function label(element, allowText) {
    const value = element.getAttribute('aria-label') || (allowText && element.textContent)
    if (!value || value.length > 128 || /[\r\n]/.test(value)) return ''
    return value.trim().replace(/’/g, "'").replace(/\s+/g, ' ')
  }
  function visible(el) {
    return !el.closest(excluded) && el.getClientRects().length &&
      el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })
  }
  function namedTile(video) {
    for (let el = video, depth = 0; el && depth < 14; el = el.parentElement, depth++) {
      if (el.matches(boundary)) break
      if (el !== video && el.querySelectorAll('video').length !== 1) break
      const titles = [...el.querySelectorAll(heading)].filter(visible)
      const title = titles.length === 1 ? label(titles[0], true) : ''
      const name = label(el, false)
      if (titles.length > 1 || local.test(name) || local.test(title) ||
          /\(you(?:,|\))/i.test(title) || /\(you(?:,|\))/i.test(name)) return false
      const presentation = /^(?:presentation|演示文稿|共享屏幕|分享螢幕)$/i
      if (title && !presentation.test(title) && !presenter.test(title)) return false
      if (presentation.test(name) || presenter.test(name) || presenter.test(title)) return true
      // Never climb out of a camera tile to match a sibling's heading.
      if (el.matches(tile)) break
    }
    return false
  }

  function difference(a, b) {
    if (!a || !b) return 1
    let changed = 0
    for (let i = 0; i < a.length; i++) {
      if (Math.abs(a[i] - b[i]) > 12) changed++
    }
    return changed / a.length
  }

  try {
    for (const control of document.querySelectorAll('button,[role="button"]')) {
      if (local.test(label(control, true)) && visible(control)) return unavailable()
    }
    const candidates = [...document.querySelectorAll('video')].filter(el => {
      if (!visible(el)) return false
      const rect = el.getBoundingClientRect()
      return rect.width >= 160 && rect.height >= 96 && rect.right > 0 && rect.bottom > 0 &&
        rect.left < window.innerWidth && rect.top < window.innerHeight && namedTile(el)
    })
    if (candidates.length !== 1) return unavailable()
    const [video] = candidates
    const tracks = video.srcObject?.getVideoTracks?.()
    const track = tracks?.[0]
    if (tracks?.length !== 1 || track.readyState !== 'live' || track.muted || !track.enabled ||
        video.ended || video.paused || video.readyState < 2 ||
        video.videoWidth < 320 || video.videoHeight < 180) return unavailable()
    const frame = video.getVideoPlaybackQuality().totalVideoFrames
    if (!Number.isSafeInteger(frame) || frame < 1) return unavailable()
    const now = performance.now()
    // Weak references cannot keep a departed participant's media alive.
    if (state?.token !== token || state.room !== room || state.video.deref() !== video ||
        state.track.deref() !== track || now - state.lastSeen > 8000 || frame < state.frame) {
      state = globalThis[key] = { token, room, video: new WeakRef(video),
        track: new WeakRef(track), sampled: -Infinity, burstUntil: 0 }
    }
    state.lastSeen = now
    if (frame === state.frame) {
      if (now - state.sampled < 8000) return { ok: true }
      // Keep the counter until the stream advances so the worker can flag
      // a persistent freeze. Recovery needs two new stable samples.
      state.previous = state.sent = undefined
      state.burstUntil = 0
      return { ok: true, reason: 'unavailable' }
    }
    // During a brief burst the native sampler needs a candidate in each
    // heartbeat. Encode a fresh frame each time, never retain the JPEG.
    const interval = now < state.burstUntil ? 1750 : pace === 'regular' ? 3000 : 6000
    if (now - state.sampled < interval) return { ok: true }
    state.sampled = now
    state.frame = frame

    const canvas = document.createElement('canvas')
    try {
      canvas.width = 160
      canvas.height = 96
      const ctx = canvas.getContext('2d', { alpha: false, willReadFrequently: true })
      ctx.drawImage(video, 0, 0, 160, 96)
      const rgba = ctx.getImageData(0, 0, 160, 96).data
      const pixels = new Uint8Array(160 * 96)
      let low = 255, high = 0
      for (let i = 0; i < pixels.length; i++) {
        const j = i * 4
        const gray = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8
        pixels[i] = gray
        low = Math.min(low, gray)
        high = Math.max(high, gray)
      }
      if (high - low <= 32) return unavailable()
      const stable = difference(pixels, state.previous) < 0.035
      state.previous = pixels
      if (!stable) {
        state.burstUntil = 0
        state.sent = undefined
        return { ok: true }
      }
      if (difference(pixels, state.sent) >= 0.0004) {
        state.sent = pixels
        state.burstUntil = now + 18000
      }
      if (now >= state.burstUntil) return { ok: true }

      const scale = Math.min(1, 1440 / video.videoWidth, 900 / video.videoHeight)
      canvas.width = Math.floor(video.videoWidth * scale)
      canvas.height = Math.floor(video.videoHeight * scale)
      if (canvas.width < 160 || canvas.height < 96) return unavailable()
      ctx.drawImage(video, 0, 0, canvas.width, canvas.height)
      const prefix = 'data:image/jpeg;base64,'
      for (const quality of [0.78, 0.53]) {
        const data = canvas.toDataURL('image/jpeg', quality)
        if (data.startsWith(prefix + '/9j/') && data.length - prefix.length <= 600000) {
          return { ok: true, jpeg: data.slice(prefix.length) }
        }
      }
      return unavailable()
    } finally {
      canvas.width = 0
    }
  } catch {
    // Some media surfaces cannot be read in this context. Never substitute
    // another video, the active tab or the desktop.
    return unavailable()
  }
}
