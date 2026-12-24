import { roomFromURL, probeMeet, validFrame } from './meet.mjs'
import { samplePresentation } from './presenter.mjs'

const HOST = 'local.meetflow.slides'
const OFFSCREEN = 'offscreen.html'
const READY = chrome.runtime.getManifest().action.default_title
// A waiting port can only observe an existing grant. It has no audio controls.
const waiting = new Map()
let current = null
let closing = false

// Badge labels are global so they remain visible when another tab is selected.
function badge(text, title, warning = false) {
  const color = warning ? '#A34712' : text === 'LIVE' ? '#A82038' : '#00695E'
  void Promise.all([
    chrome.action.setBadgeBackgroundColor({ color }),
    chrome.action.setBadgeText({ text }),
    chrome.action.setTitle({ title })
  ]).catch(() => {})
}

function bounded(promise, ms = 3500) {
  let timer
  return Promise.race([
    promise,
    new Promise((_, reject) => { timer = setTimeout(() => reject(Error('timeout')), ms) })
  ]).finally(() => clearTimeout(timer))
}

function alive(s) {
  if (s !== current && waiting.get(s.tab) !== s) throw Error('stopped')
}

function offscreen(s, op, data = {}) {
  return chrome.runtime.sendMessage({ to: 'offscreen', token: s.token, op, ...data })
}

async function shutdown(s, label = '', reason = READY, warning = false) {
  if (s !== current) return
  closing = true
  current = null
  clearInterval(s.timer)
  s.reject?.(Error('stopped'))
  try { s.port?.postMessage({ op: 'stop' }) } catch {}
  try { s.port?.disconnect() } catch {}
  badge(label, reason, warning)
  if (s.auto) {
    try { await presentation(s, 'reset') } catch {}
    closing = false
    return
  }
  try {
    if (s.creating) await s.creating
    if (await chrome.offscreen.hasDocument()) {
      try { await bounded(offscreen(s, 'stop'), 650) } catch {}
      await chrome.offscreen.closeDocument()
    }
  } catch {}
  closing = false
}

const messages = {
  inactive: 'Start an approved Meet recording in MeetFlow with automatic slides on, then click again.',
  busy: 'MeetFlow already has a connected tab.',
  native: 'Open MeetFlow and check the MeetFlow Slides native host installation.',
  probe: 'Join the full Google Meet call first. Keep the call controls visible, then click again.',
  timeout: 'The connection timed out. Return to Meet and click to reconnect.',
  stream: 'Chrome could not capture this Meet tab. Select the call and try again.',
  paused: 'Slide capture paused. Return to Meet to reconnect after your Mac cools.'
}
function fail(s, err) {
  const code = err?.message
  if (s.auto && (code === 'inactive' || code === 'probe')) return shutdown(s)
  return shutdown(s, code === 'inactive' ? 'APP' : '!', messages[code] || messages.stream, true)
}

function connect(s) {
  s.port = chrome.runtime.connectNative(HOST)
  s.port.onMessage.addListener(message => s.reply?.(message))
  s.port.onDisconnect.addListener(() => {
    const error = Error(chrome.runtime.lastError ? 'native' : 'inactive')
    s.closed = true
    s.reject?.(error)
    if (s === current) void fail(s, error)
  })
}

function native(s, request) {
  alive(s)
  const response = new Promise((resolve, reject) => {
    s.reject = reject
    s.reply = result => {
      if (result?.ok && ['regular', 'reduced', 'paused'].includes(result.pace)) {
        if (request.op === 'start' || request.op === 'watch') s.session = result.session
        resolve(result.pace)
      } else reject(Error(result?.error === 'busy' ? 'busy' : 'inactive'))
    }
    try { s.port.postMessage(request) } catch { reject(Error('native')) }
  })
  return bounded(response, request.op === 'watch' ? 22500 : 2500)
    .finally(() => { s.reject = null; s.reply = null })
}

