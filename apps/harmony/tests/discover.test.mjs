import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

const source = readFileSync(new URL('../entry/src/main/ets/discover/Discovery.ets', import.meta.url), 'utf8')
const {
  activityGrid, dayKey, midnight, remember, reviewPath, reviewTime, shiftDay, vectorRequest,
} = await import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(source)).toString('base64'))

test('review day crosses months, years and leap days without skipping a calendar day', () => {
  assert.equal(shiftDay('2024-03-01', -1), '2024-02-29')
  assert.equal(shiftDay('2025-12-31', 1), '2026-01-01')
  assert.equal(dayKey(midnight('2024-03-01')), '2024-03-01')
  assert.equal(reviewTime('bad time'), '')
})

test('history uses local midnights, including short and long days, with due cards only for today', () => {
  const before = process.env.TZ
  try {
    process.env.TZ = 'America/New_York'
    for (const [date, hours] of [['2026-03-08', 23], ['2026-11-01', 25]]) {
      const url = new URL(reviewPath(date, '2026-11-02'), 'https://example.test')
      assert.equal(url.pathname, '/spaced-repetition/history')
      const params = url.searchParams
      assert.equal(params.get('includeDue'), '0')
      assert.equal(Date.parse(params.get('to')) - Date.parse(params.get('from')), hours * 3600000)
      assert.equal(reviewTime(params.get('from')), '00:00')
    }
    process.env.TZ = 'Asia/Shanghai'
    const due = reviewPath('2027-01-01', '2026-12-26')
    assert.equal(due, reviewPath('2026-12-26', '2026-12-26'))
    assert.ok(due.endsWith('&includeDue=1'))
    assert.match(due, /from=2026-12-25T16%3A00%3A00.000Z&to=2026-12-26T16%3A00%3A00.000Z/)
  } finally {
    if (before === undefined) delete process.env.TZ
    else process.env.TZ = before
  }
})

test('vector request keeps categories, uses inclusive local dates and omits empty fields', () => {
  assert.deepEqual(vectorRequest(' 旅行 ', 1, '', '', ''), {query: '旅行', page: 1, limit: 20})
  assert.deepEqual(vectorRequest('阅读', 3, '__uncategorized__', '2026-10-25', '2026-11-01'), {
    query: '阅读', page: 3, limit: 20, categoryId: '__uncategorized__',
    startDate: new Date(2026, 9, 25).getTime(), endDate: new Date(2026, 10, 1, 23, 59, 59, 999).getTime(),
  })
})

test('recent searches move to front, trim duplicates and keep the newest ten', () => {
  let items = []
  for (let i = 0; i < 12; i++) items = remember(items, String(i))
  assert.deepEqual(remember(remember(items, ' 8 '), '  '), ['8','11','10','9','7','6','5','4','3','2'])
  assert.equal(items[0], '11')
})

test('activity heatmap anchors on Monday in UTC and excludes future cells and older rows', () => {
  const grid = activityGrid({ endDate: '2026-12-26', items: [
    {date: '2026-12-26', count: 2}, {date: '2026-12-21', count: 8},
    {date: '2026-12-27', count: 12}, {date: '2026-09-30', count: 15},
  ]})
  assert.equal(grid.weeks.length, 12)
  assert.equal(grid.weeks.flat().length, 84)
  assert.equal(grid.weeks[11][0].date, '2026-12-21')
  assert.equal(grid.weeks[11][5].count, 2)
  assert.equal(grid.weeks[11][6].date, '')
  assert.equal(grid.total, 10)
  assert.equal(grid.maximum, 8)
  assert.equal(grid.active, 2)
})

const discoverSrc = readFileSync(new URL('../entry/src/main/ets/discover/Discover.ets', import.meta.url), 'utf8')
const reviewDsMatch = discoverSrc.match(/export class ReviewDataSource[\s\S]*?\n\}/)
assert.ok(reviewDsMatch, 'ReviewDataSource should be exported from Discover.ets')
const { ReviewDataSource } = await import(
  'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(reviewDsMatch[0])).toString('base64')
)

test('SearchPanel onChange guards identical query before resetting in-flight search', () => {
  assert.match(
    discoverSrc,
    /\.onChange\(\(value: string\) => \{\s*if \(value === this\.query\) \{\s*return\s*\}\s*this\.reset\(value\)\s*\}\)/
  )
})

