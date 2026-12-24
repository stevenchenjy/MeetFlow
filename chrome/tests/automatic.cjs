// Isolated Mac + Chrome for Testing integration check. No extension action,
// real meeting or real user profile. A delayed lease stands in for Record.
const { launchFixture, switchAway, room } = require('./automatic-fixture.cjs')
const { randomUUID } = require('node:crypto')
const { join } = require('node:path')
const { tmpdir } = require('node:os')
const assert = require('node:assert/strict')
const fs = require('node:fs')

const home = fs.realpathSync(fs.mkdtempSync(join(tmpdir(), 'meetflow-automatic-')))
const env = { ...process.env, HOME: home, CFFIXED_USER_HOME: home, MEETFLOW_DATA_HOME: home }
const bridge = join(home, '.config/meetflow/chrome-bridge')
const active = join(bridge, 'active.json')
const latest = join(bridge, 'latest.json')
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
let worker, renewal, session, browser

function approve(target = room) {
  clearInterval(renewal)
  session = randomUUID()
  const renew = () => {
    const grant = { version: 1, session, room: target, expires: Date.now()/1000 + 8, pace: 'regular' }
    fs.writeFileSync(active + '.tmp', JSON.stringify(grant), { mode: 0o600 })
    fs.renameSync(active + '.tmp', active)
  }
  renew()
  renewal = setInterval(renew, 1800)
}

function packet() {
  try { return JSON.parse(fs.readFileSync(latest, 'utf8')) }
  catch (error) {
    if (error.code === 'ENOENT') return null
    throw error
  }
}

async function expectQuiet(ms) {
  const end = Date.now() + ms
  do {
    assert.equal(packet(), null, 'Unexpected native heartbeat')
    await sleep(150)
  } while (Date.now() < end)
}

async function until(description, matches, timeout = 12000) {
  const end = Date.now() + timeout
  while (Date.now() < end) {
    const p = packet()
    if (p) {
      assert.equal(p.room, room)
      assert.equal(p.session, session)
    }
    if (await matches(p)) return p
    await sleep(250)
  }
  const badge = await worker.evaluate(() => chrome.action.getTitle({}))
  throw Error('Timed out waiting for ' + description + '. Extension status: ' + badge)
}

async function run() {
  browser = await launchFixture(home, env)
  worker = browser.worker
  const { page } = browser
  await expectQuiet(2500)
  fs.mkdirSync(bridge, { mode: 0o700 })
  approve('xyz-xyza-xyz')
  await expectQuiet(3000)
  approve()
  const first = await until('an automatic link', p => p && !p.presenting)
  assert.equal(first.jpeg, undefined)
  assert.equal(await worker.evaluate(() => chrome.offscreen.hasDocument()), false)
  console.log('Delayed approval automatically linked the correct room.')

  const { sourceId, decoy, verifySelection } = await switchAway(browser)
  async function checkSlide(channel) {
    await until('slide ' + channel, async p => {
      if (!p?.jpeg) return false
      assert.equal(p.presenting, true)
      assert(Buffer.byteLength(p.jpeg, 'base64') <= 450000)
      const { width, height, rgb } = await decoy.evaluate(async jpeg => {
        const bytes = Uint8Array.from(atob(jpeg), c => c.charCodeAt(0))
        const image = await createImageBitmap(new Blob([bytes], { type: 'image/jpeg' }))
        const { width, height } = image
        const ctx = new OffscreenCanvas(1, 1).getContext('2d')
        // Sample the margin away from the white slide text.
        ctx.drawImage(image, 20, 20, 1, 1, 0, 0, 1, 1)
        image.close()
        return { width, height, rgb: [...ctx.getImageData(0, 0, 1, 1).data].slice(0, 3) }
      }, p.jpeg)
      assert.deepEqual([width, height], [800, 450], 'Expected only the video surface')
      assert(rgb[0] < 100, 'Captured red decoy or surrounding UI: ' + rgb)
      if (rgb[channel] <= 140) return false
      await verifySelection()
      console.log('Background presentation RGB', rgb)
      return true
    }, 22000)
  }
  await checkSlide(2)
  await page.evaluate(() => window.changeSlide())
  await checkSlide(1)
  await page.evaluate(() => { document.querySelector('#status').textContent = 'You are presenting' })
  const suppressed = await until('local presentation suppression', p => p && !p.presenting)
  assert.equal(suppressed.jpeg, undefined)
  await verifySelection()

  await worker.evaluate(id => chrome.tabs.update(id, { active: true }), sourceId)
  await page.reload()
  await until('teardown after reload', p => !p)
  await expectQuiet(5000)
  approve()
  await until('a fresh approval after reload', p => Boolean(p))
  await page.goto('https://example.test/after')
  await until('navigation cleanup', p => !p)
  console.log('PASS: background slides, local suppression, one link per approval and cleanup')
}

run().catch(error => { console.error(error); process.exitCode = 1 }).finally(async () => {
  clearInterval(renewal)
  await browser?.close()
  fs.rmSync(home, { recursive: true, force: true, maxRetries: 3 })
})
