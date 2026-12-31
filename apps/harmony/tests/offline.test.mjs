import { test, beforeEach, afterEach } from 'node:test'
import assert from 'node:assert/strict'
import { stripTypeScriptTypes } from 'node:module'
import * as disk from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { randomUUID } from 'node:crypto'

// Exercise the production API, editor and journal together. Native file descriptors
// use a real temporary directory. The network and device keystore are isolated.
const sources = ['core/Models', 'core/Protocol', 'discover/Discovery', 'editor/LocationData', 'editor/EditorData',
  'core/Api', 'core/OfflineIO', 'core/Offline', 'editor/EditorRequests'].map(name =>
  disk.readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8'))
const compiled = stripTypeScriptTypes(sources.join('\n').replace(/^(?:import .*|@Concurrent)$/gm, '') + '\nexport {Client}')
const { api, Client, offline, cloneNote, Unreachable, saveDraft, DraftFile, MemoFilter, BASE_URL } =
  await import('data:text/javascript;base64,' + Buffer.from(compiled).toString('base64'))
const { O_RDWR, O_RDONLY, O_CREAT, O_TRUNC, O_WRONLY } = disk.constants
const open = (path, flags) => ({ fd: disk.openSync(path, flags) })
const close = file => disk.closeSync(file.fd)
// Simulate TaskPool's copy boundary, including rejection of accidental promises.
globalThis.taskpool = {
  execute: async (fn, ...args) => structuredClone(fn(...structuredClone(args)))
}
globalThis.fs = {
  access: async path => disk.existsSync(path), mkdir: disk.promises.mkdir, listFile: disk.promises.readdir,
  write: async (fd, buffer) => disk.writeSync(fd, Buffer.from(buffer)), fsync: async fd => disk.fsyncSync(fd),
  rename: disk.promises.rename, stat: async fd => disk.fstatSync(fd),
  OpenMode: { READ_WRITE: O_RDWR, READ_ONLY: O_RDONLY, CREATE: O_CREAT, TRUNC: O_TRUNC, WRITE_ONLY: O_WRONLY },
  openSync: open, closeSync: close, open: async (...args) => open(...args), close: async file => close(file),
  writeSync: (fd, buffer) => disk.writeSync(fd, Buffer.from(buffer)), fsyncSync: disk.fsyncSync,
  statSync: disk.fstatSync, accessSync: disk.existsSync, mkdirSync: disk.mkdirSync, listFileSync: disk.readdirSync,
  readTextSync: path => disk.readFileSync(path, 'utf8'), renameSync: disk.renameSync, unlinkSync: disk.unlinkSync,
  copyFile: async (fd, path) => disk.writeFileSync(path, disk.readFileSync(fd)), unlink: disk.promises.unlink
}
globalThis.util = {
  generateRandomUUID: randomUUID,
  TextEncoder: { create: () => ({ encodeInto: text => new TextEncoder().encode(text) }) },
  TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) }
}
let stored, folder, requests, network
globalThis.asset = {
  Tag: { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, ACCESSIBILITY: 4, CONFLICT_RESOLUTION: 5 },
  ReturnType: { ALL: 0 }, Accessibility: { DEVICE_UNLOCKED: 1 }, ConflictResolution: { OVERWRITE: 1 },
  ErrorCode: { NOT_FOUND: 24000002 }, add: async data => { stored = data }, query: async () => stored ? [stored] : [],
  remove: async () => { stored = undefined }, removeSync: () => { stored = undefined }
}
globalThis.rcp = {
  Request: class { constructor(url, method, headers) { Object.assign(this, { path: url.slice(BASE_URL.length), method, headers }) } },
  MultipartForm: class { constructor(fields) { this.fields = fields } },
  createSession: () => ({ close() {}, fetch: async req => { requests.push(req); return network(req) } })
}
const ok = data => ({ statusCode: 200, toString: () => JSON.stringify({ code: 0, data }) })
const disconnected = () => { throw new Error('network unavailable') }
const user = { uid: 'alice', nickname: 'Alice' }
const memo = (id = 'm1', time = 20) => ({ uid: user.uid, memoId: id, content: '旧版', createdAt: time, updatedAt: time })
const draft = (files = []) => ({ content: '我的修改 ✍', source: '', tags: ['项目'], isPublic: false, categoryId: '', files, relations: [] })
const save = (files, original, onQueued, draftId) => saveDraft(draft(files), original, () => true, user.uid, onQueued, draftId)
const reopen = (uid = user.uid) => offline.open(folder, uid)
const record = () => join(folder, 'memos-alice', 'queue.json')
const online = req => {
  if (req.path === '/user/info') return ok(user)
  if (req.path === '/attachments/upload') return ok({ attachment: { attachmentId: 'att' } })
  if (req.method === 'GET') return ok(memo())
  return ok({ memo: { ...memo('cloud'), content: JSON.parse(req.content).content } })
}
const writes = () => requests.filter(r => r.method !== 'GET')
beforeEach(async () => {
  folder = disk.mkdtempSync(join(tmpdir(), 'aimo-offline-'))
  requests = []
  network = disconnected
  api.init(folder, () => {}, folder)
  await api.signIn('fixture')
  await reopen()
})
afterEach(async () => {
  offline.close()
  await Promise.all([offline.writeQueue, offline.journal])
  await api.clear()
  disk.rmSync(folder, { force: true, recursive: true })
})

