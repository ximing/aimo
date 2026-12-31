import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

// Load the actual ArkTS data and request modules. Stub only the platform client, avoiding real accounts.
function source(file) {
  return readFileSync(new URL('../entry/src/main/ets/editor/' + file + '.ets', import.meta.url), 'utf8')
}

function moduleUrl(text) {
  return 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(text)).toString('base64')
}

const protocol = moduleUrl(source('../core/Protocol'))
const locationData = moduleUrl(source('LocationData'))
const model = moduleUrl(source('EditorData')
  .replace("'../core/Protocol'", "'" + protocol + "'")
  .replace("'./LocationData'", "'" + locationData + "'"))
const { DraftFile, appendRecognized, flashTags, checkDraft, fileFromPicker, fileRequestId, memoWrite } = await import(model)
const { api, saveDraft, recognizeImage, transcribe } = await import(moduleUrl(source('EditorRequests')
  .replace("import { offline } from '../core/Offline';", 'const offline = {};')
  .replace("import { api } from '../core/Api';", 'export const api = {};')
  .replace("'../core/Protocol'", "'" + protocol + "'")
  .replace("'./LocationData'", "'" + locationData + "'")
  .replaceAll("from './EditorData'", "from '" + model + "'")))

const active = () => true
const draft = () => ({
  content: '  笔记  ', source: '', isPublic: false, categoryId: '', files: [], tags: [], relations: [],
})

test('new mixed tags, references, category and media use the server write contract', () => {
  const voice = new DraftFile('/voice.m4a', 'voice.m4a', 'audio/mp4', 'attachment1')
  const values = { ...draft(), files: [voice], tags: ['已有', '新增'], categoryId: 'c1',
    source: 'https://example.test/a', relations: [{ memoId: 'm1' }] }
  assert.deepEqual(memoWrite(values), {
    content: '笔记', type: 'audio', attachments: ['attachment1'], isPublic: false,
    source: 'https://example.test/a', categoryId: 'c1', tags: ['已有', '新增'], relationIds: ['m1'],
  })
})

test('editing preserves untouched optional fields and clears removed items explicitly', () => {
  const attachment = { attachmentId: 'att', filename: 'a.mp4', type: 'video/mp4', url: 'https://example.test/v' }
  const original = { memoId: 'm', categoryId: 'c1', source: 'https://example.test/', attachments: [attachment],
    tags: [{ name: '原标签' }], relations: [{ memoId: 'ref' }] }
  const unchanged = { ...draft(), source: original.source, categoryId: original.categoryId,
    files: [DraftFile.existing(attachment)], tags: ['原标签'], relations: original.relations }
  assert.deepEqual(memoWrite(unchanged, original), { content: '笔记' })
  assert.deepEqual(memoWrite(draft(), original), {
    content: '笔记', type: 'text', attachments: [], tags: [],
    relationIds: [], source: '', categoryId: null,
  })
})

test('new notes ignore stale public flags and edits leave Web visibility untouched', () => {
  const old = { ...draft(), isPublic: true }
  assert.equal(memoWrite(old).isPublic, false)
  for (const isPublic of [false, true, undefined]) {
    const original = { memoId: 'existing', isPublic }
    assert.equal(Object.hasOwn(memoWrite(old, original), 'isPublic'), false)
    assert.equal(Object.hasOwn(memoWrite(draft(), original), 'isPublic'), false)
  }
})

test('Harmony can receive shared files without publishing or sending notes', () => {
  const screens = ['Metadata', 'Editor', '../pages/Workspace', '../pages/Detail', '../components/MemoCard']
    .map(source).join('\n')
  assert.doesNotMatch(screens, /分享正文|设为公开|设为私密|公开笔记|ShareController|action\('visibility'\)|VisibilityRequest/)
  assert.match(source('Metadata'), /if \(this\.isPublic\)/)
  assert.match(source('../incoming/Inbox'), /systemShare\.getSharedData/)
})

test('invalid input and missing attachment IDs cannot be submitted', () => {
  assert.throws(() => checkDraft({ ...draft(), content: '   ' }), /内容/)
  assert.throws(() => checkDraft({ ...draft(), source: 'javascript:void(0)' }), /来源/)
  assert.doesNotThrow(() => checkDraft({ ...draft(), files: Array(10).fill({}) }))
  assert.throws(() => memoWrite({ ...draft(), files: [new DraftFile('/p', 'p', 'image/jpeg')] }), /上传/)
  assert.equal(fileFromPicker('file://a', 'A.HEIC', '').mime, 'image/heic')
  assert.equal(fileFromPicker('file://b', 'B.MP4', '').mime, 'video/mp4')
  assert.equal(fileFromPicker('file://c', 'file.unknown', '').mime, 'application/octet-stream')
  assert.equal(fileFromPicker('file://d', 'a\r\n"b.jpg', '').name, 'a___b.jpg')
})

