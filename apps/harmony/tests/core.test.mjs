import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

function source(name) {
  return readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
}

function moduleUrl(src) {
  return 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(src)).toString('base64')
}

const { panes, Crease } = await import(moduleUrl(source('core/Layout')))
const discovery = moduleUrl(source('discover/Discovery'))
const protocol = moduleUrl(source('core/Protocol'))
const { decode, validMemoId, mediaUrl } = await import(protocol)
const { MemoFilter } = await import(moduleUrl(source('core/Models')))
const { memoListPath, appendPage, canLoad, currentTagNames } = await import(moduleUrl(source('core/Feed')
  .replace(/^import .* from '.\/Models'$/m, '')
  .replace("'../discover/Discovery'", "'" + discovery + "'")))

test('outer screen, unfolded, large landscape, split window, folded again', () => {
  const sizes = [360, 599, 600, 720, 800, 1079, 1080, 1300, 580, 360]
  const layouts = sizes.map(w => panes(w, 740, []))
  assert.deepEqual(layouts.map(x => x.rail ? 3 : x.split ? 2 : 1), [1,1,2,2,2,2,3,3,1,1])
  assert.deepEqual(layouts.at(-1), layouts[0])
  assert.equal(panes(NaN, 600, []).split, false)
  for (let w = 600; w < 2300; w++) {
    const { list, gap, rail } = panes(w, 360, [])
    assert.ok(list >= 272 && list <= 420)
    assert.ok(w - list - gap - rail >= 320)
  }
})

test('vertical and tabletop folds reserve the crease plus padding on both sides', () => {
  const inner = panes(820, 760, [new Crease(400, 0, 20, 760)])
  assert.equal(inner.list + inner.rail, 396)
  assert.equal(inner.list + inner.gap, 424)
  const large = panes(1250, 820, [new Crease(600, 0, 30, 820)])
  assert.equal(large.rail + large.list, 596)
  assert.ok(large.rail > 0)
  const table = panes(700, 800, [new Crease(0, 380, 700, 30)])
  assert.equal(table.stacked, true)
  assert.equal(table.list + table.gap, 414)
  const compact = panes(350, 400, [new Crease(0, 380, 700, 30)])
  assert.equal(compact.split, false)
})

test('a crease outside a split window never steals width or height', () => {
  const outside = [new Crease(-35, 0, 8, 880), new Crease(700, 0, 20, 880), new Crease(300, 900, 5, 680)]
  assert.deepEqual(panes(680, 760, outside), panes(680, 760, []))
})

test('listing sends repeated tag names, local inclusive dates, category and sort direction', () => {
  const filter = Object.assign(new MemoFilter(), {
    startDate: '2026-02-28', endDate: '2026-03-01', categoryId: '__uncategorized__',
    tagIds: ['t1','t2'], tagNames: ['生活', '咖啡 & 茶,水'], sortBy: 'updatedAt', sortOrder: 'asc'
  })
  const params = new URL(memoListPath(filter, 3), 'https://example.test').searchParams
  assert.deepEqual(params.getAll('tags'), filter.tagNames)
  assert.equal(params.get('categoryId'), filter.categoryId)
  assert.equal(+params.get('startDate'), new Date(2026, 1, 28).getTime())
  assert.equal(+params.get('endDate'), new Date(2026, 2, 2).getTime() - 1)
  assert.equal(params.get('page'), '3')
  assert.equal(params.get('sortBy'), 'updatedAt')
  assert.equal(params.get('sortOrder'), 'asc')
  assert.equal(memoListPath(new MemoFilter(), 1), '/memos?page=1&limit=20&sortBy=createdAt&sortOrder=desc')
})

test('renamed and deleted tags cannot be recreated by a stale stored filter', () => {
  const filter = Object.assign(new MemoFilter(), { tagIds: ['a'], tagNames: ['old'] })
  const names = currentTagNames(filter.tagIds, [{ tagId: 'a', name: 'new' }])
  assert.deepEqual(names, ['new'])
  assert.match(memoListPath(filter, 1, names), /tags=new$/)
  assert.deepEqual(currentTagNames(['deleted'], []), [])
})

