import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8')
const code = path => read('ets/' + path + '.ets').replace(/^import .*$/gm, '')
const load = src => import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(src)).toString('base64'))

const inbox = await load(`
  export const removed = [], storage = new Map()
  const AppStorage = { setOrCreate: (k, v) => storage.set(k, v) }
  const PICK_BATCH = 9
  export const moved = []
  const fs = { renameSync(from, to) {
    if (from.endsWith('missing')) throw Error('evicted')
    moved.push([from, to])
  }}
  const isManaged = path => path.includes('/aimo-asset-')
  const storagePath = (dir, name) => dir + '/aimo-asset-' + name
  class DraftFile {
    constructor(uri, name, mime, id, owned) { Object.assign(this, { uri, name, mime, id, owned }) }
  }
  const systemShare = { getSharedData: async want => {
    if (!want.records) throw Error('No ShareKit data')
    return { getRecords: () => want.records }
  }}
  const disposeImport = f => removed.push(f.uri)
  const importFile = async (root, uri) => {
    if (!uri.startsWith('file://media/')) throw Error('denied')
    if (uri.endsWith('slow')) await new Promise(resolve => setTimeout(resolve, 15))
    return { uri: root + '/' + uri.split('/').at(-1) }
  }
  ${code('incoming/Inbox')}
`)

test('ShareKit keeps titles, links, record order, captions and unique authorized files', async () => {
  await inbox.receiveShare({ records: [
    { title: 'Reading', content: 'https://example.com', uri: 'https://example.com' },
    { uri: 'file://media/slow', content: 'caption' }, { uri: 'file://media/b.jpg' },
    { uri: 'file://media/slow' }, { uri: 'file:///data/local' }
  ] }, 'private')
  const item = inbox.peekImport()
  assert.equal(item.text, 'Reading\nhttps://example.com\ncaption')
  assert.deepEqual(item.files.map(f => f.uri), ['private/slow', 'private/b.jpg'])
  assert.equal(item.skipped, 1)
  inbox.finishImport(item, true)
  assert.equal(inbox.storage.get('incomingCount'), 0)
  assert.deepEqual(inbox.removed, [])
})

test('plain Want, multiple arrivals, dismissal and ownership transfer', async () => {
  await Promise.all([
    inbox.receiveShare({ parameters: { 'ohos.extra.param.key.content': '  你好 ' } }, 'private'),
    inbox.receiveShare({ uri: 'file://media/share.jpg' }, 'private')
  ])
  assert.equal(inbox.storage.get('incomingCount'), 2)
  const text = inbox.peekImport()
  assert.equal(text.text, '你好')
  inbox.finishImport(text, true)
  inbox.finishImport(text, false)
  assert.equal(inbox.storage.get('incomingCount'), 1)
  inbox.finishImport(inbox.peekImport(), false)
  assert.deepEqual(inbox.removed.splice(0), ['private/share.jpg'])
})

test('logout cancels running and waiting shares and releases orphan copies', async () => {
  const running = inbox.receiveShare({ uri: 'file://media/slow' }, 'old')
  const queued = inbox.receiveShare({ uri: 'file://media/queued.jpg' }, 'old')
  await new Promise(resolve => setImmediate(resolve))
  inbox.discardImports()
  await Promise.all([running, queued])
  assert.equal(inbox.peekImport(), undefined)
  assert.deepEqual(inbox.removed.splice(0), ['old/slow'])
})