async function searchPanel() {
  const panel = discoverSrc.split('struct SearchPanel {')[1].split('  @Builder')[0]
    .replace(/@[A-Z][a-zA-Z]*(?:\('[^']+'\))?\s*/g, '')
  const logic = `
    class MemoFilter {}
    class DiscoverController {}
    class MemoDataSource {}
    export class SearchPanel {${panel}}
  `
  const { SearchPanel } = await import(
    'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(logic)).toString('base64')
  )
  return new SearchPanel()
}

test('search focuses on first visibility, without stealing focus when returning to results', async () => {
  const focused = []
  const context = () => ({ getFocusController: () => ({ requestFocus: id => focused.push(id) }) })
  const screen = await searchPanel()
  screen.getUIContext = context
  screen.focusOnEntry(false)
  assert.deepEqual(focused, [])
  screen.focusOnEntry(true)
  assert.deepEqual(focused, ['aimo-search'])
  screen.focusOnEntry(false)
  screen.focusOnEntry(true)
  assert.deepEqual(focused, ['aimo-search'])

  const reopened = await searchPanel()
  reopened.getUIContext = context
  reopened.focusOnEntry(true)
  assert.deepEqual(focused, ['aimo-search', 'aimo-search'])

  const filtering = await searchPanel()
  filtering.getUIContext = context
  filtering.editing = true
  filtering.focusOnEntry(true)
  filtering.closeFilter()
  filtering.focusOnEntry(true)
  assert.equal(focused.length, 2)
})

test('cancelling a search filter preserves results, applying and clearing it repeat the current query', async () => {
  const screen = await searchPanel()
  const requests = []
  screen.search = () => requests.push([screen.query, screen.filter.categoryId, screen.editing])
  screen.query = '西湖散步'
  screen.editing = true
  screen.page = 2
  assert.equal(screen.closeFilter(), true)
  assert.equal(screen.closeFilter(), false)
  assert.equal(screen.page, 2)
  assert.deepEqual(requests, [])
  screen.editing = true
  screen.applyScope({ categoryId: 'c1' })
  screen.applyScope({ categoryId: '' })
  assert.deepEqual(requests, [['西湖散步', 'c1', false], ['西湖散步', '', false]])
})

test('Discover exports DiscoverController and wires LazyForEach, Refresh, onAction, and onMedia', () => {
  assert.match(discoverSrc, /export class DiscoverController\s*\{[\s\S]*patch:\s*\(memo: Memo\) => void[\s\S]*remove:\s*\(memoId: string\) => void/)
  assert.match(discoverSrc, /export struct Discover\s*\{[\s\S]*controller:\s*DiscoverController = new DiscoverController\(\)[\s\S]*onAction\?: \(name: string, item: Memo\) => void[\s\S]*onMedia\?: \(files: Attachment\[\], index: number\) => void/)

  const lazyCount = (discoverSrc.match(/LazyForEach\(/g) || []).length
  const groupCount = (discoverSrc.match(/ListItemGroup\(/g) || []).length
  const cachedCount = (discoverSrc.match(/\.cachedCount\(4\)/g) || []).length
  const refreshCount = (discoverSrc.match(/Refresh\(\{ refreshing: \$\$this\.refreshing \}\)/g) || []).length
  assert.equal(lazyCount, 2)
  assert.equal(groupCount, 2)
  assert.equal(cachedCount, 2)
  assert.equal(refreshCount, 2)

  assert.match(discoverSrc, /onAction:\s*this\.onAction,\s*onMedia:\s*this\.onMedia/)
  assert.match(discoverSrc, /\.reuseId\(cardReuseId\(/ )
})

test('ReviewDataSource supports reload, in-place memo patching, and deletion notifications', () => {
  const ds = new ReviewDataSource()
  const events = []
  const listener = {
    onDataReloaded() { events.push(['reload']) },
    onDataChange(idx) { events.push(['change', idx]) },
    onDataDelete(idx) { events.push(['delete', idx]) }
  }
  ds.registerDataChangeListener(listener)

  const m1 = { memoId: 'm1', uid: 'u1', content: 'first', type: 'text', createdAt: 1, updatedAt: 1 }
  const m2 = { memoId: 'm2', uid: 'u1', content: 'second', type: 'text', createdAt: 2, updatedAt: 2 }
  ds.reload([
    { key: 'm1:0', memo: m1, status: '待复习', done: false },
    { key: 'm2:1', memo: m2, status: '已复习 09:00', done: true }
  ])
  assert.equal(ds.totalCount(), 2)
  assert.deepEqual(events, [['reload']])

  events.length = 0
  const m2Updated = { ...m2, content: 'updated second', updatedAt: 99, categoryId: 'cat1' }
  assert.equal(ds.updateMemo(m2Updated), true)
  assert.equal(ds.getData(1).memo.content, 'updated second')
  assert.equal(ds.getData(1).status, '已复习 09:00')
  assert.equal(ds.getData(1).done, true)
  assert.equal(ds.getData(1).key, 'm2:1')
  assert.deepEqual(events, [['change', 1]])

  events.length = 0
  assert.equal(ds.removeMemo('m1'), true)
  assert.equal(ds.totalCount(), 1)
  assert.equal(ds.getData(0).memo.memoId, 'm2')
  assert.deepEqual(events, [['delete', 0]])

  events.length = 0
  assert.equal(ds.removeMemo('missing'), false)
  assert.deepEqual(events, [])
})

test('Highlights caches daily recommendations and on-this-day for 5 minutes with force bypass on retry', () => {
  const highlightsSrc = readFileSync(new URL('../entry/src/main/ets/discover/Highlights.ets', import.meta.url), 'utf8')
  const featuredSrc = readFileSync(new URL('../entry/src/main/ets/discover/Featured.ets', import.meta.url), 'utf8')
  assert.match(highlightsSrc, /await featuredNotes\(old, force\)/)
  assert.match(featuredSrc, /'highlights\.picks'/)
  assert.match(featuredSrc, /'highlights\.history'/)
  assert.match(featuredSrc, /memCache\.set<FeaturedNote\[\]>\(cacheKey,\s*notes,\s*300000, epoch\)/)
  assert.match(highlightsSrc, /this\.load\(false,\s*true\)/)
  assert.match(highlightsSrc, /this\.load\(true,\s*true\)/)
})

async function reviewsFixture() {
  const cache = readFileSync(new URL('../entry/src/main/ets/core/Cache.ets', import.meta.url), 'utf8')
  const reviews = discoverSrc.slice(0, discoverSrc.indexOf('  private jump()'))
    .replace(/^import .*$/gm, '')
    .replace(/^@Component$/gm, '')
    .replace(/@(Prop|State|Watch)(\('[^']+'\))?\s+/g, '')
    .replace('struct Reviews {', 'export class Reviews {') + '\n}'
  const script = stripTypeScriptTypes([source, cache, reviews, 'export const api = {}'].join('\n'))
  return import('data:text/javascript;base64,' + Buffer.from(script).toString('base64') + '#' + crypto.randomUUID())
}

for (const uid of ['a', 'b']) {
  test('late review hydration cannot populate a new session for ' + uid + ' or query more details', async () => {
    const { Reviews, memCache, api } = await reviewsFixture()
    const day = dayKey()
    const deferred = Promise.withResolvers()
    let details = 0
    const cards = Array.from({ length: 9 }, (_, i) => ({
      memoId: 'm' + i, content: 'old-preview-' + i, status: 'pending', memo: null
    }))
    api.get = path => {
      if (!path.startsWith('/memos/')) return { cards }
      details++
      return deferred.promise
    }
    memCache.setOwner('a')
    const previous = new Reviews()
    const pending = previous.load(day)
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(details, 4)
    // Deliberately keep the old component alive through the switch.
    memCache.clear()
    memCache.setOwner(uid)
    deferred.reject(new Error('unavailable'))
    await pending
    assert.equal(details, 4)
    assert.equal(previous.reviewSource.totalCount(), 0)
    let lists = 0
    api.get = async () => { lists++; return { cards: [] } }
    const current = new Reviews()
    await current.load(day)
    await current.load(day)
    assert.equal(lists, 1)
    assert.equal(current.reviewSource.totalCount(), 0)
  })
}

test('closing Reviews during hydration never caches rows, current session can still use legacy previews', async () => {
  const { Reviews, memCache, api } = await reviewsFixture()
  memCache.setOwner('owner')
  const deferred = Promise.withResolvers()
  const day = dayKey()
  const old = new Reviews()
  let lists = 0
  api.get = path => {
    if (path.startsWith('/memos/')) return deferred.promise
    lists++
    return { cards: [{ memoId: 'a', content: 'preview-' + lists, memo: null }] }
  }
  const pending = old.load(day)
  await new Promise(resolve => setImmediate(resolve))
  old.aboutToDisappear()
  deferred.reject(new Error('missing details'))
  await pending
  const fresh = new Reviews()
  await fresh.load(day)
  assert.equal(lists, 2)
  assert.equal(fresh.reviewSource.getData(0).memo.content, 'preview-2')
})

test('memory cache evicts least recently used entries, sweeps expired keys and rejects obsolete writes', async () => {
  const { memCache } = await reviewsFixture()
  memCache.setOwner('a')
  const epoch = memCache.epoch()
  for (let i = 0; i < 48; ++i) memCache.set('r' + i, i, 60000, epoch)
  assert.equal(memCache.get('r0'), 0)
  memCache.set('r48', 48, 60000, epoch)
  assert.equal(memCache.get('r1'), undefined)
  assert.equal(memCache.get('r0'), 0)
  memCache.set('short', true, 1, epoch)
  await new Promise(resolve => setTimeout(resolve, 10))
  memCache.set('next', true, 60000, epoch)
  assert.equal(memCache.store.has('short'), false)
  memCache.clear()
  memCache.setOwner('a')
  memCache.set('same-key', 'fresh', 60000)
  memCache.set('same-key', 'old', 60000, epoch)
  assert.equal(memCache.get('same-key'), 'fresh')
})