test('pagination merges overlaps after a simultaneous insert and terminates on empty responses', () => {
  const a = { memoId: 'a' }, b = { memoId: 'b' }
  const page = { items: [a, b, b], pagination: { totalPages: 2 } }
  assert.deepEqual(appendPage([a], page), [a, b])
  assert.equal(canLoad(page, 1), true)
  assert.equal(canLoad(page, 2), false)
  assert.equal(canLoad({ items: [], pagination: { totalPages: 90 } }, 2), false)
})

test('HTTP failures and Aimo v1 session errors expire credentials, ordinary errors do not', () => {
  let count = 0
  const expired = () => count++
  assert.throws(() => decode(401, '', expired), /登录/)
  for (const code of [4, 1003, 1004, 1005]) {
    assert.throws(() => decode(200, JSON.stringify({ code }), expired), /过期/)
  }
  assert.throws(() => decode(200, '{"code":1002,"msg":"密码错误"}', expired), /密码错误/)
  assert.throws(() => decode(502, '<html>', expired), /502/)
  assert.throws(() => decode(200, '{}', expired), /解析/)
  assert.equal(count, 5)
  assert.deepEqual(decode(200, '{"code":0,"data":{"uid":"u"}}', expired), {uid:'u'})
})

test('only supported media locations and well formed notification IDs are accepted', () => {
  assert.equal(mediaUrl('attachments/photo.jpg'), 'https://m.aimo.plus/attachments/photo.jpg')
  assert.equal(mediaUrl('https://media.example.test/x?a=1'), 'https://media.example.test/x?a=1')
  assert.equal(mediaUrl('//other.example.test'), '')
  assert.equal(mediaUrl('file:///private/file'), '')
  assert.equal(validMemoId('memo_01-xyz'), true)
  assert.equal(validMemoId('../auth'), false)
  assert.equal(validMemoId('memo?token=x'), false)
})

// Load the production client with in-memory kit implementations, no account or network required.
const clientSource = source('core/Api').replace(/^import .* from '@kit.*'$/gm, '')
  .replace("'./Protocol'", "'" + protocol + "'")
const { Client, Unreachable, RequestCanceled, classifyRcpError, readStoredSession, readStoredSessionSync } =
  await import(moduleUrl(clientSource + '\nexport {Client}'))
const { MemCache } = await import(moduleUrl(source('core/Cache')))
const imageUtilSource = source('core/ImageUtil').replace(/^import .* from '@kit.*'$/gm, '')
const { computePhotoScale } = await import(moduleUrl(imageUtilSource))

function setup() {
  let stored, signedOutFile = false
  const requests = [], sessions = [], closed = [], canceled = [], deleted = [], copied = []
  globalThis.asset = {
    Tag: { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, ACCESSIBILITY: 4, CONFLICT_RESOLUTION: 5 },
    Accessibility: { DEVICE_POWERED_ON: 0, DEVICE_FIRST_UNLOCKED: 1, DEVICE_UNLOCKED: 2 },
    ConflictResolution: { OVERWRITE: 1 }, ReturnType: { ALL: 0 },
    ErrorCode: { NOT_FOUND: 24000002 },
    query: async () => stored ? [stored] : [], add: async data => { stored = data },
    remove: async () => { stored = undefined }
  }
  globalThis.util = {
    TextEncoder: {create: () => ({encodeInto: value => new TextEncoder().encode(value)})},
    TextDecoder: {create: () => ({decodeToString: value => new TextDecoder().decode(value)})},
    generateRandomUUID: () => 'file'
  }
  globalThis.fs = {
    OpenMode: {READ_ONLY: 0}, open: async () => ({fd: 12}), close: async () => {},
    accessSync: path => signedOutFile && path.endsWith('/session-signed-out'),
    copyFile: async (src, to) => copied.push([src, to]), unlink: async file => deleted.push(file)
  }
  const mock = { reply: async () => ({statusCode:200, toString: () => '{"code":0,"data":{"ok":true}}'}) }
  globalThis.rcp = {
    Request: class { constructor(url, method, headers) { Object.assign(this, { url, method, headers }) } },
    MultipartForm: class { constructor(fields) { this.fields = fields } },
    createSession: () => {
      const id = sessions.length + 1
      const session = {
        id,
        fetch: request => { requests.push(request); return mock.reply(request, session) },
        cancel: request => canceled.push(request),
        close: () => closed.push(id)
      }
      sessions.push(session)
      return session
    }
  }
  const client = new Client()
  client.init('/cache', () => { mock.expired = true })
  return {
    client, mock, requests, sessions, closed, canceled, deleted, copied,
    getStored: () => stored,
    setStored: value => { stored = value },
    setSignedOutFile: value => { signedOutFile = value }
  }
}

