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
