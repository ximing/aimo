import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8')
const widget = name => read('ets/widget/' + name + '.ets')
const ctx = {}

async function fixture() {
  // Load the actual provider and application code with stand-ins for the OS and the two APIs.
  const native = ['WidgetData', 'WidgetSync', 'AimoFormAbility']
    .map(name => widget(name).replace(/^import .*$/gm, ''))
    .join('\n')
  const mocks = `
    export const env = {
      today: '2026-12-26',
      store: {},
      forms: [{ formId: 'one', moduleName: 'entry', formName: 'AimoDaily', dimension: 3 }],
      calls: [], updates: [],
      load: async path => ({items: path.endsWith('on-this-day')
        ? [{ memoId: 'old_1', content: '去年今天去西湖散步', createdAt: Date.UTC(2025, 11, 26), year: 2025 }]
        : [
          { memoId: 'm_1', content: '把咖啡粉从 18 克减少到 16 克', createdAt: Date.UTC(2026, 11, 21), nickname: 'PRIVATE NAME' },
          { memoId: 'm-2', content: '' },
          { memoId: '../bad-path', content: 'BAD' }
        ]
      })
    }
    function dayKey() { return env.today }
    const api = {get(path) { env.calls.push(path); return env.load(path) }}
    const preferences = {
      getPreferencesSync: () => ({
        getSync: (k, def) => (k in env.store ? env.store[k] : def),
        putSync: (k, value) => { env.store[k] = value },
        deleteSync: (k) => { delete env.store[k] },
        flushSync: () => {}
      })
    }
    class FormExtensionAbility { context = {} }
    const formInfo = {
      FormState: { READY: 0 },
      FormParam: { DIMENSION_KEY: 'ohos.extra.param.key.form_dimension', IDENTITY_KEY: 'ohos.extra.param.key.form_identity' }
    }
    const formBindingData = { createFormBindingData: data => data }
    const formProvider = {
      getPublishedRunningFormInfos: async () => env.forms,
      updateForm: async (id, data) => {
        if (id === 'removed') throw new Error('no longer installed')
        env.updates.push({id, data})
      }
    }
  `
  const src = mocks + stripTypeScriptTypes(native)
  return import('data:text/javascript;base64,' + Buffer.from(src).toString('base64') + '#' + crypto.randomUUID())
}

test('AimoDaily declares native card sizes with a rollover and three app actions', () => {
  const { module } = JSON.parse(read('module.json5'))
  const ability = module.extensionAbilities.find(a => a.type === 'form')
  assert.equal(ability.metadata[0].name, 'ohos.extension.form')
  assert.equal(ability.srcEntry, './ets/widget/AimoFormAbility.ets')
  const file = ability.metadata[0].resource.slice('$profile:'.length)
  const [card] = JSON.parse(read('resources/base/profile/' + file + '.json')).forms
  assert.equal(card.name, 'AimoDaily')
  assert.deepEqual(card.supportDimensions, ['2*2', '2*4', '4*4'])
  assert.ok(card.updateEnabled && card.scheduledUpdateTime && !card.updateDuration)
  const source = read(card.src)
  for (const action of ['compose', 'insights', 'memo']) assert.ok(source.includes("'" + action + "'"))
  assert.match(source, /aimoTarget: target, aimoMemoId: memoId/)
})

test('cards sync note previews for daily picks and on-this-day with validated memoIds only', async () => {
  const { default: Ability, refreshWidgets, env } = await fixture()
  env.forms.push({ ...env.forms[0], formId: 'removed' }, { ...env.forms[0], formId: 'two', dimension: 4 },
    { ...env.forms[0], formId: 'foreign', formName: 'AnotherCard' })
  await Promise.all([refreshWidgets(ctx, 'test-owner'), refreshWidgets(ctx, 'test-owner')])
  assert.deepEqual(env.calls, ['/insights/daily-recommendations', '/insights/on-this-day'])
  assert.deepEqual(env.updates.slice(-2).map(u => u.id), ['one', 'two'])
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
})

test('a failed API retains only same-day, same-account data; midnight expires previews and IDs', async () => {
  const { default: Ability, env, refreshWidgets } = await fixture()
  await refreshWidgets(ctx, 'a')
  env.load = async path => {
    if (path.endsWith('on-this-day')) return {items: [{memoId: 'past', content: '往年记录', year: 2024}]}
    throw new Error('offline')
  }
  await refreshWidgets(ctx, 'a', true)
  assert.equal(env.updates.at(-1).data.pickId, 'm_1')
  assert.equal(env.updates.at(-1).data.historyId, 'past')
  assert.equal(env.updates.at(-1).data.historyNotes[0].text, '往年记录')
  await refreshWidgets(ctx, 'b')
  assert.equal(env.updates.at(-1).data.pickId, '')
  assert.equal(env.updates.at(-1).data.pickNotes.length, 0)
  assert.equal(env.updates.at(-1).data.picks, '—')
  env.today = '2026-12-27'
  const form = new Ability()
  form.onUpdateForm('one')
  assert.equal(env.updates.at(-1).data.today, '12/27')
  assert.equal(env.updates.at(-1).data.historyId, '')
  assert.equal(env.updates.at(-1).data.historyNotes.length, 0)
  assert.equal(form.onAddForm({}).history, '—')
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

test('no installed card means no requests; corrupt preferences are ignored', async () => {
  const { env, refreshWidgets, default: Ability } = await fixture()
  env.forms = []
  env.store.daily = 'not valid json'
  assert.equal(new Ability().onAddForm({}).picks, '—')
  await refreshWidgets(ctx, 'a')
  assert.deepEqual(env.calls, [])
})

test('rapid foreground refreshes are deduplicated within 60s unless forced, day rolls over, or cleared', async () => {
  const { env, refreshWidgets, clearWidgets } = await fixture()
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 2)
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 2)
  await refreshWidgets(ctx, 'a', true)
  assert.equal(env.calls.length, 4)
  env.today = '2026-12-27'
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 6)
  await clearWidgets(ctx)
  await refreshWidgets(ctx, 'a')
  assert.equal(env.calls.length, 8)
})