test('session restore, bearer authorization and logout never send credentials on login', async () => {
  const {client, requests, closed} = setup()
  assert.equal(await client.restore(), false)
  await client.post('/auth/login', {email:'sample@example.test'})
  assert.equal(requests[0].headers.authorization, undefined)
  await client.signIn('fixture')
  const resumed = new Client()
  assert.equal(await resumed.restore(), true)
  await resumed.get('/user/info')
  assert.equal(requests[1].headers.authorization, 'Bearer fixture')
  assert.equal(requests[1].configuration.transfer.autoRedirect, false)
  await resumed.clear()
  client.closeSession()
  await assert.rejects(() => resumed.get('/memos'), /登录/)
  assert.equal(await new Client().restore(), false)
  assert.equal(closed.length, 2)
})

test('empty native stores stay signed out, locked stores can retry without clearing credentials', async () => {
  const { client } = setup()
  globalThis.asset.query = async () => [new Map()]
  assert.equal(await client.restore(), false)
  globalThis.asset.query = async () => { throw { code: 24000004 } }
  await assert.rejects(client.restore(), /解锁/)
  globalThis.asset.query = undefined
  assert.equal(await client.restore(), false)
  globalThis.asset.add = async () => { throw new Error() }
  await assert.rejects(client.signIn('fixture'), /无法安全/)
  await assert.rejects(client.get('/memos'), /登录/)
})

test('a delayed 401 cannot evict a second user', async () => {
  const {client, mock} = setup()
  await client.signIn('old')
  let release
  mock.reply = () => new Promise(resolve => { release = resolve })
  const stale = client.get('/memos')
  await client.clear()
  await client.signIn('new')
  release({statusCode:401, toString: () => ''})
  await assert.rejects(stale, /会话已切换/)
  assert.equal(mock.expired, undefined)
})

test('picker URIs copy into sandbox and clean up while direct sandbox paths upload in place', async () => {
  const {client, requests, mock, copied, deleted} = setup()
  await client.signIn('fixture')
  await client.upload('/attachments/upload', 'file://media/Photo/1', 'photo.jpg', 'image/jpeg')
  assert.equal(requests[0].content.fields.file.remoteFileName, 'photo.jpg')
  assert.equal(requests[0].content.fields.file.contentOrPath, '/cache/aimo-upload-file')
  mock.reply = async () => { throw new Error() }
  await assert.rejects(client.upload('/attachments/upload', 'file://media/Photo/2', 'fail.jpg', 'image/jpeg'), /检查网络/)
  await assert.rejects(client.upload('/user/avatar','/cache/x.jpg','ava.jpg','image/jpeg','avatar'), /检查网络/)
  assert.equal(requests[2].content.fields.avatar.contentType, 'image/jpeg')
  assert.equal(requests[2].content.fields.avatar.contentOrPath, '/cache/x.jpg')
  assert.deepEqual(copied, [[12, '/cache/aimo-upload-file'], [12, '/cache/aimo-upload-file']])
  assert.deepEqual(deleted, ['/cache/aimo-upload-file', '/cache/aimo-upload-file'])
})

