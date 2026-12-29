import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8')
const widget = name => read('ets/widget/' + name + '.ets')
const protocol = read('ets/core/Protocol.ets')
const ctx = { filesDir: '/files' }

async function fixture() {
  // Load the actual provider, protocol decoder and application code with stand-ins for the OS and network.
  const native = [protocol, read('ets/core/Cache.ets'), read('ets/discover/Featured.ets'),
    widget('WidgetData'), widget('WidgetSync'), widget('AimoFormAbility')]
    .map(src => src.replace(/^import[\s\S]*?from ['"][^'"]+['"]\s*$/gm, ''))
    .join('\n')
  const mocks = `
    export const env = {
      today: '2026-12-26',
      store: {},
      gskv: true,
      stores: [],
      lock: { tail: Promise.resolve() },
      signedOut: false,
      auth: { state: 'authenticated', session: { token: 'tok-a', uid: 'a' } },
      forms: [{ formId: 'one', moduleName: 'entry', formName: 'AimoDaily', dimension: 3 }],
      calls: [],
      extCalls: [],
      extSessionsClosed: 0,
      updates: [],
      load: async path => ({items: path.endsWith('on-this-day')
        ? [{ memoId: 'old_1', content: '去年今天去西湖散步', createdAt: Date.UTC(2025, 11, 26), year: 2025 }]
        : [
          { memoId: 'm_1', content: '把咖啡粉从 18 克减少到 16 克', createdAt: Date.UTC(2026, 11, 21), nickname: 'PRIVATE NAME' },
          { memoId: 'm-2', content: '' },
          { memoId: '../bad-path', content: 'BAD' }
        ]
      }),
      extReply: async (path, headers) => {
        const data = await env.load(path)
        return { statusCode: 200, toString: () => JSON.stringify({ code: 0, data }) }
      }
    }
    function dayKey() { return env.today }
    function isSessionSignedOut() { return env.signedOut }
    async function readStoredSession() { return readStoredSessionSync() }
    function readStoredSessionSync() {
      if (env.signedOut) return { state: 'signed_out' }
      return env.auth
    }
    const api = {get(path) { env.calls.push(path); return env.load(path) }}
    const rcp = {
      Request: class { constructor(url, method, headers) { Object.assign(this, { url, method, headers }) } },
      createSession: () => ({
        fetch: async req => {
          const path = req.url.replace(BASE_URL, '')
          env.extCalls.push({ path, auth: req.headers.authorization })
          return env.extReply(path, req.headers)
        },
        close: () => { env.extSessionsClosed++ }
      })
    }
    const util = { generateRandomUUID: () => crypto.randomUUID() }
    const fs = {
      OpenMode: { CREATE: 1, READ_WRITE: 2 },
      open: async () => {
        let unlock
        return {
          lock: async exclusive => {
            if (!exclusive) throw new Error('need exclusive lock')
            const previous = env.lock.tail
            env.lock.tail = new Promise(resolve => { unlock = resolve })
            await previous
          },
          unlock: () => unlock()
        }
      },
      close: async () => {}
    }
    const preferences = {
      StorageType: { GSKV: 1 },
      isStorageTypeSupported: type => env.gskv && type === 1,
      getPreferencesSync: (_context, options) => {
        env.stores.push(options)
        return {
          getAllSync: () => ({ ...env.store }),
          getSync: (k, def) => (k in env.store ? env.store[k] : def),
          putSync: (k, value) => { env.store[k] = value },
          deleteSync: (k) => { delete env.store[k] }
        }
      }
    }
    class FormExtensionAbility { context = { filesDir: '/files' } }
    const formInfo = {
      FormState: { READY: 0 },
      FormParam: { DIMENSION_KEY: 'ohos.extra.param.key.form_dimension', IDENTITY_KEY: 'ohos.extra.param.key.form_identity' }
    }
    const formBindingData = { createFormBindingData: data => data }
    const formProvider = {
      getPublishedRunningFormInfos: async () => env.enumerate ? env.enumerate() : env.forms,
      updateForm: async (id, data) => {
        if (id === 'removed') throw new Error('no longer installed')
        if (env.beforeUpdate) await env.beforeUpdate(id, data)
        env.updates.push({id, data})
      }
    }
  `
  const src = mocks + stripTypeScriptTypes(native) + "\nmemCache.setOwner('a')"
  return import('data:text/javascript;base64,' + Buffer.from(src).toString('base64') + '#' + crypto.randomUUID())
}