test('only verified sessions restore offline, logout survives a kill before push cleanup', async () => {
  const next = new Client()
  let expired = false
  next.init(folder, () => { expired = true }, folder)
  assert.equal(await next.restore(), true)
  assert.equal(next.restoredUser(), undefined)
  await api.bindProfile(user)
  assert.equal(await next.restore(), true)
  assert.deepEqual(next.restoredUser(), user)
  await assert.rejects(next.get('/user/info'), Unreachable)
  network = () => ({ statusCode: 401, toString: () => '' })
  await assert.rejects(next.get('/user/info'), /登录/)
  assert.equal(expired, true)
  api.blockRestore()
  assert.ok(stored)
  assert.equal(await next.restore(), false)
  assert.equal(next.restoredUser(), undefined)
  await assert.rejects(next.get('/user/info'), /登录/)
  await next.signIn('new-fixture')
  assert.equal(await next.restore(), true)
  assert.equal(next.restoredUser(), undefined)
})

test('the recent memo cache is bounded, filtered and scoped to its account', async () => {
  offline.remember(Array.from({ length: 110 }, (_, i) => memo(String(i), i)))
  const filter = new MemoFilter()
  assert.equal(offline.list(filter).length, 100)
  assert.equal(offline.list(filter)[0].memoId, '99')
  offline.remember([{ ...memo('foreign'), uid: 'bob' }, { ...memo('tag'), categoryId: 'cat', tags: [{ tagId: 't' }] }])
  await offline.writeQueue
  await reopen('bob')
  assert.equal(offline.list(filter).length, 0)
  await assert.rejects(offline.readForEdit('tag'), Unreachable)
  await reopen()
  assert.deepEqual(offline.list({ ...filter, categoryId: 'cat', tagIds: ['t'] }).map(x => x.memoId), ['tag'])
  assert.equal((await offline.readForEdit('tag')).content, '旧版')
  assert.equal(offline.cached('foreign'), undefined)
  offline.forget('tag')
  await offline.writeQueue
  await reopen()
  assert.equal(offline.cached('tag'), undefined)
})

test('handoff precedes the first GET, preserves attachments across restart and syncs only once', async () => {
  const src = join(folder, 'image.jpg')
  disk.writeFileSync(src, 'photos')
  const id = randomUUID()
  let handedOff = false
  const pending = await save([new DraftFile(src, 'image.jpg', 'image/jpeg')], undefined, () => {
    handedOff = disk.existsSync(record()) && requests.length === 0
    disk.unlinkSync(src)
  }, id)
  assert.ok(handedOff && pending.pending)
  await reopen('bob')
  assert.equal(offline.pending().length, 0)
  await reopen()
  const path = offline.pending()[0].values.files[0].uri
  assert.equal(disk.readFileSync(path, 'utf8'), 'photos')
  assert.ok(offline.accepted(id))
  network = online
  assert.deepEqual(await Promise.all([offline.sync(), offline.sync()]), [1, 0])
  assert.deepEqual(writes().map(r => r.path), ['/attachments/upload', '/memos'])
  assert.deepEqual(JSON.parse(writes()[1].content).attachments, ['att'])
  await offline.writeQueue
  assert.equal(disk.existsSync(path), false)
  await reopen()
  assert.equal(offline.cached('cloud').content, draft().content)
  assert.equal(offline.pending().length, 0)
  assert.ok(offline.accepted(id))
  await assert.rejects(save([], undefined, undefined, id), /已保存/)
})