test('manifest, batch limit and rejected file handling match ShareKit', async () => {
  const manifest = JSON.parse(read('module.json5')).module
  const skill = manifest.abilities[0].skills.find(x => x.actions.includes('ohos.want.action.sendData'))
  assert.equal(skill.uris.find(x => x.utd === 'general.image').maxFileSupported, 9)
  for (const type of ['general.text', 'general.hyperlink', 'general.image', 'general.file']) {
    assert.ok(skill.uris.some(x => x.utd === type))
  }
  await inbox.receiveShare({ records: Array.from({ length: 10 }, (_, i) => ({ uri: 'file://media/' + i })) }, 'private')
  assert.equal(inbox.peekImport().files.length, 9)
  assert.equal(inbox.peekImport().skipped, 1)
  inbox.discardImports()
  assert.equal(inbox.removed.splice(0).length, 9)
  await inbox.receiveShare({ uri: 'file:///data/secret' }, 'private')
  assert.equal(inbox.peekImport().files.length, 0)
  assert.equal(inbox.peekImport().text, '')
  inbox.discardImports()
})

test('cold and warm card targets route through the same authenticated workspace', async () => {
  const ability = await load(`
    class UIAbility { context = { filesDir: 'private' } }
    const initAccount = () => {}, watchPushToken = () => {}, watchHealth = () => {}
    export const calls = []
    const AppStorage = { setOrCreate: (name, target) => calls.push(target) }
    const notificationMemoId = want => want.parameters?.aimoMemoId
    const notificationIsReview = want => want.parameters?.aimoTarget === 'review'
    const receiveShare = async () => { calls.push('share') }
    ${code('entryability/EntryAbility')}
  `)
  const app = new ability.default()
  app.onCreate({ parameters: { aimoTarget: 'compose' } })
  for (const target of ['insights', 'review', 'home', 'other']) app.onNewWant({ parameters: { aimoTarget: target } })
  app.onNewWant({ parameters: { aimoTarget: 'memo', aimoMemoId: 'm1' } })
  app.onNewWant({ action: 'ohos.want.action.sendData', parameters: { aimoTarget: 'home' } })
  assert.deepEqual(ability.calls, ['@compose', '@insights', '@review', '@home', 'm1', 'share'])
})