test('bindProfile preserves avatar for fast cold-start restore', async () => {
  const { client, getStored, setSignedOutFile } = setup()
  await client.signIn('fixture')
  assert.equal(getStored().get(globalThis.asset.Tag.ACCESSIBILITY), globalThis.asset.Accessibility.DEVICE_FIRST_UNLOCKED)
  await client.bindProfile({ uid: 'u1', nickname: 'Alice', email: 'a@example.test', avatar: 'https://m.aimo.plus/ava.png' })
  const next = new Client()
  assert.equal(await next.restore(), true)
  assert.deepEqual(next.restoredUser(), {
    uid: 'u1', nickname: 'Alice', email: 'a@example.test', avatar: 'https://m.aimo.plus/ava.png'
  })
  assert.deepEqual(await readStoredSession('/files'), {
    state: 'authenticated',
    session: { token: 'fixture', uid: 'u1' }
  })
  setSignedOutFile(true)
  assert.deepEqual(await readStoredSession('/files'), { state: 'signed_out' })
  setSignedOutFile(false)
  globalThis.asset.query = async () => { throw { code: 24000005 } }
  assert.deepEqual(await readStoredSession('/files'), { state: 'unavailable' })
})

test('restore upgrades legacy DEVICE_UNLOCKED sessions to DEVICE_FIRST_UNLOCKED for background widgets', async () => {
  const { client, getStored, setStored } = setup()
  const legacy = new Map()
  legacy.set(globalThis.asset.Tag.SECRET, new TextEncoder().encode(JSON.stringify({
    token: 'tok', user: { uid: 'u9', nickname: 'Bob', email: 'b@example.test' }
  })))
  legacy.set(globalThis.asset.Tag.ACCESSIBILITY, globalThis.asset.Accessibility.DEVICE_UNLOCKED)
  setStored(legacy)
  assert.equal(await client.restore(), true)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(getStored().get(globalThis.asset.Tag.ACCESSIBILITY), globalThis.asset.Accessibility.DEVICE_FIRST_UNLOCKED)
})

test('computePhotoScale preserves OCR width on scrolling screenshots while capping normal photos at 2048', () => {
  const normal = computePhotoScale(4000, 3000)
  assert.equal(normal, 2048 / 4000)
  assert.equal(computePhotoScale(1600, 1200), 1)

  const longShot = computePhotoScale(1260, 12000)
  const expectedLong = Math.min(1, 1440 / 1260, Math.sqrt(8000000 / (1260 * 12000)))
  assert.equal(longShot, expectedLong)
  assert.ok(Math.round(1260 * longShot) >= 900, 'scrolling screenshot width stays readable for OCR')
  assert.ok(Math.round(1260 * longShot) * Math.round(12000 * longShot) <= 8100000, 'pixel budget stays <= 8MP')

  const wideShort = computePhotoScale(2000, 10000)
  assert.ok(2000 * wideShort <= 1440 + 1)
})

test('mobile sign-in exchanges its proof without sending a stale session', async () => {
  const {client, requests} = setup()
  await client.signIn('fixture')
  await client.post('/auth/oidc/mobile-exchange',{ code:'12345678', verifier:'v' })
  assert.equal(requests[0].headers.authorization,undefined)
  assert.ok(requests[0].url.endsWith('/api/v1/auth/oidc/mobile-exchange'))
})

test('entry ability respects the system rotation lock switch', () => {
  const manifest = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8')).module
  const ability = manifest.abilities.find(a => a.name === manifest.mainElement)
  assert.equal(ability.orientation, 'auto_rotation_restricted')
})

test('classifyRcpError distinguishes cancellation, network errors, TLS failures, and other RCP errors', () => {
  assert.ok(classifyRcpError({ code: 1007900992 }) instanceof RequestCanceled)
  for (const code of [1007900005, 1007900006, 1007900007, 1007900028, 1007900052,
    1007900055, 1007900056, 1007900065, 1007900092, 1007900986]) {
    assert.ok(classifyRcpError({ code }) instanceof Unreachable)
  }
  assert.ok(classifyRcpError(new Error('no code')) instanceof Unreachable)
  for (const code of [1007900035, 1007900058, 1007900059, 1007900060, 1007900077, 1007900090]) {
    const err = classifyRcpError({ code })
    assert.equal(err instanceof Unreachable, false)
    assert.match(err.message, /安全连接校验失败/)
  }
  const other = classifyRcpError({ code: 1007900123 })
  assert.equal(other instanceof Unreachable, false)
  assert.equal(other instanceof RequestCanceled, false)
  assert.match(other.message, /网络请求失败/)
})