const flush = () => new Promise(resolve => setTimeout(resolve, 15))

test('AimoDaily declares native card sizes, passive refresh schedule, network wake, and review actions', () => {
  const { module } = JSON.parse(read('module.json5'))
  const ability = module.extensionAbilities.find(a => a.type === 'form')
  assert.equal(ability.metadata[0].name, 'ohos.extension.form')
  assert.equal(ability.srcEntry, './ets/widget/AimoFormAbility.ets')
  const file = ability.metadata[0].resource.slice('$profile:'.length)
  const [card] = JSON.parse(read('resources/base/profile/' + file + '.json')).forms
  assert.equal(card.name, 'AimoDaily')
  assert.deepEqual(card.supportDimensions, ['2*2', '2*4', '4*4'])
  assert.ok(card.updateEnabled && card.scheduledUpdateTime && !card.updateDuration)
  assert.ok(card.multiScheduledUpdateTime && card.multiScheduledUpdateTime.includes('00:05'))
  assert.deepEqual(card.conditionUpdate, ['network'])
  const source = read(card.src)
  for (const action of ['compose', 'insights', 'memo', 'review']) assert.ok(source.includes("'" + action + "'"))
  assert.match(source, /aimoTarget: target, aimoMemoId: memoId/)
  assert.match(source, /Swiper\(this\.swiperController\)/)
  assert.match(source, /\.vertical\(true\)/)
  assert.match(source, /\.autoPlay\(/)
  assert.match(source, /\.disableSwipe\(false\)/)
  assert.match(source, /showNext\(\)/)
  assert.match(source, /showPrevious\(\)/)
})

test('cards sync note previews for daily picks and on-this-day with validated memoIds only', async () => {
  const { default: Ability, refreshWidgets, memCache, env } = await fixture()
  memCache.setOwner('test-owner')
  env.forms.push({ ...env.forms[0], formId: 'removed' }, { ...env.forms[0], formId: 'two', dimension: 4 },
    { ...env.forms[0], formId: 'foreign', formName: 'AnotherCard' })
  await Promise.all([refreshWidgets(ctx, 'test-owner'), refreshWidgets(ctx, 'test-owner')])
  assert.deepEqual(env.calls, ['/insights/daily-recommendations', '/insights/on-this-day'])
  assert.deepEqual(env.updates.slice(-2).map(u => u.id), ['one', 'two'])
  assert.ok(env.stores.length > 0)
  assert.ok(env.stores.every(options => options.name !== 'aimo_widget' && options.storageType === 1))
  env.auth = { state: 'authenticated', session: { token: 'tok-owner', uid: 'test-owner' } }
  const data = new Ability().onAddForm({ parameters: { 'ohos.extra.param.key.form_dimension': 4, 'ohos.extra.param.key.form_identity': 'two' } })
  assert.equal(data.dim, 4)
  assert.equal(data.synced, true)
  assert.equal(data.picks, '2')
  assert.equal(data.pickId, 'm_1')
  assert.equal(data.pickNotes[0].text, '把咖啡粉从 18 克减少到 16 克')
  assert.equal(data.pickNotes[1].text, '附件笔记')
  assert.equal(data.history, '1')
  assert.equal(data.historyId, 'old_1')
  assert.equal(data.historyNotes[0].badge, '往年今日')
  assert.equal(data.historyNotes[0].date, '2025年')
  assert.equal(data.historyNotes[0].text, '去年今天去西湖散步')
  assert.doesNotMatch(JSON.stringify(env.updates), /PRIVATE NAME|test-owner|bad-path/)
  assert.doesNotMatch(env.store.daily, /PRIVATE NAME|bad-path/)
  await flush()
})

test('adding a widget without opening Aimo fetches directly from FormExtensionAbility using stored session', async () => {
  const { default: Ability, env } = await fixture()
  env.forms = []
  const form = new Ability()
  const initial = form.onAddForm({
    parameters: {
      'ohos.extra.param.key.form_dimension': 3,
      'ohos.extra.param.key.form_identity': 'card-cold'
    }
  })
  assert.equal(initial.synced, false)
  await flush()
  assert.equal(env.extCalls.length, 2)
  assert.equal(env.extCalls[0].auth, 'Bearer tok-a')
  assert.equal(env.extSessionsClosed, 1)
  const pushed = env.updates.at(-1)
  assert.equal(pushed.id, 'card-cold')
  assert.equal(pushed.data.synced, true)
  assert.equal(pushed.data.pickId, 'm_1')
  assert.equal(pushed.data.historyId, 'old_1')
})

test('midnight refresh keeps verified offline cache but redacts the desktop while identity is unavailable', async () => {
  const { default: Ability, env, refreshWidgets } = await fixture()
  await refreshWidgets(ctx, 'a')

  // Roll over to next day while offline: keep yesterday's cached notes instead of wiping to placeholder.
  env.today = '2026-12-27'
  env.extReply = async () => { throw new Error('offline') }
  const form = new Ability()
  form.onUpdateForm('one')
  await flush()
  assert.equal(env.updates.at(-1).data.synced, true)
  assert.equal(env.updates.at(-1).data.today, '12/26')
  assert.equal(env.updates.at(-1).data.pickId, 'm_1')
  assert.equal(form.onAddForm({}).synced, true)

  // An unavailable Asset Store cannot verify the owner, even when a cache exists.
  const cached = env.store.daily
  env.auth = { state: 'unavailable' }
  assert.equal(form.onAddForm({}).synced, false)
  form.onUpdateForm('one')
  await flush()
  assert.equal(env.updates.at(-1).data.synced, false)
  assert.equal(env.updates.at(-1).data.pickId, '')
  assert.equal(env.store.daily, cached)

  // Network returns: background refresh fetches 12/27 notes without opening the app.
  env.auth = { state: 'authenticated', session: { token: 'tok-a', uid: 'a' } }
  env.extReply = async path => ({
    statusCode: 200,
    toString: () => JSON.stringify({
      code: 0,
      data: {
        items: path.endsWith('on-this-day')
          ? [{ memoId: 'past_27', content: '去年12月27日的记录', year: 2025 }]
          : [{ memoId: 'pick_27', content: '今天的新推荐', createdAt: Date.UTC(2026, 11, 20) }]
      }
    })
  })
  form.onUpdateForm('one')
  await flush()
  assert.equal(env.updates.at(-1).data.synced, true)
  assert.equal(env.updates.at(-1).data.today, '12/27')
  assert.equal(env.updates.at(-1).data.pickId, 'pick_27')
  assert.equal(env.updates.at(-1).data.historyId, 'past_27')
})

test('expired session (401 or v1 code) and signed-out state clear cached previews in extension', async () => {
  const { default: Ability, env, refreshWidgets } = await fixture()
  await refreshWidgets(ctx, 'a')

  // 401 from server clears the widget immediately.
  env.today = '2026-12-27'
  env.extReply = async () => ({ statusCode: 401, toString: () => '' })
  const form = new Ability()
  form.onUpdateForm('one')
  await flush()
  assert.equal(env.store.daily, undefined)
  assert.equal(env.updates.at(-1).data.synced, false)
  assert.equal(env.updates.at(-1).data.pickId, '')

  // Re-populate then simulate signed-out barrier file: onAddForm never flashes stale cache.
  await refreshWidgets(ctx, 'a', true)
  env.signedOut = true
  const initial = form.onAddForm({ parameters: { 'ohos.extra.param.key.form_identity': 'one' } })
  assert.equal(initial.synced, false)
  await flush()
  assert.equal(env.store.daily, undefined)
  assert.equal(env.updates.at(-1).data.synced, false)
})

test('a failed partial API retains same-day fallback and account switch clears prior user', async () => {
  const { env, memCache, refreshWidgets } = await fixture()
  await refreshWidgets(ctx, 'a')
  env.load = async path => {
    if (path.endsWith('on-this-day')) return {items: [{memoId: 'past', content: '往年记录', year: 2024}]}
    throw new Error('offline')
  }
  await refreshWidgets(ctx, 'a', true)
  assert.equal(env.updates.at(-1).data.pickId, 'm_1')
  assert.equal(env.updates.at(-1).data.historyId, 'past')
  assert.equal(env.updates.at(-1).data.historyNotes[0].text, '往年记录')
  memCache.setOwner('b')
  await refreshWidgets(ctx, 'b')
  assert.equal(env.updates.at(-1).data.pickId, '')
  assert.equal(env.updates.at(-1).data.pickNotes.length, 0)
  assert.equal(env.updates.at(-1).data.picks, '—')
  assert.equal(env.updates.at(-1).data.historyId, 'past')
})

test('logout invalidates outstanding refreshes and clears every preview and link', async () => {
  const { env, refreshWidgets, clearWidgets, default: Ability } = await fixture()
  await refreshWidgets(ctx, 'a')
  const response = Promise.withResolvers()
  env.load = () => response.promise
  const refresh = refreshWidgets(ctx, 'a', true)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(env.calls.length, 4)
  await clearWidgets(ctx)
  response.resolve({items:[{memoId:'late', content:'secret'}]})
  await refresh
  assert.equal(env.store.daily, undefined)
  assert.deepEqual(env.updates.at(-1).data, new Ability().onAddForm({}))
  assert.equal(env.updates.at(-1).data.pickId, '')
  assert.equal(env.updates.at(-1).data.pickNotes.length, 0)
  assert.doesNotMatch(JSON.stringify(env.updates), /late|secret/)
})

test('pre-warms cache once when no card is installed yet, and ignores corrupt preferences', async () => {
  const { env, refreshWidgets, default: Ability } = await fixture()
  env.forms = []
  env.store.daily = 'not valid json'
  assert.equal(new Ability().onAddForm({}).picks, '—')
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 2)
  assert.equal(new Ability().onAddForm({}).synced, true)
  // Second foreground with no installed cards skips redundant API calls once today is cached.
  await refreshWidgets(ctx, 'a', true)
  assert.equal(env.calls.length, 2)
})