test('a lost POST reply is never retried automatically, and completed uploads are checkpointed', async () => {
  const src = join(folder, 'voice.m4a')
  disk.writeFileSync(src, 'voice')
  let journalBeforePost
  network = req => {
    if (req.path === '/memos') {
      journalBeforePost = JSON.parse(fs.readTextSync(record())).notes[0]
      return disconnected()
    }
    return online(req)
  }
  const result = await save([new DraftFile(src, 'voice.m4a', 'audio/mp4')])
  assert.equal(result.pending, true)
  assert.equal(await offline.sync(), 0)
  assert.equal(journalBeforePost.state, 'unknown')
  assert.equal(journalBeforePost.values.files[0].id, 'att')
  await reopen()
  network = online
  assert.equal(await offline.sync(), 0)
  assert.equal(await offline.confirm(result.memoId, 'waiting'), false)
  assert.equal(writes().length, 2)
  assert.equal(await offline.confirm(result.memoId, 'unknown'), true)
  assert.deepEqual(writes().map(r => r.path), ['/attachments/upload', '/memos', '/memos'])
})

test('offline edits check the server version and fork only after explicit confirmation', async () => {
  const pending = await save([], memo())
  assert.equal(pending.pending, true)
  await reopen()
  network = req => req.method === 'GET' && req.path === '/memos/m1' ? ok(memo('m1', 21)) : online(req)
  assert.equal(await offline.sync(), 0)
  assert.equal(offline.pending()[0].state, 'conflict')
  assert.equal(writes().length, 0)
  assert.equal(await offline.confirm(pending.memoId, 'conflict'), true)
  assert.equal(writes()[0].method, 'POST')
  assert.equal(writes()[0].path, '/memos')
  const updated = await save([], memo('m1', 21))
  assert.equal(updated.pending, true)
  assert.equal(await offline.sync(), 1)
  assert.equal(JSON.parse(writes()[1].content).expectedUpdatedAt, 21)
  assert.equal(writes()[1].method, 'PUT')
})

test('changing account while preflight is in flight never submits under the new account', async () => {
  let resolve
  network = () => new Promise(done => { resolve = done })
  const id = randomUUID()
  const pending = await save([], undefined, () => { throw new Error('draft cleanup interrupted') }, id)
  assert.equal(offline.accepted(id), true)
  const sending = offline.sync()
  await reopen('bob')
  resolve(ok(user))
  assert.equal(await sending, 0)
  assert.equal(pending.pending, true)
  assert.equal(writes().length, 0)
  assert.equal(offline.pending().length, 0)
  await reopen()
  assert.equal(offline.pending()[0].state, 'waiting')
  network = () => ok({ uid: 'bob' })
  assert.equal(await offline.sync(), 0)
  assert.equal(writes().length, 0)
})

test('failed writes leave the draft and previous journal intact, corrupt journals are never overwritten', async () => {
  await save([])
  const before = fs.readTextSync(record())
  let handedOff = false
  fs.rename = async () => { throw new Error('out of space') }
  try {
    await assert.rejects(save([], undefined, () => { handedOff = true }), /安全保存/)
  } finally {
    fs.rename = disk.promises.rename
  }
  assert.equal(handedOff, false)
  assert.equal(fs.readTextSync(record()), before)
  await assert.rejects(save([new DraftFile(join(folder, 'missing'), 'audio', 'audio/mp4')]))
  assert.equal(offline.pending().length, 1)
  disk.writeFileSync(record(), '{broken')
  await reopen()
  assert.match(offline.warning(), /原文件已保留/)
  await assert.rejects(save([]), /原文件已保留/)
  assert.equal(fs.readTextSync(record()), '{broken')
})

