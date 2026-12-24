// Optional, isolated integration test. Playwright + Chrome for Testing, macOS.
// Real offscreen video and native messaging. Network requests are intercepted.
// The simulated Mac writes a short-lived grant inside a throwaway home directory.
const { chromium } = require('playwright')
const fs = require('node:fs')
const { execFileSync } = require('node:child_process')
const { join, resolve } = require('node:path')
const { tmpdir } = require('node:os')
const { randomUUID, createHash } = require('node:crypto')
const assert = require('node:assert/strict')
const extension = resolve(__dirname, '../extension')
const key = require(join(extension, 'manifest.json')).key
const id = [...createHash('sha256').update(Buffer.from(key, 'base64')).digest('hex').slice(0,32)]
  .map(n=>'abcdefghijklmnop'[parseInt(n,16)]).join('')
const pause = ms => new Promise(r => setTimeout(r, ms))
const room = 'abc-defg-hij'
const session = randomUUID()
const home = fs.mkdtempSync(join(tmpdir(),'meetflow-browser-'))
const env = { ...process.env, HOME:home, CFFIXED_USER_HOME:home }
const profile = join(home, 'Chrome')
const bridge = join(home, '.config/meetflow/chrome-bridge')
const active = join(bridge, 'active.json')
const latest = join(bridge, 'latest.json')
function grant() {
  fs.writeFileSync(active+'.tmp', JSON.stringify({version:1,session,room,expires:Date.now()/1000+8,pace:'regular'}),{mode:0o600})
  fs.renameSync(active+'.tmp',active)
}
const fixture = `<!doctype html><body style="background:rgb(8,68,208);color:white;font:48px system-ui">
  <button aria-label="Leave call">Leave</button>
  <div role="status">Robin is presenting</div>
  <h1>Blue roadmap</h1><p>February 2027 · 500 new clients</p></body>`
