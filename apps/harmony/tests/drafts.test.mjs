import { test } from 'node:test'
import assert from 'node:assert/strict'
import { stripTypeScriptTypes } from 'node:module'
import { existsSync, mkdtempSync, readFileSync, writeFileSync, rmSync, readdirSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const source = name => readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
const url = s => 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(s)).toString('base64')
const platform = url([
  "import * as fs from 'node:fs'",
  "import {randomUUID} from 'node:crypto'",
  'export const util={generateRandomUUID:randomUUID, TextEncoder:class { encodeInto(text){return new TextEncoder().encode(text)} }}',
  'export const receipts = new Set()',
  'export const offline = {accepted:id => receipts.has(id)}',
  'export const compressPhoto = async (path, name, mime) => ({ path, name, mime, changed: false })',
  'export const fileUri={FileUri:class { constructor(uri){ this.name=uri.split("/").at(-1) } }}',
  'export const fakeFiles = new Map()',
  'export const io = { ...fs, accessSync:fs.existsSync, listFileSync:fs.readdirSync,',
  ' OpenMode:{CREATE:64, WRITE_ONLY:1, READ_ONLY:0, TRUNC:512}, fsync:async fd=>fs.fsyncSync(fd),',
  ' readTextSync:p=>fs.readFileSync(p,"utf8"), mkdirSync:p=>fs.mkdirSync(p,{recursive:true}),',
  ' openSync:(p,mode)=>({fd:fs.openSync(fakeFiles.get(p) || p,mode ? "w":"r")}),',
  ' open:async (p,mode)=>({fd:fs.openSync(fakeFiles.get(p) || p,mode ? "w":"r")}),',
  ' closeSync:file=>fs.closeSync(file.fd), close:async file=>fs.closeSync(file.fd), statSync:fd=>fs.fstatSync(fd),',
  ' copyFile:async (fd,to)=>fs.writeFileSync(to,fs.readFileSync(fd)),',
  ' writeSync:(fd,data)=>fs.writeSync(fd,Buffer.from(data)),',
  ' write:async (fd,data)=>fs.writeSync(fd,Buffer.from(data)),',
  ' rename:async (a,b)=>fs.renameSync(a,b), unlink:async p=>fs.unlinkSync(p) }',
].join('\n'))
const { io, fakeFiles, receipts } = await import(platform)
const locationData = url(source('editor/LocationData'))
const data = url(source('editor/EditorData')
  .replace("'../core/Protocol'", "'" + url(source('core/Protocol')) + "'")
  .replace("'./LocationData'", "'" + locationData + "'"))
