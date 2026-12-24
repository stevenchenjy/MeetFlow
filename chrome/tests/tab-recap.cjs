// macOS only. Runs the actual Chrome extension, native host, Swift bridge and
// Vision selector on two fictional slides. No connection to real Meet rooms.
// node chrome/tests/tab-recap.cjs
// node chrome/tests/tab-recap.cjs --with-codex /path/to/MeetFlow.app [fictional-source.m4a]
// The optional mode sends only the fictional meeting to the app's Codex CLI.
// With a bundled VAD model, the audio case also tests long quiet sections.
// Requires the same Playwright and Chrome for Testing setup as chromium.cjs.
const { launchFixture, switchAway } = require('./automatic-fixture.cjs')
const fs = require('node:fs')
const { join, resolve } = require('node:path')
const { tmpdir, homedir } = require('node:os')
const { createHash } = require('node:crypto')
const { execFileSync, spawn } = require('node:child_process')
const { createInterface } = require('node:readline')
const assert = require('node:assert/strict')
const pause = ms => new Promise(resolve => setTimeout(resolve,ms))
const sha = data => createHash('sha256').update(data).digest('hex')
const root = resolve(__dirname, '../..')
const home = fs.realpathSync(fs.mkdtempSync(join(tmpdir(), 'meetflow-tabcheck-')))
const env = { ...process.env, HOME:home, CFFIXED_USER_HOME:home, MEETFLOW_DATA_HOME:home }
const latest = join(home,'.config/meetflow/chrome-bridge/latest.json')
const [mode,app,source] = process.argv.slice(2)
const leading = source && app && fs.existsSync(resolve(app,
  'Contents/Resources/Models/ggml-silero-v6.2.0.bin')) ? 46 : 0
process.umask(0o077)

function build() {
  const dir=join(root,'Sources/amanu/MeetFlow')
  const binary=join(home,'probe')
  execFileSync('swiftc',['-parse-as-library','-o',binary,join(__dirname,'TabRecapProbe.swift'),
    ...['MeetTabBridge','AutomaticScenes','SceneSampler'].map(name=>join(dir,name+'.swift'))],
    {timeout:90000,stdio:'inherit'})
  return binary
}

async function capture() {
  const binary = build()
  let browser,probe
  try {
    browser = await launchFixture(home, env)
    probe=spawn(binary,[],{cwd:home,env,stdio:['pipe','pipe','inherit'],timeout:160000})
    const input=createInterface({input:probe.stdout})[Symbol.asyncIterator]()
    const read=async()=> {
      const item=await input.next()
      assert(!item.done,'Native probe ended unexpectedly')
      return item.value
    }
    assert.equal(await read(),'ready')
    for(let i=0;i<50 && !fs.existsSync(latest);i++) await pause(250)
    assert(fs.existsSync(latest),'Missing native heartbeat')
    const { verifySelection } = await switchAway(browser)
    let previous
    async function takePair() {
      const deadline=Date.now()+26000
      let accepted=0
      while(Date.now()<deadline && accepted<2) {
        await pause(400)
        if (!fs.existsSync(latest)) continue
        const packet=JSON.parse(fs.readFileSync(latest))
        if (!packet.jpeg || packet.jpeg===previous) continue
        await verifySelection()
        probe.stdin.write('sample\n')
        if (await read()==='accepted') {
          accepted++
          if (accepted===2) previous=packet.jpeg
        }
      }
      assert.equal(accepted,2,'Missing two independent native pulses')
      console.log('Swift accepted a stable pair from the background tab.')
    }
    await takePair()
    await browser.page.evaluate(() => window.changeSlide())
    await takePair()
    await browser.close()
    browser=null
    probe.stdin.end('finish\n')
    assert.equal(await read(),'selected')
    const data=fs.readFileSync(join(home,'selected.json'))
    const frames=JSON.parse(data)
    console.log('Native Vision OCR',frames.map(frame=>frame.text))
    assert.deepEqual(frames.map(frame=>frame.seconds),[3,11])
    assert(frames.every(frame=>frame.automatic && !/decoy/i.test(frame.text)))
    assert(/Osaka/i.test(frames[0].text) && /420/.test(frames[0].text))
    assert(/CEDAR.{0,2}81/i.test(frames[1].text))
    assert(data.length<=4000000)
    if (leading) {
      for (const frame of frames) frame.seconds += leading
      return Buffer.from(JSON.stringify(frames))
    }
    return data
  } finally {
    if (probe && probe.exitCode===null) probe.kill()
    await browser?.close()
  }
}

async function main() {
  assert(!mode || (mode==='--with-codex' && app),'Expected --with-codex and a path to MeetFlow.app')
  const data=await capture()
  if (mode) recap(data)
  console.log('PASS: automatic presenter capture through Swift selection'+(mode?' and Codex recap':''))
}
main().catch(error=>{console.error(error);process.exitCode=1}).finally(()=>{
  fs.rmSync(home,{recursive:true,force:true})
})

