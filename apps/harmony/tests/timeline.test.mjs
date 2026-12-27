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

const dataSourceSrc = source('core/MemoDataSource').replace(/^import .* from '\.\/Models'$/m, '')
const { MemoDataSource } = await import(moduleUrl(dataSourceSrc))

function memo(id, extra = {}) {
  return {
    memoId: id,
    uid: 'u1',
    content: 'content-' + id,
    type: 'text',
    createdAt: 1700000000000,
    updatedAt: 1700000000000,
    ...extra
  }
}

function recorder() {
  const events = []
  return {
    events,
    listener: {
      onDataReloaded() { events.push(['reload']) },
      onDataAdd(index) { events.push(['add', index]) },
      onDataChange(index) { events.push(['change', index]) },
      onDataDelete(index) { events.push(['delete', index]) },
      onDataMove(from, to) { events.push(['move', from, to]) },
      onDatasetChange(ops) { events.push(['dataset', ops]) }
    }
  }
}

test('reload replaces items, isolates mutations, and notifies onDataReloaded', () => {
  const ds = new MemoDataSource()
  const rec = recorder()
  ds.registerDataChangeListener(rec.listener)

  const initial = [memo('m1'), memo('m2')]
  ds.reload(initial)
  initial.push(memo('m3'))

  assert.equal(ds.totalCount(), 2)
  assert.equal(ds.getData(0).memoId, 'm1')
  assert.equal(ds.getData(1).memoId, 'm2')
  assert.deepEqual(rec.events, [['reload']])

  const copy = ds.all()
  copy.pop()
  assert.equal(ds.totalCount(), 2)

  ds.reload([memo('m9')])
  assert.equal(ds.totalCount(), 1)
  assert.equal(ds.getData(0).memoId, 'm9')
  assert.deepEqual(rec.events, [['reload'], ['reload']])
})

test('append deduplicates against existing items and within the batch, notifying onDataAdd per item', () => {
  const ds = new MemoDataSource()
  const rec = recorder()
  ds.registerDataChangeListener(rec.listener)

  ds.reload([memo('m1'), memo('m2')])
  rec.events.length = 0

  ds.append([memo('m2'), memo('m3'), memo('m3'), memo('m4'), memo('m1')])
  assert.equal(ds.totalCount(), 4)
  assert.deepEqual(ds.all().map(m => m.memoId), ['m1', 'm2', 'm3', 'm4'])
  assert.deepEqual(rec.events, [['add', 2], ['add', 3]])

  rec.events.length = 0
  ds.append([])
  ds.append([memo('m1'), memo('m4')])
  assert.equal(ds.totalCount(), 4)
  assert.deepEqual(rec.events, [])
})

test('update patches matching memo in-place and notifies onDataChange without reloading', () => {
  const ds = new MemoDataSource()
  const rec = recorder()
  ds.registerDataChangeListener(rec.listener)

  ds.reload([memo('m1', { isPublic: false }), memo('m2', { categoryId: 'c1' }), memo('m3')])
  rec.events.length = 0

  const updated = memo('m2', { content: 'edited', categoryId: 'c2', isPublic: true, updatedAt: 1700000099999 })
  assert.equal(ds.update(updated), true)
  assert.equal(ds.totalCount(), 3)
  assert.equal(ds.getData(1).content, 'edited')
  assert.equal(ds.getData(1).categoryId, 'c2')
  assert.equal(ds.getData(1).isPublic, true)
  assert.deepEqual(rec.events, [['change', 1]])

  rec.events.length = 0
  assert.equal(ds.update(memo('missing')), false)
  assert.deepEqual(rec.events, [])
})

test('remove splices matching memo in-place and notifies onDataDelete', () => {
  const ds = new MemoDataSource()
  const rec = recorder()
  ds.registerDataChangeListener(rec.listener)

  ds.reload([memo('m1'), memo('m2'), memo('m3')])
  rec.events.length = 0

  assert.equal(ds.remove('m2'), true)
  assert.equal(ds.totalCount(), 2)
  assert.deepEqual(ds.all().map(m => m.memoId), ['m1', 'm3'])
  assert.deepEqual(rec.events, [['delete', 1]])

  rec.events.length = 0
  assert.equal(ds.remove('m2'), false)
  assert.equal(ds.totalCount(), 2)
  assert.deepEqual(rec.events, [])
})

test('listener registration deduplicates and unregistration stops further notifications', () => {
  const ds = new MemoDataSource()
  const first = recorder()
  const second = recorder()

  ds.registerDataChangeListener(first.listener)
  ds.registerDataChangeListener(first.listener)
  ds.registerDataChangeListener(second.listener)

  ds.append([memo('m1')])
  assert.deepEqual(first.events, [['add', 0]])
  assert.deepEqual(second.events, [['add', 0]])

  ds.unregisterDataChangeListener(first.listener)
  ds.unregisterDataChangeListener(first.listener)
  ds.update(memo('m1', { content: 'v2' }))

  assert.deepEqual(first.events, [['add', 0]])
  assert.deepEqual(second.events, [['add', 0], ['change', 0]])
})

test('unregistering a listener during callback does not skip sibling listeners', () => {
  const ds = new MemoDataSource()
  const seen = []
  const selfRemoving = {
    onDataReloaded() {
      seen.push('self')
      ds.unregisterDataChangeListener(selfRemoving)
    }
  }
  const sibling = {
    onDataReloaded() {
      seen.push('sibling')
    }
  }

  ds.registerDataChangeListener(selfRemoving)
  ds.registerDataChangeListener(sibling)

  ds.reload([memo('m1')])
  assert.deepEqual(seen, ['self', 'sibling'])

  seen.length = 0
  ds.reload([memo('m2')])
  assert.deepEqual(seen, ['sibling'])
})