async function workspace() {
  const logic = code('pages/Workspace').split('  @Builder')[0]
    .replace('export struct Workspace', 'export class Workspace')
    .replace(/@[A-Z][a-zA-Z]*(?:\('[^']+'\))?\s*/g, '')
  const { Workspace } = await load(`
    const $r = id => id
    class Panes {}
    class MemoFilter {}
    class EditorController {}
    class SettingsController {}
    class ViewerController {}
    ${code('pages/Timeline').match(/export class TimelineController[\s\S]*?\n\}/)[0]}
    ${code('discover/Discover').match(/export class DiscoverController[\s\S]*?\n\}/)[0]}
    const refreshWidgets = () => {}
    const audioPlayer = { pause() {} }
    const memCache = { epoch: () => 1, get() { return undefined }, set() {}, invalidate() {} }
    const validMemoId = id => /^[a-z0-9_-]+$/i.test(id)
    const peekImport = () => undefined
    const offline = {pending: () => [{ state: 'waiting' }], sync: async () => 1, readForEdit: async () => { throw Error('gone') }}
    const errorText = err => err.message
    ${logic}
    }
  `)
  const screen = new Workspace()
  screen.findDraft = () => {}
  screen.loadCategories = () => {}
  screen.refreshCards = () => {}
  return screen
}

test('back dismisses revealed actions or search filters before leaving the current view', async () => {
  const screen = await workspace()
  let rowOpen = true
  screen.timeline.closeActions = () => {
    const wasOpen = rowOpen
    rowOpen = false
    return wasOpen
  }
  assert.equal(screen.back(), true)
  assert.equal(rowOpen, false)
  assert.equal(screen.back(), false)

  rowOpen = true
  screen.show('search')
  assert.equal(rowOpen, false)
  screen.discover.closeFilter = () => true
  assert.equal(screen.back(), true)
  assert.equal(screen.route, 'search')
  screen.discover.closeFilter = () => false
  assert.equal(screen.back(), true)
  assert.equal(screen.route, '')
})

test('keyboard shortcuts cannot interrupt editing or a picker, pending saves return to the list', async () => {
  const screen = await workspace()
  let saves = 0
  screen.editor.save = () => ++saves
  screen.busy = true
  screen.shortcut('new')
  assert.equal(screen.editing, '')
  screen.busy = false
  screen.history = ['m1']
  screen.shortcut('new')
  screen.shortcut('search')
  screen.shortcut('save')
  assert.equal(saves, 1)
  assert.equal(screen.editing, 'text')
  assert.equal(screen.selected(), 'm1')
  let localRefreshes = 0
  screen.timeline.refreshPending = () => localRefreshes++
  screen.closeEditor({ memoId: 'pending', pending: true })
  assert.equal(localRefreshes, 1)
  assert.equal(screen.revision, 0, 'no remote reload before sync')
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(localRefreshes, 2)
  assert.equal(screen.selected(), '')
  assert.equal(screen.editing, '')
  assert.equal(screen.revision, 1)
})

test('cards wait until the active editor is done, including when the user keeps a draft', async () => {
  const screen = await workspace()
  screen.pending = '@compose'
  screen.consumePush()
  assert.equal(screen.editing, 'text')
  screen.pending = '@insights'
  screen.consumePush()
  assert.equal(screen.route, '')
  screen.closeEditor()
  await new Promise(resolve => setTimeout(resolve, 70))
  assert.equal(screen.route, 'insights')
  assert.equal(screen.pending, '')
})

test('consumePush defers push deep links while in settings until the user leaves settings', async () => {
  const screen = await workspace()
  screen.route = 'settings'
  screen.pending = 'm_push'
  screen.consumePush()
  assert.equal(screen.route, 'settings')
  assert.equal(screen.selected(), '')
  assert.equal(screen.pending, 'm_push')
  screen.route = ''
  screen.consumePush()
  assert.equal(screen.selected(), 'm_push')
  assert.equal(screen.route, '')
  assert.equal(screen.pending, '')
})

test('opening a memo from reviews or insights preserves route for back stack, while push deep link clears route', async () => {
  const screen = await workspace()
  screen.route = 'reviews'
  screen.open('m1')
  assert.equal(screen.selected(), 'm1')
  assert.equal(screen.route, 'reviews')
  screen.back()
  assert.equal(screen.selected(), '')
  assert.equal(screen.route, 'reviews')

  screen.route = 'insights'
  screen.open('m2')
  assert.equal(screen.selected(), 'm2')
  assert.equal(screen.route, 'insights')
  screen.closeEditor({ memoId: 'm2', content: 'updated' })
  assert.equal(screen.detailRevision, 1)
  assert.equal(screen.route, 'insights')

  screen.pending = 'm3'
  screen.consumePush()
  assert.equal(screen.selected(), 'm3')
  assert.equal(screen.route, '')
})

test('an unavailable original only opens as a private copy with explicit consent', async () => {
  for (const index of [0, 1]) {
    const screen = await workspace()
    screen.draft = 'm1'
    screen.getUIContext = () => ({ getPromptAction: () => ({ showDialog: async () => ({ index }) }) })
    screen.resumeDraft()
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(screen.recoverId, index ? 'm1' : '')
    assert.equal(screen.editing, index ? 'text' : '')
    assert.equal(screen.original, undefined)
  }
})

test('only claimed files move from cache to the draft directory, including after a busy retry', () => {
  const batch = new inbox.Incoming()
  batch.files = [
    { uri: 'cache/aimo-asset-one', name: '1.jpg', owned: true },
    { uri: 'cache/aimo-asset-missing', name: 'missing.jpg', owned: true },
    { uri: 'file://docs/foreign', name: 'foreign', owned: false }
  ]
  inbox.claimFiles(batch, 'private')
  inbox.claimFiles(batch, 'private')
  assert.deepEqual(inbox.moved, [['cache/aimo-asset-one', 'private/aimo-asset-1.jpg']])
  assert.equal(batch.skipped, 2)
  assert.equal(batch.files[0].uri, 'private/aimo-asset-1.jpg')
  assert.deepEqual(inbox.removed, ['cache/aimo-asset-missing'])
})