test('the outbox refuses overflow instead of evicting an unsynced note', async () => {
  for (let i = 0; i < 50; i++) await save([])
  const first = offline.pending()[0].key
  await assert.rejects(save([]), /队列已满/)
  await reopen()
  assert.equal(offline.pending().length, 50)
  assert.ok(offline.accepted(first))
})

test('old public draft is private after an offline restart and sync', async () => {
  await saveDraft({ ...draft(), isPublic: true }, undefined, () => true, user.uid)
  await reopen()
  assert.equal(offline.pending()[0].values.isPublic, false)
  network = online
  await offline.sync()
  assert.equal(JSON.parse(writes()[0].content).isPublic, false)
})

test('only an explicit missing memo allows a private fork, never a proxy failure or expired session', async () => {
  const publicEdit = () => saveDraft({ ...draft(), isPublic: true }, memo(), () => true, user.uid)
  for (const statusCode of [404, 401, 502]) {
    network = req => req.path === '/user/info' ? ok(user) : { statusCode, toString: () => 'not found' }
    const result = await publicEdit()
    assert.equal(await offline.sync(), 0)
    assert.equal(offline.pending()[0].state, 'blocked')
    assert.equal(await offline.confirm(result.memoId, 'conflict'), false)
    await offline.discard(result.memoId)
  }
  network = req => req.path === '/user/info' ? ok(user) : { statusCode: 200, toString: () => '{"code":3}' }
  const pending = await publicEdit()
  assert.equal(await offline.sync(), 0)
  assert.equal(offline.pending()[0].state, 'conflict')
  assert.equal(writes().length, 0)
  network = online
  assert.equal(await offline.confirm(pending.memoId, 'conflict'), true)
  assert.equal(writes()[0].method, 'POST')
  assert.equal(JSON.parse(writes()[0].content).isPublic, false)
})

test('cloneNote produces an independent typed copy preserving DraftFile instances without promises', () => {
  const file = new DraftFile('/tmp/a.jpg', 'a.jpg', 'image/jpeg', 'att-1', true)
  file.taskId = 'task-9'
  file.uploading = Promise.resolve('att-1')
  const original = {
    memoId: 'm1', uid: 'alice', content: 'orig', type: 'text', createdAt: 1, updatedAt: 2,
    tags: [{ tagId: 't1', name: 'work' }],
    attachments: [{ attachmentId: 'att-1', filename: 'a.jpg', url: '/a.jpg', type: 'image/jpeg', size: 10, createdAt: 1, properties: { width: 100, height: 200 } }],
    relations: [{ memoId: 'm0', uid: 'alice', content: 'rel', type: 'text', createdAt: 1, updatedAt: 1 }]
  }
  const source = {
    key: 'k1', created: 100, bytes: 10, state: 'waiting', hint: 'h', original,
    values: {
      content: 'body', source: 'https://example.test', isPublic: false, categoryId: 'c1',
      tags: ['t1'], relations: [original.relations[0]], files: [file]
    }
  }
  const copy = cloneNote(source)
  assert.notEqual(copy, source)
  assert.notEqual(copy.values, source.values)
  assert.notEqual(copy.values.tags, source.values.tags)
  assert.notEqual(copy.values.files[0], file)
  assert.ok(copy.values.files[0] instanceof DraftFile)
  assert.equal(copy.values.files[0].taskId, 'task-9')
  assert.equal(copy.values.files[0].uploading, undefined)
  assert.notEqual(copy.original, original)
  assert.notEqual(copy.original.attachments[0].properties, original.attachments[0].properties)
  copy.values.tags.push('mutated')
  copy.values.files[0].name = 'changed.jpg'
  copy.original.content = 'mutated'
  assert.deepEqual(source.values.tags, ['t1'])
  assert.equal(file.name, 'a.jpg')
  assert.equal(original.content, 'orig')
})