test('rapid foreground refreshes are deduplicated within 60s unless forced, day rolls over, or cleared', async () => {
  const { env, refreshWidgets, clearWidgets, memCache } = await fixture()
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 2)
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 2)
  await refreshWidgets(ctx, 'a', true)
  assert.equal(env.calls.length, 4)
  env.today = '2026-12-27'
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 6)
  memCache.clear()
  await clearWidgets(ctx)
  memCache.setOwner('a')
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 8)
})

// Two module instances model separate ArkTS runtimes. Only public sandbox
// storage, the file lock and the launcher's update list are shared.
async function pairedRuntimes() {
  const app = await fixture()
  const ext = await fixture()
  ext.env.store = app.env.store
  ext.env.lock = app.env.lock
  ext.env.updates = app.env.updates
  return { app, ext }
}

const tick = () => new Promise(resolve => setImmediate(resolve))
const picks = (id) => ({ items: [{ memoId: id, content: 'preview-' + id }] })
const response = (id) => ({ statusCode: 200, toString: () => JSON.stringify({ code: 0, data: picks(id) }) })

async function relogin(app, ext, uid, id) {
  app.memCache.clear()
  app.env.signedOut = ext.env.signedOut = true
  await app.clearWidgets(ctx)
  app.env.signedOut = ext.env.signedOut = false
  // The same uid and token on a fresh login must still invalidate the stale request.
  ext.env.auth = { state: 'authenticated', session: { uid, token: 'tok-' + uid } }
  app.memCache.setOwner(uid)
  app.env.load = async () => picks(id)
  await app.refreshWidgets(ctx, uid)
}

