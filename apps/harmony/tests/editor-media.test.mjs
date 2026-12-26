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
const data = moduleUrl(code('editor/EditorData').replace("'../core/Protocol'", "'" + protocol + "'"))
const kitBindings = 'export const abilityAccessCtrl = {}, media = {}, fileIo = {};\n'
const { VoiceCapture, discardRecording, abilityAccessCtrl, media, fileIo } = await import(moduleUrl(
  kitBindings + code('editor/EditorMedia')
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
    async prepare(config) {
      assert.equal(config.profile.fileFormat, 'm4a')
      assert.equal(config.profile.audioCodec, 'aac')
      assert.equal(config.url, 'fd://8')
      events.push('prepare')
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
  recorder.prepare = async () => { throw new Error('prepare failed') }
  await assert.rejects(new VoiceCapture().start(context, active, noop), /录音未能启动/)
  assert.deepEqual(events, ['permission', 'open', 'release', 'close', 'unlink'])
})