test('remember and copy use async fs primitives cleanly when available', async () => {
  const prev = { write: fs.write, fsync: fs.fsync, rename: fs.rename, stat: fs.stat }
  let asyncWrites = 0, asyncFsyncs = 0, asyncStats = 0
  fs.write = async (fd, buf) => { asyncWrites++; return disk.writeSync(fd, Buffer.from(buf)) }
  fs.fsync = async fd => { asyncFsyncs++; disk.fsyncSync(fd) }
  fs.rename = async (a, b) => disk.renameSync(a, b)
  fs.stat = async fd => { asyncStats++; return disk.fstatSync(fd) }
  try {
    offline.remember([memo('async-1', 100)])
    offline.remember([memo('async-2', 200)])
    await offline.writeQueue
    assert.equal(asyncWrites, 1)
    assert.equal(asyncFsyncs, 1)
    await reopen()
    assert.equal(offline.cached('async-1').memoId, 'async-1')
    assert.equal(offline.cached('async-2').memoId, 'async-2')

    const src = join(folder, 'async.jpg')
    disk.writeFileSync(src, 'bytes')
    const pending = await save([new DraftFile(src, 'async.jpg', 'image/jpeg')])
    assert.equal(pending.pending, true)
    assert.ok(asyncStats >= 2)
  } finally {
    fs.write = prev.write
    fs.fsync = prev.fsync
    fs.rename = prev.rename
    fs.stat = prev.stat
  }
})

test('async recent cache writes abort when epoch changes during logout/re-login', async () => {
  const prev = { write: fs.write, fsync: fs.fsync, rename: fs.rename }
  let releaseWrite
  let writeStarted
  const writing = new Promise(resolve => { writeStarted = resolve })
  fs.write = async (fd, buf) => {
    writeStarted()
    await new Promise(resolve => { releaseWrite = resolve })
    return disk.writeSync(fd, Buffer.from(buf))
  }
  fs.fsync = async fd => disk.fsyncSync(fd)
  fs.rename = async (a, b) => disk.renameSync(a, b)
  try {
    offline.remember([memo('stale-before-logout', 10)])
    await writing
    offline.close()
    const opening = reopen()
    releaseWrite()
    await opening
    await reopen()
    assert.equal(offline.cached('stale-before-logout'), undefined)
    const dir = join(folder, 'memos-alice')
    assert.equal(disk.readdirSync(dir).some(f => f.endsWith('.tmp')), false)
  } finally {
    fs.write = prev.write
    fs.fsync = prev.fsync
    fs.rename = prev.rename
  }
})

test('slow preflight cannot hold the editor open, 9 files keep all 21 durable checkpoints off sync fs', async () => {
  const gate = Promise.withResolvers()
  const path = join(folder, 'photo.jpg')
  disk.writeFileSync(path, 'bytes')
  const files = Array.from({ length: 9 }, () => new DraftFile(path, 'photo.jpg', 'image/jpeg'))
  let handedOff = false
  const replacements = []
  const original = { rename: fs.rename, renameSync: fs.renameSync, writeSync: fs.writeSync, fsyncSync: fs.fsyncSync }
  fs.rename = async (from, to) => {
    await disk.promises.rename(from, to)
    if (to === record()) replacements.push(JSON.parse(fs.readTextSync(to)).notes[0]?.state ?? 'removed')
  }
  fs.renameSync = fs.writeSync = fs.fsyncSync = () => assert.fail('synchronous file operation')
  network = req => req.path === '/user/info' ? gate.promise : online(req)
  try {
    const queued = await save(files, undefined, () => { handedOff = true })
    assert.ok(handedOff && queued.pending && disk.existsSync(record()))
    assert.equal(requests.length, 0)
    const sync = offline.sync()
    assert.equal(requests.length, 1)
    assert.equal(offline.pending().length, 1)
    gate.resolve(ok(user))
    assert.equal(await sync, 1)
    assert.deepEqual(replacements, ['waiting', ...Array(9).fill(['unknown', 'waiting']).flat(), 'unknown', 'removed'])
    const mutations = writes()
    assert.deepEqual(mutations.slice(0, 9).map(req => req.content.fields.clientRequestId),
      files.map((_, index) => queued.memoId + '-' + index))
    assert.equal(JSON.parse(mutations.at(-1).content).clientRequestId, queued.memoId)
  } finally { Object.assign(fs, original) }
})