for (const uid of ['a', 'b']) {
  for (const reply of ['success', 'expired', 'offline']) {
    test('extension drops stale ' + reply + ' after logout and login to ' + uid, async () => {
      const { app, ext } = await pairedRuntimes()
      await app.refreshWidgets(ctx, 'a')
      const delayed = Promise.withResolvers()
      ext.env.extReply = () => delayed.promise
      const pending = ext.syncWidgetFromExtension(ctx, 'one')
      await tick()
      assert.equal(ext.env.extCalls.length, 2)
      await relogin(app, ext, uid, 'current')
      const updates = app.env.updates.length
      if (reply === 'offline') delayed.reject(new Error('offline'))
      else delayed.resolve(reply === 'success' ? response('late') : { statusCode: 401, toString: () => '' })
      await pending
      assert.equal(app.readSummary(ctx).owner, uid)
      assert.equal(app.readSummary(ctx).picks.memoId, 'current')
      assert.equal(app.env.updates.length, updates)
      assert.equal(app.env.updates.at(-1).data.pickId, 'current')
      assert.equal(new ext.default().onAddForm({}).pickId, 'current')
      assert.equal(ext.env.extSessionsClosed, 1)
    })
  }
}

test('card first frame redacts unknown or mismatched account, even if no logout file remains', async () => {
  const { default: Ability, env, refreshWidgets } = await fixture()
  await refreshWidgets(ctx, 'a')
  const form = new Ability()
  assert.equal(form.onAddForm({}).pickId, 'm_1')
  for (const identity of [
    { state: 'authenticated', session: { uid: 'b', token: 'new' } },
    { state: 'authenticated', session: { uid: '', token: 'legacy' } },
    { state: 'unavailable' }, { state: 'signed_out' }
  ]) {
    env.auth = identity
    const first = form.onAddForm({})
    assert.equal(first.synced, false)
    assert.equal(first.pickId, '')
    assert.deepEqual(first.historyNotes, [])
  }
})

