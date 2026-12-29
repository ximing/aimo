import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

const src = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '')
function load(text) {
  const js = stripTypeScriptTypes(text)
  return import('data:text/javascript;base64,' + Buffer.from(js).toString('base64') + '#' + crypto.randomUUID())
}

async function fixture() {
  const code = src('discover/Practice').split('  @Builder')[0]
    .replace('@Component', '').replace(/@State /g, '').replace('export struct Practice', 'export class Practice') + '}'
  const mod = await load(src('core/Cache') + '\n' + code +
    '\nexport const api = {}; const audioPlayer = { pause(){} }; class Scroller { scrollEdge(){} }; const Edge = { Top: 0 }')
  const { Practice, memCache, api } = mod
  const cards = ['q1','q2'].map(cardId => ({cardId, memoId: 'm'+cardId, nextReviewAt: '2026-12-29T00:00:00.000Z'}))
  const detail = '问题是什么？\n' + '原文'.repeat(160)
  memCache.setOwner('one')
  api.get = async path => path.endsWith('/due') ? {cards,totalDue:2} :
    {uid:'one',memoId:path.split('/').at(-1),content:detail}
  const view = new Practice()
  view.uid = 'one'
  view.session = memCache.epoch()
  await view.load(true)
  return { ...mod, view, cards, detail }
}

test('full answer is fetched separately, front does not reveal it; skip changes no schedule', async () => {
  const {view, recallPrompt, detail, api} = await fixture()
  let posted = false
  api.post = async () => { posted = true }
  assert.equal(view.note.content, detail)
  assert.equal(recallPrompt(view.note), '问题是什么？')
  assert.match(recallPrompt({content:''}), /附件/)
  await view.grade('remembered')
  assert.equal(view.index, 0)
  await view.grade('skip')
  assert.equal(view.index, 1)
  assert.equal(view.done, 0)
  assert.equal(view.revealed, false)
  assert.equal(posted, false)
})

for (const quality of ['remembered','mastered','fuzzy','forgot']) {
  test('single guarded review for ' + quality + ' despite repeated taps', async () => {
    const {view, api, cards, memCache} = await fixture()
    const calls = []
    memCache.set('reviews.list', [], 60000)
    api.post = async (path, body) => {
      calls.push([path, body])
      return {card: cards[0]}
    }
    view.flip()
    await Promise.all([view.grade(quality),view.grade(quality)])
    assert.deepEqual(calls, [['/spaced-repetition/cards/q1/review', {quality, expectedNextReviewAt:cards[0].nextReviewAt}]])
    assert.equal(view.note.memoId, 'mq2')
    assert.equal(view.done, 1)
    assert.equal(view.revealed, false)
    assert.equal(memCache.get('reviews.list'), undefined)
  })
}

test('lost acknowledgement requires new due list, not an automatic retry', async () => {
  const {view, api} = await fixture()
  let posts = 0
  api.post = async () => { posts++; throw new Error('lost response') }
  view.flip()
  await view.grade('forgot')
  await view.grade('forgot')
  assert.equal(posts,1)
  assert.equal(view.done,0)
  assert.match(view.failure,/未确认/)
  api.get = async () => ({cards:[],totalDue:0})
  await view.load(true)
  assert.equal(view.note, undefined)
  assert.equal(view.failure, '')
})

test('late review replies cannot advance the next account', async () => {
  const {view, api, cards, memCache} = await fixture()
  api.post = async () => { memCache.setOwner('two'); return {card:cards[0]} }
  view.flip()
  await view.grade('forgot')
  assert.equal(view.done,0)
  assert.equal(view.index,0)
})

async function recorder() {
  const code = src('editor/FlashCapture').replace("import('@ohos.multimedia.audio')", 'Promise.resolve({default:audio})')
  return load(code + `
    export const events = {}, writes = [], operations = []
    const canIUse = () => true
    const requestMicrophone = async () => {}
    const mic = {
      on: (event,cb) => { events[event] = cb }, start: async () => {},
      stop: async () => operations.push('stop'), release: async () => operations.push('release')
    }
    const audio = { AudioSamplingRate:{}, AudioChannel:{}, AudioSampleFormat:{}, AudioEncodingType:{}, SourceType:{},
      createAudioCapturer:async () => mic }
    const speechRecognizer = {createEngine:async () => ({
      setListener: listener => { events.speech = listener },
      startListening: ({sessionId:id}) => { events.id=id; events.speech.onStart(id) },
      writeAudio: (id, frame) => writes.push(frame),
      finish: id => events.speech.onComplete(id),
      shutdown: () => operations.push('shutdown')
    })}
  `)
}

test('flash keeps mono PCM and yields playback-ready WAV even if speech recognition fails', async () => {
  const { FlashCapture, events, writes, operations } = await recorder()
  const take = new FlashCapture()
  await take.start({}, () => true, () => {})
  events.readData(new Uint8Array(12000).fill(9).buffer)
  events.speech.onError(events.id)
  events.readData(new Uint8Array(4000).fill(2).buffer)
  assert.equal(await take.finish(true),'')
  assert.equal(writes.length,18)
  assert.ok(writes.every(frame=>frame.length===640))
  const data = take.samples.wave()
  assert.equal(new TextDecoder().decode(data.slice(0,4)), 'RIFF')
  assert.equal(new DataView(data).getUint32(24,true),16000)
  assert.equal(new DataView(data).getUint32(40,true),16000)
  assert.equal(data.byteLength,16044)
  assert.equal(new Uint8Array(data).at(-1),2)
  assert.deepEqual(operations,['stop','release','shutdown'])
})

test('flash joins final clauses, ignores stale and interim hypotheses, caps at 60s', async () => {
  const {FlashCapture, events, VoiceBuffer} = await recorder()
  const take = new FlashCapture()
  await take.start({}, () => true, () => {})
  events.readData(new ArrayBuffer(16000))
  const result = events.speech.onResult
  result('stale',{result:'其他账号',isFinal:true})
  result(events.id,{result:'部',isFinal:false})
  result(events.id,{result:'部分结果',isFinal:true})
  result(events.id,{result:'下一句',isFinal:true})
  assert.equal(await take.finish(true),'部分结果\n下一句')
  const samples = new VoiceBuffer()
  samples.append(new ArrayBuffer(32000*62))
  assert.equal(samples.wave().byteLength,32000*60+44)
})

test('short recording is rejected only after releasing the microphone',async () => {
  const {FlashCapture, events, operations} = await recorder()
  const take = new FlashCapture()
  await take.start({}, () => true, () => {})
  events.readData(new ArrayBuffer(200))
  await assert.rejects(take.finish(true),/太短/)
  assert.deepEqual(operations,['stop','release','shutdown'])
})