test('rcp session is reused across requests, recreated on closed session or repeated timeouts, and supports cancellable download', async () => {
  const { client, mock, requests, sessions, closed, canceled } = setup()
  await client.signIn('fixture')
  await client.get('/memos')
  await client.get('/tags')
  assert.equal(sessions.length, 1)
  assert.equal(closed.length, 0)

  // Session closed (1007900993) resets and retries once transparently.
  let closedOnce = false
  mock.reply = async () => {
    if (!closedOnce) {
      closedOnce = true
      throw { code: 1007900993 }
    }
    return { statusCode: 200, toString: () => '{"code":0,"data":{"ok":true}}' }
  }
  await client.get('/memos')
  assert.equal(sessions.length, 2)
  assert.equal(closed.length, 1)

  // Two consecutive 1007900028 timeouts reset the session.
  mock.reply = async () => { throw { code: 1007900028 } }
  await assert.rejects(client.get('/memos'), Unreachable)
  assert.equal(closed.length, 1)
  await assert.rejects(client.get('/memos'), Unreachable)
  assert.equal(closed.length, 2)

  // Download uses its own session so download timeouts never close the API session.
  mock.reply = async () => ({ statusCode: 200, toString: () => '{"code":0,"data":{"ok":true}}' })
  await client.get('/memos')
  const apiSessionId = sessions.at(-1).id
  assert.equal(closed.includes(apiSessionId), false)

  let rejectDownload
  mock.reply = (req) => new Promise((_res, rej) => { rejectDownload = () => rej({ code: 1007900992 }) })
  const handle = client.download('https://m.aimo.plus/a.bin', '/cache/a.bin', 5000)
  const dlSessionId = sessions.at(-1).id
  assert.notEqual(dlSessionId, apiSessionId)
  const dlReq = requests.at(-1)
  assert.deepEqual(dlReq.destination, { kind: 'file', file: '/cache/a.bin' })
  assert.equal(dlReq.configuration.transfer.autoRedirect, true)
  assert.equal(dlReq.configuration.transfer.timeout.transferMs, 5000)
  handle.cancel()
  assert.equal(canceled.at(-1), dlReq)
  rejectDownload()
  await assert.rejects(handle.promise, RequestCanceled)

  // Two consecutive download timeouts reset only downloadSession, leaving apiSession intact.
  mock.reply = async () => { throw { code: 1007900028 } }
  await assert.rejects(client.download('https://m.aimo.plus/b.bin', '/cache/b.bin').promise, Unreachable)
  await assert.rejects(client.download('https://m.aimo.plus/c.bin', '/cache/c.bin').promise, Unreachable)
  assert.equal(closed.includes(dlSessionId), true)
  assert.equal(closed.includes(apiSessionId), false)

  // closeSession() closes both API and download sessions.
  mock.reply = async () => ({ statusCode: 200, toString: () => '' })
  await client.download('https://m.aimo.plus/d.bin', '/cache/d.bin').promise
  const dlSession2 = sessions.at(-1).id
  client.closeSession()
  assert.equal(closed.includes(apiSessionId), true)
  assert.equal(closed.includes(dlSession2), true)
})

test('MemCache scopes by owner, honors TTL, supports prefix invalidation and clear', async () => {
  const cache = new MemCache()
  cache.setOwner('u1')
  cache.set('tags:all', ['a', 'b'], 60000)
  cache.set('tags:top', ['a'], 60000)
  cache.set('cats:all', ['c'], 60000)
  cache.set('short', 42, 10)
  assert.deepEqual(cache.get('tags:all'), ['a', 'b'])
  cache.invalidate('tags:')
  assert.equal(cache.get('tags:all'), undefined)
  assert.equal(cache.get('tags:top'), undefined)
  assert.deepEqual(cache.get('cats:all'), ['c'])
  await new Promise(r => setTimeout(r, 20))
  assert.equal(cache.get('short'), undefined)
  cache.setOwner('u1')
  assert.deepEqual(cache.get('cats:all'), ['c'])
  cache.setOwner('u2')
  assert.equal(cache.get('cats:all'), undefined)
  cache.set('k', 'v', 60000)
  cache.clear()
  assert.equal(cache.get('k'), undefined)
})