test('card drops stale response after enumeration, even when only the secure credential changed', async () => {
  const { app, ext } = await pairedRuntimes()
  const listing = Promise.withResolvers()
  ext.env.enumerate = () => listing.promise
  const job = ext.syncWidgetFromExtension(ctx, 'one')
  await tick()
  assert.equal(ext.env.extCalls.length, 2)
  ext.env.auth = { state: 'authenticated', session: { uid: 'a', token: 'new' } }
  listing.resolve(ext.env.forms)
  await job
  assert.deepEqual(app.env.updates, [])
  assert.equal(app.env.store.daily, undefined)
})

test('an in-flight launcher update completes before the logout clear and fresh login', async () => {
  const { app, ext } = await pairedRuntimes()
  const writing = Promise.withResolvers()
  ext.env.beforeUpdate = () => writing.promise
  const pending = ext.syncWidgetFromExtension(ctx, 'one')
  await tick()
  assert.equal(app.readSummary(ctx).owner, 'a')
  const logout = relogin(app, ext, 'b', 'fresh')
  await tick()
  assert.equal(app.readSummary(ctx).owner, '')
  assert.equal(app.env.updates.length, 0)
  writing.resolve()
  await Promise.all([pending, logout])
  assert.equal(app.env.updates.at(-1).data.pickId, 'fresh')
  assert.equal(app.readSummary(ctx).owner, 'b')
})

test('a late callback spanning midnight cannot replace the next day', async () => {
  const { env, readSummary, syncWidgetFromExtension } = await fixture()
  const old = Promise.withResolvers()
  env.extReply = () => old.promise
  const first = syncWidgetFromExtension(ctx, 'active')
  await tick()
  env.today = '2026-12-27'
  env.extReply = async () => response('today')
  await syncWidgetFromExtension(ctx, 'active')
  old.resolve(response('yesterday'))
  await first
  assert.equal(readSummary(ctx).picks.memoId, 'today')
  assert.ok(env.updates.every(update => update.data.pickId === 'today'))
})