test('late edit conflict keeps the local version across a restart and needs an explicit private fork', async () => {
  network = req => req.method === 'PUT' ? { statusCode: 409, toString: () => '{"code":409}' } : online(req)
  const note = await saveDraft({ ...draft(), isPublic: true }, memo(), () => true, user.uid)
  assert.equal(await offline.sync(), 0)
  await reopen()
  assert.equal(offline.pending()[0].state, 'conflict')
  assert.equal(await offline.sync(), 0)
  assert.equal(await offline.confirm(note.memoId, 'conflict'), true)
  const [put, post] = writes()
  assert.equal(JSON.parse(put.content).expectedUpdatedAt, 20)
  assert.equal(JSON.parse(post.content).clientRequestId, note.memoId)
  assert.equal(JSON.parse(post.content).isPublic, false)
})

test('lost reply keeps a stable request identity and closed-session POST is not repeated automatically', async () => {
  network = req => {
    if (req.method === 'POST') throw { code: 1007900993 }
    return online(req)
  }
  const note = await save([])
  assert.equal(await offline.sync(), 0)
  await reopen()
  assert.equal(await offline.sync(), 0)
  assert.equal(writes().length, 1)
  network = online
  assert.ok(await offline.confirm(note.memoId, 'unknown'))
  assert.deepEqual(writes().map(req => JSON.parse(req.content).clientRequestId), [note.memoId, note.memoId])
})

test('parallel saves, discard and a checkpoint share a single serial journal', async () => {
  const rows = await Promise.all(Array.from({ length: 5 }, () => save([])))
  const gate = Promise.withResolvers()
  const entered = Promise.withResolvers()
  network = req => {
    if (req.path === '/memos') {
      entered.resolve()
      return gate.promise
    }
    return online(req)
  }
  const flush = offline.sync()
  await entered.promise
  const [last] = await Promise.all([save([]), offline.discard(rows[1].memoId)])
  assert.equal(offline.pending().length, 5)
  gate.resolve(ok({ memo: memo('synced') }))
  assert.equal(await flush, 5)
  await reopen()
  assert.equal(offline.pending().length, 0)
  for (const row of [...rows, last]) assert.equal(offline.accepted(row.memoId), true)
  assert.equal(new Set(writes().map(r => JSON.parse(r.content).clientRequestId)).size, 5)
})

test('an unfinished OCR upload cannot block local save or cause a second upload', async () => {
  network = online
  const id = randomUUID()
  const path = join(folder, 'aimo-asset-' + id + '.jpg')
  disk.writeFileSync(path, 'photo')
  const file = new DraftFile(path, 'photo.jpg', 'image/jpeg', '', true)
  const uploading = Promise.withResolvers()
  file.uploading = uploading.promise
  const entry = await save([file])
  assert.ok(entry.pending)
  assert.equal(JSON.parse(fs.readTextSync(record())).notes[0].values.files[0].requestId, id)
  const sending = offline.sync()
  uploading.resolve('ocr-id')
  assert.equal(await sending, 1)
  assert.deepEqual(writes().map(r => r.path), ['/memos'])
  assert.deepEqual(JSON.parse(writes()[0].content).attachments, ['ocr-id'])
})

test('logout during a checkpoint aborts dispatch and cannot overwrite the new journal', async () => {
  const note = await save([])
  const gate = Promise.withResolvers()
  const started = Promise.withResolvers()
  const write = fs.write
  fs.write = async (...args) => {
    started.resolve()
    await gate.promise
    return write(...args)
  }
  try {
    network = online
    const sending = offline.sync()
    await started.promise
    const opening = reopen('bob')
    gate.resolve()
    await opening
    await sending
    assert.deepEqual(writes(), [])
    assert.equal(offline.pending().length, 0)
    await reopen()
    assert.equal(offline.pending()[0].key, note.memoId)
    assert.equal(offline.pending()[0].state, 'waiting')
  } finally { fs.write = write }
})

