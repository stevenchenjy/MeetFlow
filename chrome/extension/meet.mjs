// The extension never requests access to browsing history or all sites.
export function roomFromURL(value) {
  try {
    const u = new URL(value)
    if (u.origin !== 'https://meet.google.com' || u.protocol !== 'https:' ||
        u.username || u.password) return null
    return /^\/([a-z]{3}-[a-z]{4}-[a-z]{3})\/?$/.exec(u.pathname)?.[1] ?? null
  } catch {
    return null
  }
}

// Chrome serializes this function into the isolated world of one document.
// Do not close over module state. No page text, names or images leave this probe.
export function probeMeet(room) {
  if (window !== window.top || location.origin !== 'https://meet.google.com' ||
      location.protocol !== 'https:' || location.username || location.password ||
      location.pathname.replace(/\/$/, '') !== '/' + room) return null

  const control = 'button,[role="button"]'
  const selector = control + ',[role="status"],[aria-live="polite"],[aria-label],[data-tooltip]'
  const nodes = document.querySelectorAll(selector)
  const local = /^(?:(?:you(?: are|'re)|youre) (?:currently )?(?:presenting|sharing)(?: .*)?|stop (?:presenting|sharing|sharing screen)|your (?:entire )?screen is being shared|(?:你|您|我)正在(?:共享|分享|演示|共用).*|停止(?:共享|分享|演示|共用))$/iu
  const remote = /^(?:[\p{L}\p{N}][\p{L}\p{N}.'-]{0,30} ){1,5}(?:\((?:guest|external)\) )?(?:is (?:now |currently )?(?:presenting(?: to everyone)?|sharing (?:their |his |her |a )?(?:screen|window|tab|presentation))|\((?:presenting|presentation|sharing screen)\))$/iu
  const leave = /^(?:leave (?:the )?(?:call|meeting)|hang up|离开通话|退出通话|结束通话|挂断|离开会议|退出会议|離開通話|結束通話|掛斷|離開會議|退出會議)$/iu
  let inCall = false
  let presenting = false
  let self = false
  // A changing chat message, an editable field or an inactive participant row
  // must never grant permission to capture. Inspect short UI labels only.
  for (const el of nodes) {
    if (el.closest('[role="log"],[role="textbox"],[contenteditable="true"],[aria-hidden="true"],[hidden],aside,[role="complementary"]')) continue
    const button = el.matches(control)
    const labels = [el.getAttribute('aria-label'), el.getAttribute('data-tooltip')]
    if (button || el.matches('[role="status"],[aria-live="polite"]')) {
      const text = el.textContent
      if (text && text.length <= 128) labels.push(text)
    }
    for (const raw of labels) {
      if (!raw || raw.length > 128 || /[\r\n]/.test(raw)) continue
      const label = raw.trim().replace(/’/g, "'").replace(/\s+/g, ' ').replace(/[.。]$/, '')
      const base = label.split(/[(（]/, 1)[0].trim()
      const isLeave = button && !el.disabled && el.getAttribute('aria-disabled') !== 'true' && leave.test(base)
      const isSelf = local.test(label) || local.test(base)
      const isRemote = !/^(?:you|me|nobody|no one|who|someone)\b/iu.test(label) &&
        !/\b(?:said|says|asked|whether|if|when|not|tomorrow|yesterday)\b/iu.test(label) &&
        (remote.test(label) || /^[\p{L}\p{N}.'-]{1,32}正在(?:共享|分享|演示|共用)(?:屏幕|螢幕|画面|畫面|窗口|視窗|桌面)$/u.test(label))
      if (!isLeave && !isSelf && !isRemote) continue
      const style = getComputedStyle(el)
      if (!el.getClientRects().length || style.visibility !== 'visible' || Number(style.opacity) === 0) continue
      if (isLeave) inCall = true
      if (isSelf) self = true
      if (isRemote) presenting = true
    }
  }
  const pip = Boolean(document.pictureInPictureElement || window.documentPictureInPicture?.window)
  return { inCall, presenting: inCall && presenting && !self && !pip }
}

export function validFrame(result) {
  if (!result?.ok) return false
  const jpeg = result.jpeg
  return jpeg === undefined || (typeof jpeg === 'string' && jpeg.length <= 600000 &&
    jpeg.startsWith('/9j/') && /^[A-Za-z0-9+/]+={0,2}$/.test(jpeg))
}
