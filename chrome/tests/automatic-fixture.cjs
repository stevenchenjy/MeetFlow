const { chromium } = require('playwright')
const { execFileSync, spawn } = require('node:child_process')
const { createHash } = require('node:crypto')
const { join, resolve } = require('node:path')
const assert = require('node:assert/strict')
const fs = require('node:fs')

const extension = resolve(__dirname, '../extension')
const key = require(join(extension, 'manifest.json')).key
const id = [...createHash('sha256').update(Buffer.from(key, 'base64')).digest('hex').slice(0, 32)]
  .map(n => 'abcdefghijklmnop'[parseInt(n, 16)]).join('')
const room = 'abc-defg-hij'
const url = 'https://meet.google.com/' + room
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))

// Only the video has the desired colors. Both the call chrome and the decoy
// are red. Start the presentation only after switching away from the call.
const fixture = `<!doctype html><body style="background:#ec0b20;color:white">
  <button aria-label="Leave call">Leave</button>
  <button id="status">Share screen</button>
  <section hidden aria-label="Presentation">
    <h2>Robin (Presenting)</h2>
    <video autoplay playsinline muted width="800" height="450"></video>
  </section>
  <script>
    const canvas = document.createElement('canvas')
    canvas.width = 800
    canvas.height = 450
    const ctx = canvas.getContext('2d')
    const video = document.querySelector('video')
    let second = false
    function paint() {
      ctx.fillStyle = second ? '#0ac43c' : '#0844d0'
      ctx.fillRect(0, 0, 800, 450)
      ctx.fillStyle = 'white'
      ctx.font = 'bold 46px sans-serif'
      ctx.fillText(second ? 'Pilot rollout' : 'Pilot region', 65, 110)
      ctx.fillText(second ? 'Project code CEDAR-81' : 'Osaka warehouse', 65, 215)
      ctx.fillText(second ? 'Stage two deployment' : 'Capacity limit 420 accounts', 65, 320)
      video.srcObject.getVideoTracks()[0].requestFrame()
    }
    window.present = async () => {
      document.querySelector('section').hidden = false
      document.querySelector('#status').textContent = 'Robin is presenting'
      video.srcObject = canvas.captureStream(5)
      paint()
      setInterval(paint, 200)
      await video.play()
    }
    window.changeSlide = () => { second = true; paint() }
  </script></body>`

async function launchFixture(home, env) {
  assert(home.startsWith(fs.realpathSync(require('node:os').tmpdir()) + '/meetflow-'))
  const profile = join(home, 'Chrome')
  let child, context, worker
  async function close() {
    await context?.browser()?.close().catch(() => {})
    if (child?.pid && child.exitCode === null && !child.signalCode) {
      const exited = new Promise(resolve => child.once('exit', resolve))
      child.kill()
      const timeout = setTimeout(() => child.kill('SIGKILL'), 5000)
      await exited
      clearTimeout(timeout)
    }
  }
  try {
    execFileSync('python3', ['-I', resolve(__dirname, '../native/install.py')], { env })
    const name = 'local.meetflow.slides.json'
    const support = join(home, 'Library/Application Support')
    const host = join(support, 'Google/Chrome/NativeMessagingHosts', name)
    for (const dir of [profile, join(support, 'Google/Chrome for Testing'), join(support, 'Chromium')]) {
      fs.mkdirSync(join(dir, 'NativeMessagingHosts'), { recursive: true })
      fs.copyFileSync(host, join(dir, 'NativeMessagingHosts', name))
    }
    // Playwright normally emulates focus on every attached page, even on a
    // background tab. Use its noDefaults mode so Chrome really hides the call.
    child = spawn(process.env.MEETFLOW_TEST_CHROME || chromium.executablePath(), [
      '--headless=new', '--no-first-run', '--no-default-browser-check', '--use-mock-keychain',
      '--disable-background-networking', '--disable-component-extensions-with-background-pages',
      '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=0',
      '--user-data-dir=' + profile, '--window-size=1100,700',
      '--disable-extensions-except=' + extension, '--load-extension=' + extension, 'about:blank'
    ], { env, stdio: 'ignore' })
    let launchError
    child.on('error', error => { launchError = error })
    const endpoint = join(profile, 'DevToolsActivePort')
    for (let i = 0; i < 120 && !fs.existsSync(endpoint); i++) {
      if (launchError) throw launchError
      if (child.exitCode !== null) throw Error('Chrome exited during startup')
      await sleep(100)
    }
    const [port] = fs.readFileSync(endpoint, 'utf8').split('\n')
    assert(/^\d+$/.test(port))
    const browser = await chromium.connectOverCDP('http://127.0.0.1:' + port, { noDefaults: true, timeout: 10000 })
    context = browser.contexts()[0]
    context.setDefaultTimeout(12000)
    await context.route('**/*', route => route.fulfill({
      contentType: 'text/html',
      body: route.request().url() === url ? fixture : '<body style="background:red">Red decoy</body>'
    }))
    const page = context.pages()[0]
    const own = w => w.url().startsWith('chrome-extension://' + id + '/')
    worker = context.serviceWorkers().find(own) ||
      await context.waitForEvent('serviceworker', { predicate: own, timeout: 8000 })
    await page.goto(url)
    await page.bringToFront()
    return { context, page, worker, close }
  } catch (error) {
    await close()
    throw error
  }
}

async function switchAway({ context, page, worker }) {
  const opened = context.waitForEvent('page')
  const [sourceId, decoyId] = await worker.evaluate(async url => {
    const [source] = await chrome.tabs.query({ active: true, url })
    const other = await chrome.tabs.create({
      url: 'https://example.test/', windowId: source.windowId, active: true
    })
    return [source.id, other.id]
  }, url)
  const decoy = await opened
  await decoy.waitForURL('https://example.test/')
  await page.waitForFunction(() => document.hidden, null, { polling: 100, timeout: 5000 })
  async function verifySelection() {
    const [source, other] = await worker.evaluate(ids => Promise.all(ids.map(i => chrome.tabs.get(i))),
      [sourceId, decoyId])
    assert.equal(source.windowId, other.windowId)
    assert.equal(source.active, false)
    assert.equal(await page.evaluate(() => document.visibilityState), 'hidden')
    assert.equal(other.active, true)
    assert.equal(await decoy.textContent('body'), 'Red decoy')
    assert.equal(await worker.evaluate(() => chrome.offscreen.hasDocument()), false)
  }
  await verifySelection()
  await page.evaluate(() => window.present())
  return { sourceId, decoy, verifySelection }
}

module.exports = { launchFixture, switchAway, room }