test('one refresh wave updates all requested dimensions exactly once, even when listing is partial', async () => {
  const { env, syncWidgetFromExtension } = await fixture()
  env.forms.push({ ...env.forms[0] })
  await Promise.all([
    syncWidgetFromExtension(ctx, 'one', 2),
    syncWidgetFromExtension(ctx, 'two', 3),
    syncWidgetFromExtension(ctx, 'three', 4),
    syncWidgetFromExtension(ctx, 'three', 4)
  ])
  assert.equal(env.extCalls.length, 2)
  assert.equal(env.extSessionsClosed, 1)
  assert.deepEqual(env.updates.map(u => [u.id, u.data.dim]), [['one', 2], ['two', 3], ['three', 4]])
})

test('a platform without GSKV never opens the old XML store and still permits live app refresh and clearing', async () => {
  const { env, refreshWidgets, clearWidgets, default: Ability } = await fixture()
  env.gskv = false
  await refreshWidgets(ctx, 'a')
  assert.equal(env.updates.at(-1).data.pickId, 'm_1')
  assert.equal(new Ability().onAddForm({}).synced, false)
  await clearWidgets(ctx)
  assert.equal(env.updates.at(-1).data.synced, false)
  assert.deepEqual(env.stores, [])
})

test('cold widget pre-warm and both Highlights lists share requests, renew after invalidation or day change', async () => {
  const { env, refreshWidgets, featuredNotes, memCache } = await fixture()
  env.forms = []
  const response = Promise.withResolvers()
  env.load = async () => response.promise
  const cards = refreshWidgets(ctx, 'a')
  const highlights = [featuredNotes(false), featuredNotes(true)]
  await tick()
  assert.deepEqual(env.calls, ['/insights/daily-recommendations', '/insights/on-this-day'])
  response.resolve(picks('same'))
  await cards
  for (const notes of await Promise.all(highlights)) assert.equal(notes[0].memoId, 'same')
  assert.equal((await featuredNotes(false))[0].memoId, 'same')
  assert.equal(env.calls.length, 2)
  env.load = async () => picks('updated')
  memCache.invalidate('highlights.')
  assert.equal((await featuredNotes(false))[0].memoId, 'updated')
  assert.equal(env.calls.length, 3)
  env.today = '2026-12-27'
  await featuredNotes(false)
  assert.equal(env.calls.length, 4)
  await featuredNotes(false, true)
  assert.equal(env.calls.length, 5)
})

test('stale home pre-warm must not overwrite or evict a newer login’s in-flight result', async () => {
  const { env, featuredNotes, memCache } = await fixture()
  const old = Promise.withResolvers()
  const next = Promise.withResolvers()
  env.load = () => old.promise
  const a = featuredNotes(false)
  memCache.clear()
  memCache.setOwner('a')
  env.load = () => next.promise
  const b = featuredNotes(false)
  old.resolve(picks('old'))
  await a
  const joined = featuredNotes(false)
  next.resolve(picks('fresh'))
  assert.equal((await b)[0].memoId, 'fresh')
  assert.equal((await joined)[0].memoId, 'fresh')
  assert.equal((await featuredNotes(false))[0].memoId, 'fresh')
  assert.equal(env.calls.length, 2)
})

test('logout still redacts remembered cards when the launcher listing fails', async () => {
  const { env, refreshWidgets, clearWidgets, rememberDimension, forgetDimension } = await fixture()
  rememberDimension(ctx, 'two', 2)
  rememberDimension(ctx, 'four', 4)
  rememberDimension(ctx, 'removed', 2)
  forgetDimension(ctx, 'removed')
  await refreshWidgets(ctx, 'a')
  env.enumerate = async () => { throw new Error('launcher offline') }
  env.updates.length = 0
  await clearWidgets(ctx)
  assert.deepEqual(env.updates.map(u => [u.id, u.data.dim, u.data.synced]), [['two', 2, false], ['four', 4, false], ['one', 3, false]])
  assert.equal(env.store.daily, undefined)
})

