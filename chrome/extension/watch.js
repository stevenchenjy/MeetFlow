// This script only wakes the worker on a visible Meet room. The Mac app alone
// approves a recording. No page data or media is sent by this script.
(() => {
  if (window.top !== window || chrome.extension.inIncognitoContext) return
  let pending = false
  async function check() {
    if (pending || document.visibilityState !== 'visible' ||
        !/^\/[a-z]{3}-[a-z]{4}-[a-z]{3}\/?$/.test(location.pathname)) return
    if (!chrome.runtime?.id) {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', check)
      return
    }
    pending = true
    try {
      await chrome.runtime.sendMessage({ op: 'check-room' })
    } catch {
      // Unloading or updating the extension cancels a pending check.
    } finally {
      pending = false
    }
  }
  const timer = setInterval(check, 2200)
  document.addEventListener('visibilitychange', check)
  void check()
})()