function prepare(name) {
  return source('editor/' + name)
    .replace(/^import .* from '@kit\..*$/gm,'')
    .replace("import { Attachment, Memo } from '../core/Models';",'')
    .replace("'../core/Offline'", "'" + platform + "'")
    .replace("'../core/ImageUtil'", "'" + platform + "'")
    .replace("'./EditorData'", "'" + data + "'")
    .replace("'./LocationData'", "'" + locationData + "'")
    .replace(/^/, 'import { io as fs, fileUri, util } from "' + platform + '";\n')
}
const fileCode = url(prepare('ImportFiles'))
const { externalFile, storagePath, importFile, disposeImport } = await import(fileCode)
const storeCode = url(prepare('DraftStore').replace("'./ImportFiles'", "'" + fileCode + "'"))
const { DraftStore, latestDraft } = await import(storeCode)
const { DraftFile, memoWrite } = await import(data)
const drop = prepare('FileDrop').replace("'./ImportFiles'", "'" + fileCode + "'")
const { dropFiles } = await import(url('const uniformTypeDescriptor={UniformDataType:{FILE_URI:"uri",FILE:"file",IMAGE:"image"}};\n' + drop))
const form = () => ({content:'草稿 · 一二三 🐾',files:[],source:'',tags:['随笔'],isPublic:false,categoryId:'inbox',relations:[]})
function folder(t) {
  const dir = mkdtempSync(join(tmpdir(),'aimo-draft-test-'))
  t.after(() => rmSync(dir, {recursive:true,force:true}))
  return dir
}

test('account and memo IDs are isolated, restoring drafts including uploaded attachments and tags', t => {
  const path = folder(t)
  const orig = {memoId:'../../abc',updatedAt:1,attachments:[{attachmentId:'a',url:'https://example.test/file',type:'image/jpeg',filename:'f.jpg'}]}
  const values = form()
  assert.equal(latestDraft(path, ''),undefined)
  new DraftStore(path,'../a').write(values)
  assert.equal(latestDraft(path,'../a'),'')
  assert.equal(latestDraft(path,'b'),undefined)
  assert.equal(new DraftStore(path,'../a',orig).read(orig),undefined)
  const edited = {...values, content:'修改',files:[DraftFile.existing(orig.attachments[0])]}
  new DraftStore(path,'../a',orig).write(edited)
  const resumed = new DraftStore(path,'../a',{...orig,updatedAt:2}).read(orig)
  assert.equal(resumed.values.files[0].id,'a')
  assert.equal(resumed.values.content,'修改')
  assert.equal(resumed.conflict,true)
  assert.deepEqual(new DraftStore(path,'../a').read().values,values)
  new DraftStore(path,'../a').clear([])
  assert.equal(latestDraft(path,'../a'),orig.memoId)
  new DraftStore(path,'../a',orig).clear([])
  assert.equal(latestDraft(path,'../a'),undefined)
})

test('local recordings and imported files survive recreation and are cleaned on removal or discard', async t => {
  const path = folder(t)
  const saved = new DraftStore(path,'user')
  const audio = new DraftFile(storagePath(path,'record.m4a'),'record.m4a','audio/mp4','',true)
  audio.taskId='pending-task'
  writeFileSync(audio.uri,'recording')
  const external = join(path,'original.txt')
  const uri = 'file://docs/storage/Users/currentUser/Download/sample.txt'
  fakeFiles.set(uri,external)
  writeFileSync(external,'keep')
  const file = await importFile(path,uri)
  saved.write({...form(),files:[audio,file]})
  const restored = new DraftStore(path,'user')
  const state = restored.read()
  assert.equal(saved.draftId,restored.draftId)
  assert.notEqual(saved.draftId,new DraftStore(path,'user').draftId)
  assert.equal(state.values.files[0].taskId,'pending-task')
  assert.equal(readFileSync(state.values.files[1].uri,'utf8'),'keep')
  restored.write({...state.values,files:[file]})
  assert.equal(existsSync(audio.uri),false)
  restored.clear([file])
  assert.equal(existsSync(file.uri),false)
  assert.equal(existsSync(external),true)
})

test('failed atomic replacement preserves the last durable version, reports missing files', t => {
  const path = folder(t)
  const saved = new DraftStore(path,'user')
  const lost = new DraftFile(storagePath(path,'lost.png'),'lost.png','image/png','',true)
  saved.write({...form(),files:[lost]})
  const rename = io.renameSync
  try {
    io.renameSync=()=>{throw new Error('full')}
    assert.throws(()=>saved.write({...form(),content:'not committed'}),/失败/)
  } finally { io.renameSync=rename }
  const restored = new DraftStore(path,'user').read()
  assert.equal(restored.missing,1)
  assert.equal(restored.values.content,form().content)
  assert.deepEqual(readdirSync(join(path,'aimo-drafts-user')).sort(),['latest','m-.json'])
})

test('external inputs cannot provide private paths, traverse folders, or remove originals', async t => {
  const path = folder(t)
  const original = join(path,'original')
  writeFileSync(original,'safe')
  for (const uri of [original, 'file:///data/storage/el2/private', 'file://plus.aimo.notes/files/a',
    'file://other.app/data/storage/el2/base/files/private','file://docs/storage/Users/%2e%2e/a',
    'file://docs/storage/Users/%252E%252E/a','file://docs/data/storage/base/files/a','https://example.test/a',
    'file://plus.aimo.notes@docs/storage/Users/Download/a']) {
    await assert.rejects(importFile(path,uri),/来源/)
  }
  assert.equal(externalFile('file://media/Photo/9/test.png'),true)
  disposeImport(new DraftFile(original,'source','text/plain'))
  assert.equal(existsSync(original),true)
})

test('file drops deduplicate URIs, reject oversized batches and roll back partial copies', async t => {
  const path=folder(t)
  const doc='file://docs/storage/Users/currentUser/Download/a.txt'
  const image='file://media/Photo/1/foo.jpeg'
  const src=join(path,'original')
  writeFileSync(src,'data')
  fakeFiles.set(doc,src)
  fakeFiles.set(image,src)
  const record=uri=>({getTypes:()=>['uri'],getEntry:()=>({oriUri:uri})})
  const event=records=>({getData:()=>({getRecords:()=>records})})
  await assert.rejects(dropFiles(path,event(Array(10).fill(record(doc)))),/分次/)
  await assert.rejects(dropFiles(path,event([record(doc),record('file:///private')])),/无法读取/)
  assert.deepEqual(readdirSync(path),['original'])
  const files=await dropFiles(path,event([record(doc),record(doc),{getTypes:()=>[],getType:()=>'image',imageUri:image}]))
  assert.deepEqual(files.map(f=>f.name),['a.txt','foo.jpeg'])
  assert.equal(files.every(f=>f.owned && existsSync(f.uri)),true)
  const previous=Array.from({length:13},(_,i)=>new DraftFile('','f','video/mp4','id-'+i))
  assert.equal(memoWrite({...form(),files:previous}).attachments.length,13)
})

test('handoff interrupted by process death never recovers a queued or delivered note twice', t => {
  const dir = folder(t)
  for (const viaList of [true,false]) {
    const first = new DraftStore(dir,'a')
    const file = new DraftFile(storagePath(dir,'copy.pdf'),'copy.pdf','application/pdf','',true)
    writeFileSync(file.uri,'private copy')
    first.write({...form(),files:[file]})
    receipts.add(first.draftId)
    if (viaList) assert.equal(latestDraft(dir,'a'),undefined)
    assert.equal(new DraftStore(dir,'a').read(),undefined)
    assert.equal(existsSync(file.uri),false)
    receipts.delete(first.draftId)
    assert.equal(latestDraft(dir,'a'),undefined)
  }
})

test('legacy draft flags cannot publish a new note or override the cloud note', t => {
  const dir = folder(t)
  const fresh = new DraftStore(dir, 'a')
  fresh.write({ ...form(), isPublic: true })
  assert.equal(fresh.read().values.isPublic, false)
  const original = { memoId: 'stored', updatedAt: 3, isPublic: true }
  const edit = new DraftStore(dir, 'a', original)
  edit.write(form())
  assert.equal(edit.read(original).values.isPublic, true)
})

test('a deleted source memo can be recovered privately without replacing a separate new draft', t => {
  const dir = folder(t)
  const memo = {memoId:'id',updatedAt:3}
  new DraftStore(dir,'a').write(form())
  new DraftStore(dir,'a',memo).write({...form(),isPublic:true,content:'原笔记的草稿'})
  const recovery = new DraftStore(dir,'a',undefined,memo.memoId)
  const state = recovery.read()
  assert.equal(state.values.isPublic,false)
  assert.equal(state.values.content,'原笔记的草稿')
  assert.equal(state.conflict,false)
  recovery.clear([])
  assert.equal(new DraftStore(dir,'a',memo).read(memo),undefined)
  assert.deepEqual(new DraftStore(dir,'a').read().values,form())
})

// Exercise lifecycle/controller methods with the UI builder removed; ArkUI is compiled separately.
const sourceEditor = source('editor/Editor').split('  @Builder')[0]
  .replace(/^import .*$/gm, '')
  .replace('@Component', '')
  .replace('export struct Editor', 'export class Editor')
  .replace(/@State (?:@Watch\('changed'\) )?/g, '')
const {Editor, mock} = await import(url([
  'import {DraftStore} from "' + storeCode + '"',
  'import {disposeImport} from "' + fileCode + '"',
  'import {DraftFile,checkDraft} from "' + data + '"',
  'import {cloneLocation} from "' + locationData + '"',
  'export const mock={}',
  'const locateCurrentPosition=(...args)=>mock.locate(...args)',
  'const pickLocationOnMap=(...args)=>mock.pick(...args)',
  'function saveDraft(...args){ return mock.save(...args) }',
  'const discardRecording=disposeImport',
  'class VoiceCapture {}',
  'const $r=value=>value',
  sourceEditor + '}',
].join('\n')))

function editor(dir,props={},choice=0){
  const instance = Object.assign(new Editor(),{uid:'user'},props)
  instance.getUIContext = () => ({
    getHostContext:()=>({filesDir:dir}),
    getPromptAction:()=>({showDialog:async()=>({index:choice})}),
  })
  instance.aboutToAppear()
  return instance
}

test('sharing into a recovered draft requires confirmation; active editors accept explicit appends', async t => {
  const dir=folder(t)
  const existing=new DraftStore(dir,'user')
  existing.write(form())
  const file = new DraftFile(storagePath(dir,'incoming.pdf'),'incoming.pdf','application/pdf','',true)
  writeFileSync(file.uri,'private')
  const reject=editor(dir,{initialShareText:'ignore',initialShareFiles:[file]})
  assert.equal(reject.content,form().content)
  assert.equal(reject.controller.appendShare('while confirming',[]),false)
  await new Promise(resolve=>setTimeout(resolve,10))
  assert.equal(existsSync(file.uri),false)
  assert.equal(reject.content,form().content)
  reject.aboutToDisappear()
  const accept=editor(dir,{initialShareText:'confirmed'},1)
  await new Promise(resolve=>setTimeout(resolve,10))
  assert.equal(accept.controller.appendShare('next',[]),true)
  assert.equal(existing.read().values.content,form().content+'\nconfirmed\nnext')
  accept.aboutToDisappear()
  assert.equal(accept.controller.appendShare('after closing',[]),false)
})

test('shortcut save transfers ownership at queue commit; backgrounding cannot recreate the draft', async t => {
  const dir=folder(t)
  const subject=editor(dir,{initialShareText:'shortcut'})
  const previous=new DraftStore(dir,'user')
  previous.read()
  let count=0
  mock.save=async (values,original,active,uid,onQueued,id)=>{
    assert.equal(id,previous.draftId)
    assert.equal(uid,'user')
    count++
    onQueued()
    subject.controller.background()
    return {pending:true}
  }
  const saving=subject.controller.save()
  subject.controller.save()
  await saving
  assert.equal(count,1)
  subject.aboutToDisappear()
  assert.equal(latestDraft(dir,'user'),undefined)
})

test('continuous input is debounced and flushed immediately in background; discard is durable', async t => {
  const dir=folder(t)
  const subject=editor(dir,{},2)
  subject.content='input'
  subject.dirty=true
  subject.changed()
  const timer=subject.timer
  subject.content='input…'
  subject.changed()
  assert.notEqual(subject.timer,timer)
  subject.controller.background()
  assert.equal(new DraftStore(dir,'user').read().values.content,'input…')
  await subject.controller.back()
  subject.aboutToDisappear()
  assert.equal(latestDraft(dir,'user'),undefined)
})

test('read errors never replace an existing draft with an incoming share or quote', t => {
  const dir=folder(t)
  new DraftStore(dir,'user').write(form())
  const path=join(dir,'aimo-drafts-user','m-.json')
  writeFileSync(path,'unreadable')
  const subject=editor(dir,{initialShareText:'new',quote:{memoId:'a'}})
  assert.equal(subject.loadFailed,true)
  assert.equal(subject.controller.appendShare('new',[]),false)
  subject.controller.background()
  subject.aboutToDisappear()
  assert.equal(readFileSync(path,'utf8'),'unreadable')
})

test('a foreground recorder completing after session expiry persists under its original UID', async t => {
  const dir=folder(t)
  const subject=editor(dir)
  const audio=new DraftFile(storagePath(dir,'voice.m4a'),'voice.m4a','audio/mp4','',true)
  writeFileSync(audio.uri,'audio')
  subject.capture.finish=async keep=>keep?audio:undefined
  subject.recording=true
  subject.aboutToDisappear()
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(new DraftStore(dir,'user').read().values.files[0].uri,audio.uri)
  assert.equal(latestDraft(dir,'another'),undefined)
})

test('writeAsync coalesces rapid autosaves, cleans removed files, and yields to newer sync writes or clear', async t => {
  const dir = folder(t)
  const store = new DraftStore(dir, 'user')
  const f1 = new DraftFile(storagePath(dir, 'a.jpg'), 'a.jpg', 'image/jpeg', '', true)
  const f2 = new DraftFile(storagePath(dir, 'b.jpg'), 'b.jpg', 'image/jpeg', '', true)
  writeFileSync(f1.uri, 'one')
  writeFileSync(f2.uri, 'two')

  const origWrite = io.write
  let writes = 0
  let firstWriteStarted
  const firstWriting = new Promise(resolve => { firstWriteStarted = resolve })
  io.write = async (fd, data) => {
    writes++
    if (writes === 1) firstWriteStarted()
    await new Promise(resolve => setTimeout(resolve, 15))
    return origWrite(fd, data)
  }
  try {
    const p1 = store.writeAsync({ ...form(), content: 'v1', files: [f1] })
    await firstWriting
    const p2 = store.writeAsync({ ...form(), content: 'v2', files: [f1, f2] })
    const p3 = store.writeAsync({ ...form(), content: 'v3', files: [f2] })
    await Promise.all([p1, p2, p3])
    assert.equal(writes, 2)
    const restored = new DraftStore(dir, 'user').read()
    assert.equal(restored.values.content, 'v3')
    assert.equal(existsSync(f1.uri), false)
    assert.equal(existsSync(f2.uri), true)

    // Sync write supersedes an in-flight async write so stale content never overwrites it.
    const slow = store.writeAsync({ ...form(), content: 'stale-async', files: [f2] })
    store.write({ ...form(), content: 'sync-background', files: [f2] })
    await slow
    assert.equal(new DraftStore(dir, 'user').read().values.content, 'sync-background')

    // Clear supersedes an in-flight async write so cleared draft never resurrects.
    const racing = store.writeAsync({ ...form(), content: 'resurrect', files: [f2] })
    store.clear([f2])
    await racing
    assert.equal(new DraftStore(dir, 'user').read(), undefined)
    assert.equal(existsSync(f2.uri), false)
  } finally {
    io.write = origWrite
  }
})

test('sync clear right before commit never lets drainAsync resurrect the draft or leak temp files', async t => {
  const dir = folder(t)
  const store = new DraftStore(dir, 'user')
  store.write({ ...form(), content: 'initial' })

  const origClose = io.close
  let releaseClose
  let closeStarted
  const closing = new Promise(resolve => { closeStarted = resolve })
  io.close = async file => {
    closeStarted()
    await new Promise(resolve => { releaseClose = resolve })
    return origClose(file)
  }
  try {
    const inFlight = store.writeAsync({ ...form(), content: 'should-not-resurrect' })
    await closing
    // Sync clear runs while drainAsync is suspended at its final await (fs.close) before renameSync.
    store.clear([])
    releaseClose()
    await inFlight
    assert.equal(new DraftStore(dir, 'user').read(), undefined)
    assert.deepEqual(readdirSync(join(dir, 'aimo-drafts-user')), [])
  } finally {
    io.close = origClose
  }
})

test('continuous typing is checkpointed every two seconds and a stale acknowledgement cannot mark later edits saved', async t => {
  t.mock.timers.enable({apis:['setTimeout']})
  const subject = editor(folder(t))
  const versions = []
  const first = Promise.withResolvers()
  subject.store.writeAsync = async snapshot => {
    versions.push(snapshot.content.length)
    if (versions.length === 1) await first.promise
  }
  subject.dirty = true
  for (let i = 0; i < 100; i++) {
    subject.content += '字'
    subject.changed()
    if (i === 10) {
      first.resolve()
      await new Promise(resolve => setImmediate(resolve))
      assert.equal(subject.localState, '正在保存草稿…')
    }
    t.mock.timers.tick(200)
  }
  assert.deepEqual(versions, [10,20,30,40,50,60,70,80,90,100])
  subject.content += '。'
  subject.changed()
  t.mock.timers.tick(499)
  assert.equal(versions.length, 10)
  t.mock.timers.tick(1)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(subject.localState, '草稿已存到本机')
  assert.equal(versions.at(-1), 101)
  subject.aboutToDisappear()
  t.mock.timers.tick(4000)
  assert.equal(versions.length, 11)
})

test('a slow active checkpoint remains recoverable if a newer queued write fails', async t => {
  const dir = folder(t)
  const store = new DraftStore(dir, 'user')
  const started = Promise.withResolvers()
  const release = Promise.withResolvers()
  const sync = io.fsync
  let count = 0
  try {
    io.fsync = async fd => {
      if (++count !== 1) throw new Error('disk full')
      started.resolve()
      await release.promise
      await sync(fd)
    }
    const current = store.writeAsync({...form(), content:'checkpoint'})
    await started.promise
    const next = store.writeAsync({...form(), content:'later'})
    release.resolve()
    await current
    await assert.rejects(next, /草稿写入失败/)
    assert.equal(new DraftStore(dir,'user').read().values.content, 'checkpoint')
  } finally {
    io.fsync = sync
  }
})

test('latest draft uses an account-scoped hint and repairs corrupt or handed-off entries by scanning', t => {
  const dir = folder(t)
  const path = join(dir, 'aimo-drafts-user')
  const a = new DraftStore(dir,'user',{memoId:'one',updatedAt:1})
  const b = new DraftStore(dir,'user',{memoId:'two',updatedAt:2})
  a.write(form())
  b.write(form())
  const list = io.listFileSync
  let scans = 0
  io.listFileSync = folder => { scans++; return list(folder) }
  try {
    assert.equal(latestDraft(dir,'user'), 'two')
    assert.equal(scans, 0)
    receipts.add(b.draftId)
    assert.equal(latestDraft(dir,'user'), 'one')
    assert.equal(scans, 1)
    assert.equal(existsSync(join(path, 'm-two.json')), false)
    writeFileSync(join(path, 'latest'), '{invalid')
    assert.equal(latestDraft(dir,'user'), 'one')
    assert.equal(scans, 2)
    assert.equal(latestDraft(dir,'user'), 'one')
    assert.equal(scans, 2)
    assert.equal(latestDraft(dir,'another'), undefined)
  } finally {
    receipts.delete(b.draftId)
    io.listFileSync = list
  }
})

test('queue handoff defers cleanup of a managed attachment until the cancelled recognition upload settles', async t => {
  const dir = folder(t)
  for (const succeed of [true, false]) {
    const file = new DraftFile(storagePath(dir,'file.jpg'), 'file.jpg', 'image/jpeg', '', true)
    writeFileSync(file.uri, 'input')
    const gate = Promise.withResolvers()
    file.uploading = gate.promise
    const store = new DraftStore(dir,'user')
    store.write({...form(), files:[file]})
    store.clear([file])
    assert.equal(existsSync(file.uri), true)
    if (succeed) gate.resolve('id')
    else gate.reject(new Error('network'))
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(existsSync(file.uri), false)
  }
})

test('clear, manual edits or a newer location invalidate both late position and map callbacks', async t => {
  const subject = editor(folder(t))
  subject.location = {name:'old'}
  for (const action of ['locateCurrent','pickOnMap']) {
    const gate = Promise.withResolvers()
    mock.locate = mock.pick = () => gate.promise
    const pending = subject[action]()
    assert.equal(subject.busy(), true)
    subject.clearLocation()
    assert.equal(subject.busy(), false)
    if (action === 'locateCurrent') gate.resolve({name:'stale'})
    else gate.reject(new Error('stale'))
    await pending
    assert.equal(subject.location, undefined)
    assert.equal(subject.error, '')
    assert.equal(subject.progress, '')
    assert.equal(subject.busy(), false)
  }
  const first = Promise.withResolvers()
  mock.locate = () => first.promise
  const stale = subject.locateCurrent()
  subject.cancelLocation()
  subject.location = {name:'manual'}
  const second = Promise.withResolvers()
  mock.locate = () => second.promise
  const current = subject.locateCurrent()
  first.resolve({name:'outdated'})
  await stale
  assert.equal(subject.locating, true)
  assert.equal(subject.location.name,'manual')
  second.resolve({name:'latest'})
  await current
  assert.equal(subject.busy(), false)
  subject.saving = true
  subject.clearLocation()
  assert.equal(subject.location.name,'latest')
  subject.saving = false
  subject.aboutToDisappear()
})

test('a late recording can join the reopened draft but cannot overwrite new text or revive a discard', async t => {
  for (const action of ['editing', 'discard', 'closed']) {
    const discard = action === 'discard'
    const dir = folder(t)
    const subject = editor(dir)
    const audio = new DraftFile(storagePath(dir, 'voice.m4a'), 'voice.m4a', 'audio/mp4', '', true)
    writeFileSync(audio.uri, 'recording')
    const finish = Promise.withResolvers()
    subject.capture.finish = async () => finish.promise
    subject.content = 'first'
    subject.dirty = true
    subject.recording = true
    subject.aboutToDisappear()
    const reopened = editor(dir)
    reopened.content = 'newer'
    reopened.dirty = true
    reopened.controller.background()
    if (discard) reopened.clearLocal()
    if (action === 'closed') reopened.aboutToDisappear()
    finish.resolve(audio)
    await new Promise(resolve => setImmediate(resolve))
    const current = new DraftStore(dir, 'user').read()
    if (discard) {
      assert.equal(current, undefined)
      assert.equal(existsSync(audio.uri), false)
    } else {
      assert.equal(current.values.content, 'newer')
      assert.equal(current.values.files[0].uri, audio.uri)
    }
  }
})