test('failed memo write reuses the existing uploaded file, including edits', async () => {
  const file = fileFromPicker('file://image', 'a.jpg', '')
  const values = { ...draft(), files: [file], source: 'https://example.test/a' }
  const original = { memoId: 'a/b' }
  let uploads = 0
  api.upload = async (path, uri, filename, mime) => {
    assert.deepEqual([path, uri, filename, mime], ['/attachments/upload', 'file://image', 'a.jpg', 'image/jpeg'])
    uploads++
    return { attachment: { attachmentId: 'a1' } }
  }
  api.put = async () => { throw new Error('network') }
  await assert.rejects(saveDraft(values, original, active), /network/)
  api.put = async (path, body) => {
    assert.equal(path, '/memos/a%2Fb')
    assert.deepEqual(body.attachments, ['a1'])
    return { memo: { memoId: 'a/b' } }
  }
  const saved = await saveDraft(values, original, active)
  assert.equal(saved.source, values.source)
  assert.equal(uploads, 1)
})

test('OCR appends to live text and never submits an expired picker URI to the OCR API', async () => {
  const file = new DraftFile('file://media/Photo/1', 'a.jpg', 'image/jpeg', 'a1')
  api.get = async (path) => {
    assert.equal(path, '/attachments/a1')
    return { url: 'https://example.test/image.jpg' }
  }
  api.post = async (path, body) => {
    assert.equal(path, '/ocr/parse')
    assert.deepEqual(body.files, ['https://example.test/image.jpg'])
    return { texts: ['识别 A', '识别 B'] }
  }
  const text = await recognizeImage(file, active)
  assert.equal(appendRecognized('先写的文字', text), '先写的文字\n识别 A\n识别 B')
  assert.throws(() => appendRecognized('原文', '  '), /未识别/)
})

test('stopping OCR mid-upload and immediately saving creates just one server attachment', async () => {
  let processing = true
  let uploads = 0
  const pending = Promise.withResolvers()
  const file = fileFromPicker('file://image', 'a.png', '')
  api.upload = () => { uploads++; return pending.promise }
  api.post = async (path, body) => {
    assert.equal(path, '/memos')
    assert.deepEqual(body.attachments, ['a1'])
    return { memo: { memoId: 'm1' } }
  }
  const ocr = assert.rejects(recognizeImage(file, () => processing), /已取消/)
  processing = false
  const saved = saveDraft({ ...draft(), files: [file] }, undefined, active)
  pending.resolve({ attachment: { attachmentId: 'a1' } })
  await ocr
  assert.equal((await saved).memoId, 'm1')
  assert.equal(uploads, 1)
})

test('ASR resumes a pending task after network failure, combines channels and patches seconds', async () => {
  const file = new DraftFile('/voice', 'voice.m4a', 'audio/mp4', 'a1')
  let submissions = 0
  let polls = 0
  let seconds = 0
  api.get = async (path) => {
    if (path === '/attachments/a1') return { url: 'https://example.test/audio' }
    if (path === '/asr/task/t1') {
      if (!polls++) throw new Error('network')
      return { status: 'SUCCEEDED' }
    }
    assert.equal(path, '/asr/result/t1')
    return { status: 'SUCCEEDED', results: [{ transcripts: [
      { text: '一', content_duration_in_milliseconds: 1200 },
      { text: '二', content_duration_in_milliseconds: 2000 },
    ] }] }
  }
  api.post = async (path, body) => {
    assert.equal(path, '/asr/transcribe')
    assert.deepEqual(body, { fileUrls: ['https://example.test/audio'], languageHints: ['zh', 'en'] })
    submissions++
    return { taskId: 't1', status: 'PENDING' }
  }
  api.patch = async (path, body) => {
    assert.equal(path, '/attachments/a1/properties')
    seconds = body.properties.duration
  }
  await assert.rejects(transcribe(file, active), /network/)
  assert.equal(file.taskId, 't1')
  assert.equal(await transcribe(file, active), '一二')
  assert.equal(file.taskId, '')
  assert.equal(seconds, 3)
  assert.equal(submissions, 1)
})

test('leaving the editor mid-upload prevents the old draft writing into the next account', async () => {
  let valid = true
  let writes = 0
  api.upload = async () => {
    valid = false
    return { attachment: { attachmentId: 'id' } }
  }
  api.post = async () => { writes++; return { memo: {} } }
  await assert.rejects(saveDraft({ ...draft(), files: [fileFromPicker('/tmp/a', 'a.jpg', '')] },
    undefined, () => valid), /已取消/)
  assert.equal(writes, 0)
})

test('editor uses 500ms async autosave debounce and keeps editing non-blocking during recognition', () => {
  const editorSrc = source('Editor')
  assert.match(editorSrc, /this\.flushAsync\(\);\s*\}, 500\)/)
  assert.match(editorSrc, /await store\.writeAsync\(snapshot\)/)
  assert.match(editorSrc, /!this\.recognizing/)
  assert.match(editorSrc, /正在识别文字，请等待完成或点停止等待后保存/)
})

