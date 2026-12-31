import { test } from 'node:test'
import assert from 'node:assert/strict'
import { stripTypeScriptTypes } from 'node:module'
import { readFileSync } from 'node:fs'

function code(file) {
  return readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
}

function moduleUrl(source) {
  return 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(source)).toString('base64')
}

// The recorder lifecycle runs unchanged, with fake device handles and permissions.
const protocol = moduleUrl(code('core/Protocol'))

async function playbackKit(missing = '') {
  const viewer = code('pages/Viewer').split('  build()')[0]
    .replace(/^import .*$/gm, '')
    .replace('struct Recording', 'export class Recording')
    .replace(/@[A-Z][a-zA-Z]*(?:\('[^']+'\))?\s*/g, '')
  return import(moduleUrl([
    'export const media = {}, storage = new Map(), audio = {InterruptHint: {}}',
    'const canIUse = name => name !== ' + JSON.stringify(missing),
    'export const api = { calls: 0, async get() { this.calls++ } }',
    'const AppStorage = {get:key=>storage.get(key),setOrCreate:(key,value)=>storage.set(key,value)}',
    code('core/AudioPlayer').replace(/^import .*$/gm, '')
      .replace("import('@ohos.multimedia.media')", 'Promise.resolve({default: media})')
      .replace("import('@ohos.multimedia.audio')", 'Promise.resolve({default: audio})'),
    'import {mediaUrl} from "' + protocol + '"',
    viewer + '}',
  ].join('\n')))
}

test('missing player capabilities and native creation errors fail locally in both playback entries', async () => {
  for (const missing of ['Media.Core', 'Media.AVPlayer', 'throws', 'rejects']) {
    const kit = await playbackKit('SystemCapability.Multimedia.' + missing)
    let attempts = 0
    kit.media.createAVPlayer = () => {
      attempts++
      if (missing === 'throws') throw new Error('unavailable')
      return Promise.reject(new Error('no memory'))
    }
    await kit.audioPlayer.toggle('one', 'https://m.aimo.plus/sample.m4a')
    const recording = new kit.Recording()
    let refreshed = false
    recording.onErrorRefresh = () => { refreshed = true }
    await recording.prepare()
    assert.equal(attempts, missing.startsWith('Media.') ? 0 : 2)
    assert.equal(kit.storage.get('audio.state'), 'error')
    assert.equal(recording.state, 'error')
    assert.equal(kit.api.calls, 0)
    assert.equal(refreshed, false)
  }
})

test('an interruption still pauses playback without the AudioKit hint enum', async () => {
  for (const missing of ['Audio.Core', 'Audio.Renderer']) {
    const kit = await playbackKit('SystemCapability.Multimedia.' + missing)
    const events = {}
    let paused = 0
    const player = {
      state: 'idle',
      on(name, callback) { events[name] = callback },
      async pause() { paused++ }
    }
    kit.media.createAVPlayer = async () => player
    await kit.audioPlayer.toggle('one', 'https://m.aimo.plus/sample.m4a')
    player.state = 'playing'
    events.stateChange('playing')
    events.audioInterrupt({ hintType: 2 })
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(kit.storage.get('audio.state'), 'paused')
    assert.equal(paused, 1)
  }
})

test('background revokes pending playback in both the timeline and recording viewer until explicit user action', async () => {
  const kit = await playbackKit()
  const url = 'https://m.aimo.plus/sample.m4a'
  const tick = () => new Promise(resolve => setImmediate(resolve))
  const events = {}
  const ops = []
  const player = {
    state:'idle', duration:1000,
    on: (name, fn) => { events[name] = fn },
    async prepare() { ops.push('prepare') },
    async play() { ops.push('play') },
    async pause() { ops.push('pause') },
    async release() { ops.push('release') },
  }
  const change = state => { player.state = state; events.stateChange(state) }
  kit.media.createAVPlayer = async () => player
  await kit.audioPlayer.toggle('one', url)
  change('initialized')
  await tick()
  kit.storage.set('appInBackground', true)
  kit.audioPlayer.pause()
  change('prepared')
  await tick()
  await kit.audioPlayer.toggle('two', url)
  assert.deepEqual(ops, ['prepare','release'])
  assert.equal(kit.storage.get('audio.state'), 'idle')
  kit.storage.set('appInBackground', false)
  ops.length = 0
  const recording = new kit.Recording()
  recording.url = url
  await recording.prepare()
  change('initialized')
  recording.inBackground = true
  recording.onAppBackground()
  change('prepared')
  recording.toggle()
  recording.inBackground = false
  await tick()
  assert.deepEqual(ops, ['prepare'])
  recording.toggle()
  assert.deepEqual(ops, ['prepare','play'])
  // Even if a play request is in progress, a late playing callback must pause it.
  recording.onAppBackground()
  change('playing')
  recording.aboutToDisappear()
  change('prepared')
  assert.deepEqual(ops, ['prepare','play','pause','release'])
})

const locationData = moduleUrl(code('editor/LocationData'))
const data = moduleUrl(code('editor/EditorData')
  .replace("'../core/Protocol'", "'" + protocol + "'")
  .replace("'./LocationData'", "'" + locationData + "'"))
const kitBindings = 'const canIUse = name => globalThis.canIUse?.(name) ?? true;\n' +
  'export const abilityAccessCtrl = {}, media = {}, fileIo = {}, picker = {}, fileUri = {}, camera = {}, cameraPicker = {}, photoAccessHelper = {};\n'
const { VoiceCapture, discardRecording, pickFiles, abilityAccessCtrl, media, fileIo, picker, fileUri } = await import(moduleUrl(
  kitBindings + code('editor/EditorMedia')
    .replace("import('@ohos.multimedia.media')", 'Promise.resolve({default: media})')
    .replace(/^import .* from '@kit\..*$/gm, '')
    .replace("import { storagePath } from './ImportFiles';", "const storagePath=(dir,name)=>dir+'/'+name;")
    .replace("'./EditorData'", "'" + data + "'")
))

function setup(granted = true) {
  const events = []
  const callbacks = {}
  abilityAccessCtrl.createAtManager = () => ({
    requestPermissionsFromUser: async (context, permissions) => {
      events.push('permission')
      assert.deepEqual(permissions, ['ohos.permission.MICROPHONE'])
      return { authResults: [granted ? 0 : -1] }
    },
  })
  const recorder = {
    state: 'idle',
    on(name, fn) { callbacks[name] = fn },
    prepare(config, ready) {
      assert.equal(config.profile.fileFormat, 'm4a')
      assert.equal(config.profile.audioCodec, 'aac')
      assert.equal(config.url, 'fd://8')
      events.push('prepare')
      ready()
    },
    async start() { events.push('start'); this.state = 'started' },
    async stop() {
      events.push('stop')
      this.state = 'stopped'
      callbacks.stateChange('stopped')
    },
    async release() { events.push('release') },
  }
  Object.assign(media, {
    AudioSourceType: { AUDIO_SOURCE_TYPE_MIC: 1 },
    CodecMimeType: { AUDIO_AAC: 'aac' },
    ContainerFormatType: { CFT_MPEG_4A: 'm4a' },
    createAVRecorder: async () => recorder,
  })
  Object.assign(fileIo, {
    OpenMode: { CREATE: 1, READ_WRITE: 2 },
    async open(path) { assert.match(path, /^\/files\/voice-\d+\.m4a$/); events.push('open'); return { fd: 8 } },
    async close(handle) { assert.equal(handle.fd, 8); events.push('close') },
    async unlink(path) { assert.match(path, /^\/files\//); events.push('unlink') },
  })
  return { recorder, events, callbacks }
}

const context = { filesDir: '/files' }
const active = () => true
const noop = () => {}

test('permission denial and loss of focus cannot open a microphone', async () => {
  const denied = setup(false)
  await assert.rejects(new VoiceCapture().start(context, active, noop), /权限/)
  assert.deepEqual(denied.events, ['permission'])
  const hidden = setup()
  await assert.rejects(new VoiceCapture().start(context, () => false, noop), /取消/)
  assert.deepEqual(hidden.events, ['permission'])
})

test('racing stop and background teardown release exactly once and keep the clip', async () => {
  const { events } = setup()
  const capture = new VoiceCapture()
  await capture.start(context, active, () => events.push('unexpected interruption'))
  const [clip, again] = await Promise.all([capture.finish(true), capture.finish(false)])
  assert.equal(again, undefined)
  assert.equal(clip.mime, 'audio/mp4')
  assert.deepEqual(events, ['permission', 'open', 'prepare', 'start', 'stop', 'release', 'close'])
  await discardRecording({ owned: false, uri: 'file://media/Photo/1' })
  assert.equal(events.at(-1), 'close')
  await discardRecording(clip)
  assert.equal(events.at(-1), 'unlink')
})

test('microphone interruption saves a paused clip and disposes the recorder', async () => {
  const { events, callbacks, recorder } = setup()
  const capture = new VoiceCapture()
  let stopping
  await capture.start(context, active, () => { stopping = capture.finish(true) })
  recorder.state = 'paused'
  callbacks.stateChange('paused')
  assert.ok(await stopping)
  assert.deepEqual(events.slice(-3), ['stop', 'release', 'close'])
})

test('failed microphone initialization releases the handle and deletes only own recording', async () => {
  const { events, recorder } = setup()
  recorder.prepare = (_, ready) => ready(new Error('prepare failed'))
  await assert.rejects(new VoiceCapture().start(context, active, noop), /录音未能启动/)
  assert.deepEqual(events, ['permission', 'open', 'release', 'close', 'unlink'])
})

test('late microphone preparation after cancellation never starts recording', async () => {
  const { events, recorder } = setup()
  let ready
  let visible = true
  recorder.prepare = (_, done) => { ready = done }
  const capture = new VoiceCapture()
  const starting = capture.start(context, () => visible, noop)
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(events, ['permission', 'open'])
  visible = false
  ready()
  await assert.rejects(starting, /已取消录音/)
  assert.deepEqual(events, ['permission', 'open', 'release', 'close', 'unlink'])
  assert.equal(await capture.finish(true), undefined)
})

test('unsupported devices never ask for microphone access or open files', async () => {
  const prevCanIUse = globalThis.canIUse
  try {
    for (const missing of ['Core', 'AVRecorder']) {
      const { events } = setup()
      globalThis.canIUse = (cap) => cap !== 'SystemCapability.Multimedia.Media.' + missing
      await assert.rejects(new VoiceCapture().start(context, active, noop), /不支持录音/)
      assert.deepEqual(events, [])
    }
  } finally {
    if (prevCanIUse === undefined) delete globalThis.canIUse
    else globalThis.canIUse = prevCanIUse
  }
})

let importInstance = 0
async function loadImportFiles(compressImpl) {
  const id = ++importInstance
  const imageUtil = moduleUrl(`
    // instance ${id}
    export const calls = [];
    export let impl = async (path, name, mime) => ({ path, name, mime, changed: false });
    export function setImpl(fn) { impl = fn; }
    export async function compressPhoto(sourcePath, name, mime, targetDir) {
      calls.push({ sourcePath, name, mime, targetDir });
      return impl(sourcePath, name, mime, targetDir);
    }
  `)
  const kitStub = [
    `// instance ${id}`,
    'export const fsEvents = [];',
    'export const fs = {',
    '  OpenMode: { READ_ONLY: 0 },',
    '  openSync(uri) { fsEvents.push(["openSync", uri]); return { fd: 7 }; },',
    '  statSync() { return { isFile: () => true }; },',
    '  async copyFile(fd, dest) { fsEvents.push(["copyFile", fd, dest]); },',
    '  closeSync(file) { fsEvents.push(["closeSync", file.fd]); },',
    '  unlinkSync(path) { fsEvents.push(["unlinkSync", path]); },',
    '};',
    'export const fileUri = { FileUri: class { constructor(uri) { this.name = uri.split("/").at(-1); } }, getUriFromPath: p => "file://" + p };',
    'export const util = { generateRandomUUID: () => "11111111-1111-1111-1111-111111111111" };',
  ].join('\n')
  const mod = await import(moduleUrl(
    kitStub + '\n' + code('editor/ImportFiles')
      .replace(/^import .* from '@kit\..*$/gm, '')
      .replace("'../core/ImageUtil'", "'" + imageUtil + "'")
      .replace("'./EditorData'", "'" + data + "'")
  ))
  const utilMod = await import(imageUtil)
  if (compressImpl) utilMod.setImpl(compressImpl)
  return { ...mod, compressCalls: utilMod.calls, fsEvents: mod.fsEvents }
}

test('copySelection compresses images, replaces original on change, and falls back gracefully', async () => {
  const compressedPath = '/files/aimo-asset-22222222-2222-2222-2222-222222222222.jpg'
  const changed = await loadImportFiles(async () => ({
    path: compressedPath, name: 'photo.jpg', mime: 'image/jpeg', changed: true,
  }))
  const result = await changed.copySelection('/files', 'file://media/Photo/1.png', 'photo.png', 'image/png')
  assert.equal(changed.compressCalls.length, 1)
  assert.equal(result.uri, compressedPath)
  assert.equal(result.name, 'photo.jpg')
  assert.equal(result.mime, 'image/jpeg')
  assert.equal(result.owned, true)
  assert.ok(changed.fsEvents.some(e => e[0] === 'unlinkSync' && e[1].endsWith('.png')))

  const unchanged = await loadImportFiles(async (path, name, mime) => ({ path, name, mime, changed: false }))
  const kept = await unchanged.copySelection('/files', 'file://media/Photo/2.jpg', 'small.jpg', 'image/jpeg')
  assert.equal(kept.uri, '/files/aimo-asset-11111111-1111-1111-1111-111111111111.jpg')
  assert.equal(unchanged.fsEvents.some(e => e[0] === 'unlinkSync'), false)

  const fallback = await loadImportFiles(async () => { throw new Error('codec unavailable') })
  const raw = await fallback.copySelection('/files', 'file://media/Photo/3.jpg', 'raw.jpg', 'image/jpeg')
  assert.equal(raw.uri, '/files/aimo-asset-11111111-1111-1111-1111-111111111111.jpg')
  assert.equal(fallback.fsEvents.some(e => e[0] === 'unlinkSync'), false)

  const nonImage = await loadImportFiles(async () => { throw new Error('should not compress non-image') })
  const pdf = await nonImage.copySelection('/files', 'file://docs/a.pdf', 'a.pdf', 'application/pdf')
  assert.equal(nonImage.compressCalls.length, 0)
  assert.equal(pdf.mime, 'application/pdf')
})

test('pickFiles handles ocr-pdf via DocumentViewPicker with single .pdf filter', async () => {
  const selectCalls = []
  picker.DocumentViewPicker = class {
    constructor(ctx) { this.ctx = ctx }
    async select(options) {
      selectCalls.push({ ctx: this.ctx, options })
      return ['file://docs/notes/paper.pdf']
    }
  }
  fileUri.FileUri = class {
    constructor(uri) { this.name = uri.split('/').at(-1) }
  }

  const picked = await pickFiles(context, 'ocr-pdf', 9)
  assert.equal(selectCalls.length, 1)
  assert.equal(selectCalls[0].ctx, context)
  assert.deepEqual(selectCalls[0].options, { maxSelectNumber: 1, fileSuffixFilters: ['.pdf'] })
  assert.equal(picked.length, 1)
  assert.equal(picked[0].name, 'paper.pdf')
  assert.equal(picked[0].mime, 'application/pdf')

  // Fallback name keeps .pdf MIME even if FileUri throws.
  fileUri.FileUri = class { constructor() { throw new Error('no metadata') } }
  const fallback = await pickFiles(context, 'ocr-pdf', 9)
  assert.equal(fallback.length, 1)
  assert.match(fallback[0].name, /^document-\d+\.pdf$/)
  assert.equal(fallback[0].mime, 'application/pdf')
})