async function inspect(s) {
  alive(s)
  const target = { tabId: s.tab }
  if (s.doc) target.documentIds = [s.doc]
  const [match] = await bounded(chrome.scripting.executeScript({
    target, func: probeMeet, args: [s.room], world: 'ISOLATED'
  }))
  alive(s)
  if (!match?.documentId || match.frameId !== 0 || (s.doc && s.doc !== match.documentId) ||
      match.result?.inCall !== true) throw Error('probe')
  s.doc = match.documentId
  return match.result.presenting === true
}

async function presentation(s, pace) {
  const [match] = await bounded(chrome.scripting.executeScript({
    target: { tabId: s.tab, documentIds: [s.doc] },
    func: samplePresentation, args: [s.room, s.token, pace], world: 'ISOLATED'
  }))
  if (match?.documentId !== s.doc || match.frameId !== 0) throw Error('probe')
  return match.result
}

function cancelWait(tab) {
  const s = waiting.get(tab)
  if (!s) return
  waiting.delete(tab)
  s.reject?.(Error('stopped'))
  try { s.port?.disconnect() } catch {}
}

async function automatic(sender) {
  const tab = sender.tab
  const room = roomFromURL(sender.url)
  if (current || closing || !room || roomFromURL(tab?.url) !== room ||
      !Number.isInteger(tab.id) || !tab.active || tab.incognito || waiting.has(tab.id) ||
      !sender.documentId || sender.frameId !== 0 || sender.documentLifecycle !== 'active') return
  const s = { auto: true, tab: tab.id, doc: sender.documentId, room, token: crypto.randomUUID() }
  waiting.set(s.tab, s)
  try {
    await inspect(s)
    // Only an opaque recording ID survives service worker restarts. A page
    // reload or an explicit disconnect must not silently claim the same grant.
    const { lastGrant } = await chrome.storage.session.get('lastGrant')
    alive(s)
    connect(s)
    const request = { op: 'watch', room }
    if (lastGrant) request.ignore = lastGrant
    s.pace = await native(s, request)
    alive(s)
    if (!s.session || s.session === lastGrant || s.pace === 'paused') return
    const selected = await chrome.tabs.get(s.tab)
    if (!selected.active || selected.incognito || roomFromURL(selected.url) !== room) return
    const visible = await chrome.tabs.query({active: true, url: 'https://meet.google.com/*'})
    if (visible.some(t => t.id !== s.tab && roomFromURL(t.url) === room)) {
      badge('MEET', 'Two windows show this meeting. Click on the viewer tab to choose it.', true)
      return
    }
    await inspect(s)
    alive(s)
    if (s.closed || current || closing) return
    current = s
    waiting.delete(s.tab)
    for (const id of waiting.keys()) cancelWait(id)
    await chrome.storage.session.set({ lastGrant: s.session })
    alive(s)
    s.timer = setInterval(() => void pulse(s), 2000)
    await pulse(s)
  } catch (error) {
    if (current === s) await fail(s, error)
    else if (waiting.get(s.tab) === s && error.message === 'native') badge('!', messages.native, true)
  } finally {
    if (waiting.get(s.tab) === s) cancelWait(s.tab)
  }
}