test('recognition uploads carry only the managed UUID, never a private URI, as request identity', async () => {
  const id = '759690ce-1190-4a27-8d1b-174d8be5b8c4'
  const uri = '/files/aimo-asset-' + id + '.jpg'
  const file = new DraftFile(uri, 'image.jpg', 'image/jpeg', '', true)
  const calls = []
  api.upload = async (...args) => { calls.push(args); return {attachment:{attachmentId:'one'}} }
  api.get = async () => ({url:'https://m.aimo.plus/a.jpg'})
  api.post = async () => ({texts:['text']})
  assert.equal(await recognizeImage(file, active), 'text')
  assert.deepEqual(calls[0].slice(4), ['file', id])
  assert.equal(fileRequestId(new DraftFile(uri, 'image.jpg', 'image/jpeg')), undefined)
  assert.equal(fileRequestId(new DraftFile('/files/photo.jpg','photo.jpg','image/jpeg','',true)), undefined)
})

test('editor cancels active recognition on removeFile, guards text append, supports PDF OCR and video badge', () => {
  const editorSrc = source('Editor')
  assert.match(editorSrc, /@State private recognizingKey: string = ''/)
  assert.match(editorSrc, /if \(this\.recognizing && this\.recognizingKey === file\.key\)/)
  assert.match(editorSrc, /this\.recognizeGeneration\+\+;[\s\S]*this\.recognizing = false;[\s\S]*this\.recognizingKey = '';/)
  assert.match(editorSrc, /if \(active\(\) && this\.files\.some\(\(entry: DraftFile\) => entry\.key === file\.key\)\)/)
  assert.match(editorSrc, /选择 PDF 文件/)
  assert.match(editorSrc, /'ocr-pdf'/)
  assert.match(editorSrc, /file\.mime === 'application\/pdf'/)
  assert.match(editorSrc, /file\.mime\.startsWith\('video\/'\)/)
  assert.match(editorSrc, /sys\.symbol\.play_fill/)
})

test('metadata deduplicates tags case-insensitively, picks category color and invalidates cache', () => {
  const metaSrc = source('Metadata')
  assert.match(metaSrc, /import \{ memCache \} from '\.\.\/core\/Cache'/)
  assert.match(metaSrc, /memCache\.invalidate\('categories'\)/)
  assert.match(metaSrc, /#22c55e/)
  assert.match(metaSrc, /color: this\.categoryColor/)
  assert.match(metaSrc, /t\.toLowerCase\(\) === name\.toLowerCase\(\)/)
  assert.match(metaSrc, /t\.toLowerCase\(\) === tag\.name\.toLowerCase\(\)/)
})

test('viewer uses per-slide VideoSlide, edge-unlocks Photo, and downloads before DocumentViewPicker', () => {
  const viewerSrc = source('../pages/Viewer')
  assert.match(viewerSrc, /struct VideoSlide/)
  assert.doesNotMatch(viewerSrc, /private readonly video: VideoController/)
  assert.match(viewerSrc, /private exitVideoFullscreen\?: \(\) => void/)
  assert.match(viewerSrc, /aboutToDisappear\(\): void \{\s*this\.onSwipeLock\(false\)/)
  assert.match(viewerSrc, /Math\.abs\(rawX\) > limitX \+ 12/)
  assert.match(viewerSrc, /statusCode === 401 \|\| statusCode === 403 \|\| statusCode === 404/)
  const saveFn = viewerSrc.slice(viewerSrc.indexOf('private async save()'))
  assert.ok(saveFn.indexOf('api.download(') < saveFn.indexOf('DocumentViewPicker'), 'download must precede DocumentViewPicker')
})

test('attachment alone is sufficient before upload, but writes require its persisted ID', () => {
  const file = new DraftFile('/image', 'board.png', 'image/png')
  const note = { ...draft(), content: '  ', files: [file] }
  assert.doesNotThrow(() => checkDraft(note))
  assert.throws(() => memoWrite(note), /上传/)
  file.id = 'image1'
  assert.deepEqual(memoWrite(note).attachments, ['image1'])
  assert.equal(memoWrite(note).content, '')
  assert.throws(() => memoWrite({ ...note, files: [] }), /内容/)
})

test('voice note tagging uses only the local matching vocabulary and a private capture label', () => {
  const cache = [{tags:[{name:'HarmonyOS'},{name:'鸿蒙'},{name:'跑步'},{name:'鸿蒙'}]}]
  assert.deepEqual(flashTags('鸿蒙 harmonyos',cache),['语音闪记','HarmonyOS','鸿蒙'])
  assert.deepEqual(flashTags('',cache),['语音闪记'])
})