let context, renew
async function run() {
  execFileSync('python3', [resolve(__dirname,'../native/install.py')], { env })
  const name='local.meetflow.slides.json'
  const appSupport=join(home,'Library/Application Support')
  const host=join(appSupport,'Google/Chrome/NativeMessagingHosts',name)
  for (const dir of [profile, join(appSupport,'Google/Chrome for Testing'),join(appSupport,'Chromium')]) {
    fs.mkdirSync(join(dir,'NativeMessagingHosts'),{recursive:true})
    fs.copyFileSync(host,join(dir,'NativeMessagingHosts',name))
  }
  fs.mkdirSync(bridge,{mode:0o700})
  context = await chromium.launchPersistentContext(profile,{
    env, executablePath: process.env.MEETFLOW_TEST_CHROME || chromium.executablePath(),
    headless: true, channel:'chromium', viewport:{width:1100,height:700},
    args:['--enable-unsafe-extension-debugging','--disable-background-networking',
      '--disable-extensions-except='+extension,'--load-extension='+extension]
  })
  await context.route('**/*',route => route.fulfill({ contentType:'text/html',
    body:route.request().url()==='https://meet.google.com/'+room ?
      fixture : '<body style="background:rgb(245,5,15);font:48px system-ui">Red decoy page</body>' }))
  const page=context.pages()[0]
  const worker=context.serviceWorkers()[0] || await context.waitForEvent('serviceworker',{timeout:8000})
  assert(worker.url().startsWith('chrome-extension://'+id+'/'))
  const browserSession = await context.browser().newBrowserCDPSession()
  const trigger = () => browserSession.send('Extensions.triggerAction',{id,targetId})
  const badge = () => worker.evaluate(async()=>[await chrome.action.getBadgeText({}), await chrome.action.getTitle({})])
  await page.goto('https://meet.google.com/'+room)
  await page.bringToFront()
  await pause(700)
  const {targetInfos}=await browserSession.send('Target.getTargets',{filter:[{type:'tab'}]})
  console.log('Targets',targetInfos.map(t=>[t.type,t.url]))
  const {targetId}=targetInfos.find(t=>t.url.includes(room)) || targetInfos[0]
  console.log('Loaded extension',id,'in isolated Chromium')
  await trigger()
  for(let i=0;i<24 && (await badge())[0]!=='APP';i++) await pause(250)
  await pause(300)
  const initial=await badge()
  console.log('No grant',initial)
  assert.equal(initial[0],'APP')
  assert.equal(await worker.evaluate(()=>chrome.offscreen.hasDocument()),false)
  grant()
  renew=setInterval(grant,1800)
  // The banner identifies a remote share but this fixture has no video.
  // Automatic linking must offer full-tab capture only on a fresh click.
  for(let i=0;i<60 && (await badge())[0]!=='TAB';i++) await pause(250)
  assert.equal((await badge())[0],'TAB')
  assert.equal(await worker.evaluate(()=>chrome.offscreen.hasDocument()),false)
  assert.equal(JSON.parse(fs.readFileSync(latest)).jpeg, undefined)
  await trigger()
  for(let i=0;i<42 && !['SCAN','LIVE'].includes((await badge())[0]);i++) await pause(250)
  console.log('Linked through manual fallback',await badge())
  assert.equal(await worker.evaluate(()=>chrome.offscreen.hasDocument()),true)
  assert(fs.existsSync(latest),'No native pulse')
  const sourceId=await worker.evaluate(async()=>(await chrome.tabs.query({active:true})).find(t=>t.url?.includes('meet.google.com')).id)
  const decoy=await context.newPage()
  await decoy.goto('https://example.test/')
  await decoy.bringToFront()
  const tabs=await worker.evaluate(async sourceId=>{
    const source=await chrome.tabs.get(sourceId)
    const all=await chrome.tabs.query({})
    const other=all.find(t=>t.id!==sourceId)
    if (!other) throw Error('Missing second tab')
    if (other.windowId!==source.windowId) await chrome.tabs.move(other.id,{windowId:source.windowId,index:-1})
    await chrome.tabs.update(other.id,{active:true})
    return [source.id,other.id]
  },sourceId)
  await pause(700)
  const verifyDecoy = async () => {
    const [original,other] = await worker.evaluate(async ids=>Promise.all(ids.map(id=>chrome.tabs.get(id))),tabs)
    assert.equal(original.active,false)
    assert.equal(original.windowId,other.windowId)
    assert.equal(other.active,true)
    assert.equal(await decoy.evaluate(()=>document.body.textContent.trim()),'Red decoy page')
  }
  await verifyDecoy()
  console.log('Decoy selected in same window. Captured tab visibility:',await page.evaluate(()=>document.visibilityState))
  async function waitForSlide(channel) {
    const limit=Date.now()+18000
    while(Date.now()<limit) {
      await pause(650)
      if (!fs.existsSync(latest)) continue
      const packet=JSON.parse(fs.readFileSync(latest))
      assert.equal(packet.session,session)
      assert.equal(packet.room,room)
      if (!packet.jpeg) continue
      const rgb=await decoy.evaluate(async jpg=>{
        const image=await createImageBitmap(await (await fetch('data:image/jpeg;base64,'+jpg)).blob())
        const canvas=new OffscreenCanvas(1,1)
        const ctx=canvas.getContext('2d')
        ctx.drawImage(image,0,0,1,1)
        return [...ctx.getImageData(0,0,1,1).data].slice(0,3)
      },packet.jpeg)
      assert(rgb[0]<100,'Unrelated red page leaked into the session')
      if (rgb[channel]>140) {
        await verifyDecoy()
        console.log('Background Meet frame',rgb,'bytes',Buffer.byteLength(packet.jpeg,'base64'))
        return
      }
    }
    throw Error('Slide did not arrive. Badge '+JSON.stringify(await badge()))
  }
  await waitForSlide(2)
  await page.evaluate(()=>{
    document.body.style.background='rgb(12,198,44)'
    document.querySelector('h1').textContent='Green roadmap'
  })
  await waitForSlide(1)
  await page.evaluate(()=>document.querySelector('[role=status]').textContent='You are presenting')
  for (let i=0; i<20; i++) {
    if (fs.existsSync(latest) && !JSON.parse(fs.readFileSync(latest)).presenting) break
    await pause(250)
  }
  const hidden=JSON.parse(fs.readFileSync(latest))
  assert.equal(hidden.presenting,false)
  assert.equal(hidden.jpeg,undefined)
  await page.goto('https://example.test/other')
  await pause(1300)
  assert(!fs.existsSync(latest))
  assert.equal(await worker.evaluate(()=>chrome.offscreen.hasDocument()),false)
  console.log('PASS: grant, background frames, decoy exclusion, self-share suppression, navigation teardown')
}
run().catch(error=>{console.error(error);process.exitCode=1}).finally(async()=>{
  clearInterval(renew)
  await context?.close()
  fs.rmSync(home,{recursive:true,force:true})
})
