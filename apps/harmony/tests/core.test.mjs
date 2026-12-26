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
const { Client } = await import(moduleUrl(clientSource + '\nexport {Client}'))

function setup() {
  let stored
  const requests = [], closed = [], deleted = [], copied = []
  globalThis.asset = {
    Tag: { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, ACCESSIBILITY: 4, CONFLICT_RESOLUTION: 5 },
    Accessibility: { DEVICE_UNLOCKED: 1 }, ConflictResolution: { OVERWRITE: 1 }, ReturnType: { ALL: 0 },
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
    copyFile: async (src, to) => copied.push([src, to]), unlink: async file => deleted.push(file)
  }
  const mock = { reply: async () => ({statusCode:200, toString: () => '{"code":0,"data":{"ok":true}}'}) }
  globalThis.rcp = {
    Request: class { constructor(url, method, headers) { Object.assign(this, { url, method, headers }) } },
    MultipartForm: class { constructor(fields) { this.fields = fields } },
    createSession: () => ({
      fetch: request => { requests.push(request); return mock.reply() },
      close: () => closed.push(true)
    })
  }
  const client = new Client()
  client.init('/cache', () => { mock.expired = true })
  return { client, mock, requests, closed, deleted, copied }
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

test('camera URIs and avatar paths upload a sandbox copy with the correct fields, even on failure', async () => {
  const {client, requests, mock, copied, deleted} = setup()
  await client.signIn('fixture')
  await client.upload('/attachments/upload', 'file://media/Photo/1', 'photo.jpg', 'image/jpeg')
  assert.equal(requests[0].content.fields.file.remoteFileName, 'photo.jpg')
  mock.reply = async () => { throw new Error() }
  await assert.rejects(client.upload('/user/avatar','/cache/x.jpg','ava.jpg','image/jpeg','avatar'), /检查网络/)
  assert.equal(requests[1].content.fields.avatar.contentType, 'image/jpeg')
  assert.deepEqual(copied, [[12, '/cache/aimo-upload-file'], [12, '/cache/aimo-upload-file']])
  assert.deepEqual(deleted, ['/cache/aimo-upload-file','/cache/aimo-upload-file'])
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
