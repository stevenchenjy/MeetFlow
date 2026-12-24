import { roomFromURL, probeMeet, validFrame } from './meet.mjs'

const HOST = 'local.meetflow.slides'
const OFFSCREEN = 'offscreen.html'
const READY = 'Connect this Meet tab to MeetFlow'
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
  if (s !== current) throw Error('stopped')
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
  return shutdown(s, code === 'inactive' ? 'APP' : '!', messages[code] || messages.stream, true)
}

function native(s, request) {
  alive(s)
  const response = new Promise((resolve, reject) => {
    s.reject = reject
    s.reply = result => {
      if (result?.ok && ['regular', 'reduced', 'paused'].includes(result.pace)) resolve(result.pace)
      else reject(Error(result?.error === 'busy' ? 'busy' : 'inactive'))
    }
    try { s.port.postMessage(request) } catch { reject(Error('native')) }
  })
  return bounded(response, 2500).finally(() => { s.reject = null; s.reply = null })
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

async function pulse(s) {
  if (s !== current || s.busy) return
  s.busy = true
  try {
    const before = await inspect(s)
    const result = await bounded(offscreen(s, 'pulse', { presenting: before, pace: s.pace }))
    if (!validFrame(result)) throw Error('stream')
    const after = await inspect(s)
    const presenting = before && after
    const request = { op: 'pulse', room: s.room, presenting }
    if (presenting && result.jpeg) request.jpeg = result.jpeg
    if (before && !after) await bounded(offscreen(s, 'pulse', { presenting: false, pace: s.pace }))
    s.pace = await native(s, request)
    alive(s)
    if (s.pace === 'paused') throw Error('paused')
    const mode = presenting ? (request.jpeg ? 'LIVE' : 'SCAN') : 'ON'
    if (mode !== s.mode) {
      s.mode = mode
      badge(mode, (mode === 'LIVE' ? 'Sending selected Meet slides to the Mac' :
        mode === 'SCAN' ? 'Checking for a stable slide' : 'Connected, waiting for presentation') +
        '. Click to disconnect slides. Audio is controlled by MeetFlow.')
    }
  } catch (error) { await fail(s, error) }
  finally { s.busy = false }
}

async function click(tab) {
  if (closing) return
  if (current) return shutdown(current)
  const room = roomFromURL(tab.url)
  if (!room || !Number.isInteger(tab.id) || !tab.active || tab.incognito) {
    badge('MEET', 'Click on a joined Google Meet tab in a regular window.', true)
    return
  }
  const s = { tab: tab.id, room, token: crypto.randomUUID() }
  current = s
  badge('…', 'Checking this meeting with MeetFlow')
  try {
    await inspect(s)
    alive(s)
    s.port = chrome.runtime.connectNative(HOST)
    s.port.onMessage.addListener(message => s.reply?.(message))
    s.port.onDisconnect.addListener(() => {
      const missing = !!chrome.runtime.lastError
      if (s === current) void fail(s, Error(missing ? 'native' : 'inactive'))
    })
    s.pace = await native(s, { op: 'start', room })
    alive(s)
    if (s.pace === 'paused') throw Error('paused')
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
  if (current?.tab === id && (change.status === 'loading' || change.discarded ||
      (change.url && roomFromURL(change.url) !== current.room))) void shutdown(current)
})
chrome.tabs.onRemoved.addListener(id => { if (current?.tab === id) void shutdown(current) })
chrome.tabs.onReplaced.addListener((_, old) => { if (current?.tab === old) void shutdown(current) })
chrome.runtime.onMessage.addListener((msg, sender) => {
  if (current && sender.id === chrome.runtime.id && sender.url === chrome.runtime.getURL(OFFSCREEN) &&
      msg?.to === 'worker' && msg.op === 'ended' && msg.token === current.token) {
    void fail(current, Error('stream'))
  }
})