test('AudioPlayer serializes native ops, ignores stale callbacks, guards createAVPlayer leaks, resets on completed, and stops when toggled while loading', async () => {
  const storage = new Map()
  const prevAppStorage = globalThis.AppStorage
  const prevMedia = globalThis.media
  const prevAudio = globalThis.audio
  globalThis.AppStorage = { setOrCreate: (k, v) => storage.set(k, v) }
  globalThis.audio = { InterruptHint: { INTERRUPT_HINT_PAUSE: 1, INTERRUPT_HINT_STOP: 2 } }
  const created = []
  let activeOps = 0
  let maxConcurrentOps = 0
  let releaseCreate = null
  let createStarted = null
  const makePlayer = (id) => {
    const listeners = {}
    let urlVal = ''
    const p = {
      id,
      state: 'idle',
      events: [],
      on: (ev, fn) => { listeners[ev] = fn },
      emit: (ev, arg) => listeners[ev]?.(arg),
      get url() { return urlVal },
      set url(v) {
        urlVal = v
        p.events.push('url:' + v)
        p.state = 'initialized'
      },
      prepare: async () => {
        activeOps++; maxConcurrentOps = Math.max(maxConcurrentOps, activeOps)
        p.events.push('prepare')
        await new Promise(r => setTimeout(r, 5))
        p.state = 'prepared'
        activeOps--
      },
      play: async () => {
        activeOps++; maxConcurrentOps = Math.max(maxConcurrentOps, activeOps)
        p.events.push('play')
        await new Promise(r => setTimeout(r, 5))
        p.state = 'playing'
        activeOps--
      },
      pause: async () => {
        activeOps++; maxConcurrentOps = Math.max(maxConcurrentOps, activeOps)
        p.events.push('pause')
        p.state = 'paused'
        activeOps--
      },
      reset: async () => {
        activeOps++; maxConcurrentOps = Math.max(maxConcurrentOps, activeOps)
        p.events.push('reset')
        await new Promise(r => setTimeout(r, 5))
        if (p.failReset) { p.state = 'error'; activeOps--; throw new Error('reset failed') }
        p.state = 'idle'
        activeOps--
      },
      release: async () => {
        activeOps++; maxConcurrentOps = Math.max(maxConcurrentOps, activeOps)
        p.events.push('release')
        p.state = 'released'
        activeOps--
      }
    }
    created.push(p)
    return p
  }
  globalThis.media = {
    createAVPlayer: async () => {
      if (createStarted) {
        const notify = createStarted
        createStarted = null
        notify()
      }
      if (releaseCreate) {
        const wait = releaseCreate
        releaseCreate = null
        await wait
      }
      return makePlayer(created.length + 1)
    }
  }
  const audioSrc = source('core/AudioPlayer')
    .replace("import('@ohos.multimedia.media')", 'Promise.resolve({default: media})')
    .replace("import('@ohos.multimedia.audio')", 'Promise.resolve({default: audio})')
    .replace(/^import .* from '@kit.*'$/gm, '')
    .replace(/^import .* from '\.\/Api'$/gm, 'const api = { get: async () => ({ url: "https://m.aimo.plus/fresh.m4a" }) }')
    .replace(/^import .* from '\.\/Models'$/gm, '')
    .replace("'./Protocol'", "'" + protocol + "'")
  const { audioPlayer } = await import(moduleUrl('const canIUse = () => true\n' + audioSrc))
  try {
    // 1. release() while createAVPlayer() is pending immediately releases the leaked instance.
    let unblockCreate
    const creating = new Promise(r => { createStarted = r })
    releaseCreate = new Promise(r => { unblockCreate = r })
    const pPending = audioPlayer.toggle('a1', 'https://m.aimo.plus/a1.m4a')
    await creating
    audioPlayer.release()
    unblockCreate()
    await pPending
    assert.equal(created.length, 1)
    assert.equal(created[0].state, 'released')
    assert.equal(storage.get('audio.state'), 'idle')

    // 2. Toggle while loading cancels/stops instead of restarting.
    const t1 = audioPlayer.toggle('a2', 'https://m.aimo.plus/a2.m4a')
    assert.equal(storage.get('audio.activeId'), 'a2')
    assert.equal(storage.get('audio.state'), 'loading')
    await audioPlayer.toggle('a2', 'https://m.aimo.plus/a2.m4a')
    await t1
    assert.equal(storage.get('audio.activeId'), '')
    assert.equal(storage.get('audio.state'), 'idle')

    // 3. Normal playback -> completed resets player to release decoder buffers.
    await audioPlayer.toggle('a3', 'https://m.aimo.plus/a3.m4a')
    const player = created.at(-1)
    player.emit('stateChange', 'playing')
    assert.equal(storage.get('audio.state'), 'playing')
    player.emit('stateChange', 'completed')
    assert.equal(storage.get('audio.state'), 'idle')
    await new Promise(r => setTimeout(r, 20))
    assert.equal(player.events.at(-1), 'reset')

    // 4. Stale error callback after boundToken cleared is ignored.
    player.emit('error')
    assert.equal(storage.get('audio.state'), 'idle')

    // 5. Reset failure / error state releases and recreates AVPlayer.
    player.state = 'playing'
    player.failReset = true
    await audioPlayer.toggle('a4', 'https://m.aimo.plus/a4.m4a')
    assert.equal(player.state, 'released')
    assert.equal(created.length, 3)
    assert.equal(maxConcurrentOps, 1)
    const resumed = created.at(-1)
    resumed.state = 'playing'
    resumed.emit('stateChange', 'playing')
    resumed.emit('audioInterrupt', { hintType: 0 })
    assert.equal(storage.get('audio.state'), 'playing')
    resumed.emit('audioInterrupt', { hintType: globalThis.audio.InterruptHint.INTERRUPT_HINT_PAUSE })
    assert.equal(storage.get('audio.state'), 'paused')
    audioPlayer.release()
    await new Promise(r => setTimeout(r, 10))
  } finally {
    globalThis.AppStorage = prevAppStorage
    globalThis.media = prevMedia
    globalThis.audio = prevAudio
  }
})