test('extension redacts mismatched owner before waiting for the network', async () => {
  const { app, ext } = await pairedRuntimes()
  await app.refreshWidgets(ctx, 'a')
  ext.env.auth = { state: 'authenticated', session: { uid: 'b', token: 'tok-b' } }
  const wait = Promise.withResolvers()
  ext.env.extReply = () => wait.promise
  const pending = ext.syncWidgetFromExtension(ctx, 'one')
  await tick()
  assert.equal(ext.env.extCalls.length, 2)
  assert.equal(app.env.updates.at(-1).data.synced, false)
  assert.equal(app.env.store.daily, undefined)
  wait.resolve(response('fresh'))
  await pending
  assert.equal(app.env.updates.at(-1).data.pickId, 'fresh')
  assert.equal(app.readSummary(ctx).owner, 'b')
})

test('legacy credential must verify the profile before publishing a previous preview', async () => {
  const { app, ext } = await pairedRuntimes()
  await app.refreshWidgets(ctx, 'a')
  ext.env.auth = { state: 'authenticated', session: { uid: '', token: 'legacy' } }
  ext.env.extReply = async path => {
    if (path === '/user/info') return { statusCode: 200, toString: () => JSON.stringify({code: 0, data: {uid: 'a'}}) }
    throw new Error('offline')
  }
  await ext.syncWidgetFromExtension(ctx, 'one')
  assert.equal(ext.env.extCalls.length, 3)
  assert.equal(app.env.updates.at(-1).data.pickId, 'm_1')
  ext.env.extReply = async () => { throw new Error('profile not available') }
  await ext.syncWidgetFromExtension(ctx, 'one')
  assert.equal(app.env.updates.at(-1).data.synced, false)
  assert.equal(app.readSummary(ctx).owner, 'a')
})

test('cards added before the storage upgrade retain dimensions and can be redacted offline', async () => {
  for (const dim of [2, 4]) {
    const { default: Ability, env, refreshWidgets, clearWidgets } = await fixture()
    env.forms[0].dimension = dim
    await refreshWidgets(ctx, 'a')
    new Ability().onUpdateForm('one')
    await tick()
    assert.equal(env.updates.at(-1).data.dim, dim)
    env.enumerate = async () => { throw new Error('launcher offline') }
    env.signedOut = true
    env.updates.length = 0
    await clearWidgets(ctx)
    assert.deepEqual(env.updates.map(u => [u.id, u.data.dim, u.data.synced]), [['one', dim, false]])
  }
})

test('a late failed extension cannot regress a newer same-account desktop update, even from an empty cache', async () => {
  for (const cold of [false, true]) {
    const { app, ext } = await pairedRuntimes()
    if (!cold) await app.refreshWidgets(ctx, 'a')
    const delayed = Promise.withResolvers()
    ext.env.extReply = () => delayed.promise
    const pending = ext.syncWidgetFromExtension(ctx, 'one')
    await tick()
    app.env.load = async () => picks('new')
    await app.refreshWidgets(ctx, 'a', true)
    delayed.reject(new Error('offline'))
    await pending
    assert.equal(app.env.updates.at(-1).data.pickId, 'new')
    assert.equal(app.readSummary(ctx).picks.memoId, 'new')
  }
})

test('only a verified same-day widget gets the due count, logout removes it', async () => {
  const { env, refreshWidgets, clearWidgets, memCache } = await fixture()
  memCache.setOwner('a')
  env.load = async path => ({ items: [], dueCount: path.endsWith('on-this-day') ? 5 : 99 })
  await refreshWidgets(ctx, 'a')
  assert.equal(env.updates.at(-1).data.due, '5')
  await clearWidgets(ctx)
  assert.equal(env.updates.at(-1).data.due, '')
})
