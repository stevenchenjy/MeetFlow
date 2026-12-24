import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { runInNewContext } from 'node:vm'
import { roomFromURL, probeMeet, validFrame } from '../extension/meet.mjs'

const room = 'abc-defg-hij'
const url = 'https://meet.google.com/' + room
const leave = {button:true,label:'Leave call (⌘ + W)'}
const remote = {label:'Taylor is presenting'}

function probe(items, opts={}) {
  const window = {}
  window.top = opts.frame ? {} : window
  const document = {
    pictureInPictureElement: opts.pip ? {} : null,
    querySelectorAll: () => items.map(item=>({
      closest: () => item.chat ? {} : null,
      matches: selector=>selector.startsWith('button') && item.button,
      getAttribute: key=> key === 'aria-label' ? item.label : null,
      getClientRects: ()=>item.hidden ? [] : [{}]
    }))
  }
  const env = {window, document, location:new URL(opts.url || url),
    getComputedStyle: () => ({visibility:'visible',opacity:1})}
  return runInNewContext('(' + probeMeet.toString() + ')("' + room + '")',env)
}

test('Only canonical Meet rooms in HTTPS qualify',()=>{
  for (const s of [url, url+'/',url+'?authuser=1#test']) assert.equal(roomFromURL(s),room)
  for (const s of [null,42,undefined,'file:///a','https://meet.google.com/',
    'http://meet.google.com/'+room,'https://meet.google.com.evil.test/'+room,
    'https://foo@meet.google.com/'+room,'https://meet.google.com:8443/'+room,
    'blob:'+url, url+'/second',url+'a']) assert.equal(roomFromURL(s),null)
})

test('Requires the same top-level call, visible controls and a remote presenter',()=>{
  const items=[leave,remote]
  assert.equal(probe(items).presenting,true)
  assert.equal(probe(items,{frame:true}),null)
  assert.equal(probe(items,{url:url.replace('abc','xyz')}),null)
  assert.equal(probe(items,{url:'https://example.test/'+room}),null)
  assert.equal(probe(items,{pip:true}).presenting,false)
  assert.equal(probe([remote]).inCall,false)
  assert.equal(probe([{...leave,hidden:true},remote]).inCall,false)
  assert.equal(probe([{...leave,button:false},remote]).inCall,false)
  assert.equal(probe([leave,{label:'李明正在共享屏幕'}]).presenting,true)
  assert.equal(probe([leave,{label:'Alex P. (Guest) is sharing their screen'}]).presenting,true)
})

test('Own screen, chat, hidden banner and ambiguous controls fail closed',()=>{
  for (const label of ['You are presenting','Stop presenting','You’re sharing your screen',
    '停止共享','Stop sharing screen (⌘)']) {
    assert.equal(probe([leave,remote,{label}]).presenting,false,label)
  }
  for (const bad of [{...remote,chat:true},{...remote,hidden:true},{label:'Present now'},
      {label:'Who is presenting?'},{label:'Robin said Casey is presenting'},
      {label:'Nobody is presenting'},{label:'Taylor is not presenting'}]) {
    assert.equal(probe([leave,bad]).presenting,false,bad.label)
  }
})

test('Malformed frames and oversized payloads stay out of native messaging',()=>{
  assert(validFrame({ok:true}))
  assert(validFrame({ok:true,jpeg:'/9j/2Q=='}))
  for (const jpeg of [null,12,{},'oops','/9j/\n','/9j/'+ 'A'.repeat(600000)]) {
    assert.equal(validFrame({ok:true,jpeg}),false)
  }
  assert.equal(validFrame({ok:false}),false)
})

test('Automatic checks run only in the main Google Meet document, never in incognito',()=>{
  const manifest=JSON.parse(readFileSync(new URL('../extension/manifest.json',import.meta.url)))
  assert.equal(manifest.manifest_version,3)
  assert.deepEqual(manifest.permissions.sort(),['activeTab','nativeMessaging','offscreen','scripting','storage','tabCapture'])
  assert.deepEqual(manifest.host_permissions,['https://meet.google.com/*'])
  assert.equal(manifest.incognito,'not_allowed')
  assert.deepEqual(manifest.content_scripts,[{matches:manifest.host_permissions,js:['watch.js'],
    run_at:'document_idle',all_frames:false,world:'ISOLATED'}])
  assert.equal(manifest.externally_connectable,undefined)
})