test('malformed nested queue entries cannot poison sync or overwrite a recoverable journal', async () => {
  await save([])
  const data = JSON.parse(fs.readTextSync(record()))
  delete data.notes[0].values.tags
  const damaged = JSON.stringify(data)
  disk.writeFileSync(record(), damaged)
  await reopen()
  assert.match(offline.warning(), /原文件已保留/)
  await assert.rejects(save([]), /原文件已保留/)
  assert.equal(fs.readTextSync(record()), damaged)
})

test('recent list bounds apply before handing large snapshots to the worker', async () => {
  offline.remember(['a', 'b'].map(id => ({ ...memo(id), content: '大'.repeat(810000) })))
  await offline.writeQueue
  assert.equal(offline.list(new MemoFilter()).length, 1)
  await reopen()
  assert.equal(offline.list(new MemoFilter()).length, 1)
})

test('startup cleanup never deletes a live attachment when a recovered draft reuses its path', async () => {
  const id = randomUUID()
  const path = join(folder, 'memos-alice', 'file-' + id + '-0')
  const src = join(folder, 'new.png')
  disk.writeFileSync(src, 'resumed')
  const unlink = fs.unlink
  const deleting = Promise.withResolvers()
  const release = Promise.withResolvers()
  fs.unlink = async target => {
    if (target === path) {
      deleting.resolve()
      await release.promise
    }
    return unlink(target)
  }
  try {
    disk.writeFileSync(path, 'interrupted')
    await reopen()
    await deleting.promise
    const queued = save([new DraftFile(src, 'new.png', 'image/png')], undefined, undefined, id)
    await new Promise(resolve => setImmediate(resolve))
    release.resolve()
    assert.ok((await queued).pending)
    await Promise.all(offline.cleaning.values())
    assert.equal(disk.readFileSync(path, 'utf8'), 'resumed')
  } finally {
    fs.unlink = unlink
    release.resolve()
  }
})

test('a full legacy journal leaves room for write-ahead state and acknowledgements', async () => {
  await save([])
  const data = JSON.parse(fs.readTextSync(record()))
  data.notes[0].values.content = ''
  data.notes[0].values.content = 'a'.repeat(4000000 - JSON.stringify(data).length)
  disk.writeFileSync(record(), JSON.stringify(data))
  await reopen()
  network = online
  assert.equal(await offline.sync(), 1)
  assert.equal(offline.pending().length, 0)
})

test('an explicit attachment conflict stays blocked and retains the file', async () => {
  const src = join(folder, 'new.png')
  disk.writeFileSync(src, 'image')
  await save([new DraftFile(src, 'new.png', 'image/png')])
  network = req => req.path === '/attachments/upload' ? { statusCode: 409, toString: () => '{"code":409}' } : online(req)
  assert.equal(await offline.sync(), 0)
  await reopen()
  const [note] = offline.pending()
  assert.equal(note.state, 'blocked')
  assert.match(note.hint, /附件/)
  assert.equal(disk.readFileSync(note.values.files[0].uri, 'utf8'), 'image')
  assert.equal(await offline.sync(), 0)
  assert.equal(writes().length, 1)
})

test('a private voice-only flash note survives restart, uploads first and syncs once', async () => {
  const src = join(folder, 'flash.wav')
  disk.writeFileSync(src, 'audio-fixture')
  const values = { ...draft([new DraftFile(src, 'flash.wav', 'audio/wav')]), content:'', tags:['语音闪记'] }
  await offline.save(user.uid, values, undefined, () => true)
  disk.unlinkSync(src)
  await reopen()
  assert.equal(offline.pending().length, 1)
  assert.equal(offline.pending()[0].values.content, '')
  network = online
  assert.equal(await offline.sync(), 1)
  assert.equal(await offline.sync(), 0)
  assert.deepEqual(writes().map(r => r.path), ['/attachments/upload', '/memos'])
  const body = JSON.parse(writes()[1].content)
  assert.equal(body.isPublic, false)
  assert.equal(body.type, 'audio')
  assert.equal(body.content, '')
  assert.deepEqual(body.tags, ['语音闪记'])
  assert.deepEqual(body.attachments, ['att'])
})