test('the first widget frame respects the same account and logout barrier as asynchronous lookup', async () => {
  const { client, getStored, setSignedOutFile } = setup()
  const folder = '/test'
  asset.querySync = () => getStored() ? [getStored()] : []
  assert.equal(readStoredSessionSync(folder).state, 'signed_out')
  await client.signIn('mock')
  await client.bindProfile({ uid: 'A' })
  assert.equal(readStoredSessionSync(folder).session.uid, 'A')
  assert.deepEqual(readStoredSessionSync(folder), await readStoredSession(folder))
  setSignedOutFile(true)
  assert.equal(readStoredSessionSync(folder).state, 'signed_out')
  setSignedOutFile(false)
  asset.querySync = () => { throw new Error('locked') }
  assert.equal(readStoredSessionSync(folder).state, 'unavailable')
})

test('a closed session never silently retries a mutation', async () => {
  const { client, mock, requests } = setup()
  await client.signIn('fixture')
  mock.reply = async () => { throw { code: 1007900993 } }
  for (const method of ['post', 'put', 'patch', 'delete']) {
    await assert.rejects(client[method]('/memos'))
  }
  await assert.rejects(client.upload('/attachments/upload', '/private/x', 'f', 'image/jpeg'))
  assert.deepEqual(requests.map(req => req.method), ['POST', 'PUT', 'PATCH', 'DELETE', 'POST'])
})

test('the app filing is optional during review and links to the MIIT registry when present', () => {
  const settings = source('account/Settings')
  const number = settings.match(/const APP_ICP_NUMBER: string = '([^']*)'/)?.[1]
  assert.equal(typeof number, 'string')
  if (number) assert.match(number, /^京ICP备\d+号-\d+A$/)
  assert.match(settings, /if \(APP_ICP_NUMBER\.length > 0\) \{\s+Column[^]*?Text\(APP_ICP_NUMBER\)/)
  assert.ok(settings.includes("this.open('https://beian.miit.gov.cn/')"))
  assert.equal(settings.match(/this\.filingInfo\(\)/g)?.length, 2)
})