async function pulse(s) {
  if (s !== current || s.busy) return
  s.busy = true
  try {
    const before = await inspect(s)
    let result
    if (s.auto) {
      // Check the native grant again before reading pixels, including after a
      // suspended Mac wakes up. Never share a slide on the preflight pulse.
      if (before) {
        s.pace = await native(s, { op: 'check', room: s.room })
        alive(s)
        if (s.pace === 'paused') throw Error('paused')
      }
      result = before ? await presentation(s, s.pace) : { ok: true }
      if (!before && s.hadPresentation) await presentation(s, 'reset')
      s.hadPresentation = before
    } else {
      result = await bounded(offscreen(s, 'pulse', { presenting: before, pace: s.pace }))
    }
    if (!validFrame(result)) throw Error('stream')
    const after = await inspect(s)
    const presenting = before && after
    const request = { op: 'pulse', room: s.room, presenting }
    if (presenting && result.jpeg) request.jpeg = result.jpeg
    if (before && !after) {
      if (s.auto) await presentation(s, 'reset')
      else await bounded(offscreen(s, 'pulse', { presenting: false, pace: s.pace }))
    }
    s.pace = await native(s, request)
    alive(s)
    if (s.pace === 'paused') throw Error('paused')
    s.unavailable = presenting && result.reason === 'unavailable' ? (s.unavailable || 0) + 1 : 0
    const mode = s.unavailable >= 3 ? 'TAB' : presenting ? (request.jpeg ? 'LIVE' : 'SCAN') : 'ON'
    if (mode !== s.mode) {
      s.mode = mode
      if (mode === 'TAB') {
        badge('TAB', 'Cannot read the presentation video. On the original Meet tab, click to use full-tab capture.', true)
        return
      }
      badge(mode, (mode === 'LIVE' ? 'Sending selected Meet slides to the Mac' :
        mode === 'SCAN' ? 'Checking for a stable slide' : 'Connected, waiting for presentation') +
        '. Click to disconnect slides. Audio is controlled by MeetFlow.')
    }
  } catch (error) { await fail(s, error) }
  finally { s.busy = false }
}

async function click(tab) {
  if (closing) return
  const room = roomFromURL(tab.url)
  if (current) {
    if (current.mode !== 'TAB') return shutdown(current)
    if (tab.id !== current.tab || room !== current.room) return
    await shutdown(current)
  }
  if (!room || !Number.isInteger(tab.id) || !tab.active || tab.incognito) {
    badge('MEET', 'Click on a joined Google Meet tab in a regular window.', true)
    return
  }
  for (const id of waiting.keys()) cancelWait(id)
  const s = { tab: tab.id, room, token: crypto.randomUUID() }
  current = s
  badge('…', 'Checking this meeting with MeetFlow')
  try {
    await inspect(s)
    alive(s)
    connect(s)
    s.pace = await native(s, { op: 'start', room })
    alive(s)
    if (s.pace === 'paused') throw Error('paused')
    if (s.session) await chrome.storage.session.set({ lastGrant: s.session })
    alive(s)
    if (await chrome.offscreen.hasDocument()) await chrome.offscreen.closeDocument()
    alive(s)
    s.creating = chrome.offscreen.createDocument({
      url: OFFSCREEN, reasons: ['USER_MEDIA'],
      justification: 'Sample only the approved Meet tab while it is in the background.'
    })
    await bounded(s.creating)
    await inspect(s)
    const streamId = await bounded(chrome.tabCapture.getMediaStreamId({ targetTabId: s.tab }))
    alive(s)
    const stream = await bounded(offscreen(s, 'start', { streamId }), 5500)
    alive(s)
    if (!stream?.ok) throw Error('stream')
    s.timer = setInterval(() => void pulse(s), 2000)
    await pulse(s)
  } catch (error) { await fail(s, error) }
}

chrome.action.onClicked.addListener(tab => void click(tab))
chrome.tabs.onUpdated.addListener((id, change) => {
  const pending = waiting.get(id)
  if (pending && (change.status === 'loading' || change.discarded ||
      (change.url && roomFromURL(change.url) !== pending.room))) cancelWait(id)
  if (current?.tab === id && (change.status === 'loading' || change.discarded ||
      (change.url && roomFromURL(change.url) !== current.room))) void shutdown(current)
})
function removed(id) {
  cancelWait(id)
  if (current?.tab === id) void shutdown(current)
}
chrome.tabs.onRemoved.addListener(removed)
chrome.tabs.onReplaced.addListener((_, old) => removed(old))
chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if (sender.id === chrome.runtime.id && sender.tab && msg?.op === 'check-room') {
    automatic(sender).then(() => reply(null), () => reply(null))
    return true
  }
  if (current && sender.id === chrome.runtime.id && sender.url === chrome.runtime.getURL(OFFSCREEN) &&
      msg?.to === 'worker' && msg.op === 'ended' && msg.token === current.token) {
    void fail(current, Error('stream'))
  }
})