function recap(data) {
  const binary=resolve(app,'Contents/MacOS/MeetFlow')
  const config=join(home,'.config/meetflow/config.json')
  const settings={
    auto_record:{enabled:false,ask_to_record:false},
    summary:{enabled:true,auto_scenes:true,language:'English',
      template:fs.readFileSync(join(root,'Resources/MeetFlowRecap.md'),'utf8').trim()}
  }
  fs.writeFileSync(config,JSON.stringify(settings),{flag:'wx'})
  const run=cmd=>execFileSync(binary,cmd,{
    env:{...process.env,MEETFLOW_DATA_HOME:home,CODEX_HOME:process.env.CODEX_HOME||join(homedir(),'.codex')},cwd:home,encoding:'utf8',timeout:140000
  })
  const profile=JSON.parse(run(['workflow']))
  const sessions=join(home,'Recordings/MeetFlow')
  assert.equal(profile.root,sessions)
  assert(profile.auto_scenes && profile.summary_enabled && profile.backend==='codex-cli')
  assert(!profile.auto_record && !profile.ask_to_record)
  const folder=join(sessions,'2026.07.01-1200 Fictional pilot')
  fs.mkdirSync(folder,{recursive:true})
  const metadata={
    title:'Fictional pilot review',trigger:'import',stop_reason:'import',duration_seconds:19,
    started:'2026-07-01T12:00:00Z',ended:'2026-07-01T12:00:19Z',compressed:true,
    meetflow_summary_allowed:true,meetflow_scenes_sha256:sha(data)
  }
  let transcript
  if (source) {
    const audio=fs.readFileSync(source)
    const hash=sha(audio)
    assert.equal(hash,'3716b5fc5ef0201461599d8c92d8161ced70dc435c26504290fb5a72b0a80d3d',
      'Only the prerecorded fictional test fixture is accepted')
    assert(profile.model_present)
    let name='source.m4a'
    let content=audio
    if (leading) {
      // Replicate a long wait before the first spoken word using only the
      // verified fictional recording. Silence must not shift slide references.
      fs.writeFileSync(join(home,name),audio)
      execFileSync('afconvert',['-f','WAVE','-d','LEI16@16000','-c','1',
        join(home,name),join(home,'clip.wav')])
      name='source.wav'
      execFileSync('python3',['-I','-c',`
import sys, wave
with wave.open('clip.wav','rb') as clip, wave.open('source.wav','wb') as out:
    assert clip.getparams()[:3] == (1,2,16000)
    out.setparams(clip.getparams())
    out.writeframes(bytes(32000 * int(sys.argv[1])))
    out.writeframes(clip.readframes(clip.getnframes()))
    out.writeframes(bytes(32000 * 85))
`,String(leading)],{cwd:home})
      content=fs.readFileSync(join(home,name))
      metadata.duration_seconds+=leading+85
      metadata.ended=new Date(Date.parse(metadata.started)+metadata.duration_seconds*1000).toISOString()
    }
    fs.writeFileSync(join(folder,name),content)
    metadata.files={source:name}
    metadata.start_offset_ms={source:0}
    metadata.import={original_filename:name,source_bytes:content.length,sha256:sha(content)}
  } else {
    const turns=[
      [0,'This is a fictional product review. We initially proposed a full release.'],
      [4,'The load test failed.'],
      [6,'So our final decision is to release to only 10% of customers.'],
      [10,'Alex will send the revised load test report by Thursday afternoon.']
    ]
    transcript=JSON.stringify({engine:'whisper',model:'test',created_at:metadata.ended,
      segments:turns.map(([t,text])=>({speaker:'speaker',start_ms:t*1000,end_ms:t*1000+3400,text}))})
    fs.writeFileSync(join(folder,'transcript.json'),transcript)
  }
  const meta=join(folder,'meta.json')
  const sidecar=join(folder,'.meetflow-scenes.json')
  fs.writeFileSync(meta,JSON.stringify(metadata))
  fs.writeFileSync(sidecar,data)
  const result=run(['process',folder])
  if (!fs.existsSync(join(folder,'summary.md'))) {
    console.error(result)
    const log=join(folder,'transcribe.log')
    if (fs.existsSync(log)) console.error(fs.readFileSync(log,'utf8').slice(-750))
    throw Error('No recap was produced for the fictional test session')
  }
  transcript=transcript||fs.readFileSync(join(folder,'transcript.md'),'utf8')
  assert(!/Osaka|420|CEDAR/i.test(transcript))
  if (source) {
    const turns=JSON.parse(fs.readFileSync(join(folder,'transcript.json'))).segments
    const decision=turns.find(turn=>/10\s*(%|percent)/i.test(turn.text))
    assert(decision && decision.start_ms>=leading*1000 && decision.start_ms<(leading+13)*1000)
    assert(/Thursday/i.test(transcript))
  }
  const notes=fs.readFileSync(join(folder,'summary.md'),'utf8')
  console.log(notes)
  assert(/10\s*(%|percent)/i.test(notes) && /Alex/i.test(notes) && /Thursday/i.test(notes))
  assert(/Osaka/i.test(notes) && /420/.test(notes) && /CEDAR.{0,2}81/i.test(notes))
  for (const t of [3,11]) {
    assert(notes.includes('[Screen 00:00:'+String(leading+t).padStart(2,'0')+']'))
  }
  assert(!/decoy/i.test(notes))
  assert(!fs.existsSync(sidecar) && !('meetflow_scenes_sha256' in JSON.parse(fs.readFileSync(meta))))
}
