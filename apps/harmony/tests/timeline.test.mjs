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

const timelineSrc = source('pages/Timeline')
const { Timeline, TouchType, offline, api, Unreachable } = await import(moduleUrl(`
  const ListScroller = class { closeAllSwipeActions() {} }
  export const offline = { remember() {}, pending: () => [], list: () => [] }
  export const api = {}
  export class Unreachable extends Error {}
  ${dataSourceSrc}
  ${source('core/Models')}
  ${source('core/Feed').replace(/^import .*$/gm, '')}
  export const TouchType = { Down: 0, Up: 1, Move: 2, Cancel: 3 }
  ${timelineSrc.split('  @Builder')[0]
    .replace(/^import .*$/gm, '')
    .replace('export struct Timeline', 'export class Timeline')
    .replace(/@[A-Z][a-zA-Z]*(?:\('[^']+'\))?\s*/g, '')}
  }
`))

function touch(timeline, type, x, y, fingers = 1, memoId = '') {
  const point = { id: 0, windowX: x, windowY: y }
  timeline.trackSwipe({
    type, touches: type === TouchType.Up ? [] : Array(fingers).fill(point), changedTouches: [point]
  }, memoId)
}

test('timeline renders filtered local rows before network, refreshes the outbox without a GET and ignores obsolete results', async () => {
  const timeline = new Timeline()
  const old = Promise.withResolvers()
  const current = Promise.withResolvers()
  const paths = []
  const drafts = []
  let syncs = 0
  offline.pending = () => drafts.slice()
  offline.sync = async () => { syncs++; return 0 }
  offline.list = filter => [memo('local-' + filter.categoryId)]
  api.get = path => { paths.push(path); return paths.length === 1 ? old.promise : current.promise }
  timeline.filter.categoryId = 'one'
  timeline.aboutToAppear()
  assert.equal(timeline.memoSource.getData(0).memoId, 'local-one')
  drafts.push({state:'waiting'})
  timeline.controller.refreshPending()
  assert.equal(timeline.outbox.length, 1)
  assert.equal(paths.length, 1)
  timeline.filter.categoryId = 'two'
  timeline.changed()
  assert.equal(timeline.memoSource.getData(0).memoId, 'local-two')
  old.resolve({ items: [memo('obsolete')] })
  current.resolve({ items: [memo('new'), memo('new')] })
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(timeline.memoSource.all().map(row => row.memoId), ['new'])
  assert.equal(syncs, 0)
  await timeline.load(true, true)
  assert.equal(syncs, 1)
  api.get = async () => { throw new Unreachable() }
  await timeline.load(true)
  assert.equal(timeline.local, true)
  assert.equal(timeline.memoSource.getData(0).memoId, 'local-two')
  timeline.aboutToDisappear()
})

test('100 pages avoid all full-list snapshots, with IDs kept consistent after remove and reset', async () => {
  const timeline = new Timeline()
  let copied = 0
  const original = timeline.memoSource.all.bind(timeline.memoSource)
  timeline.memoSource.all = () => { copied++; return original() }
  let count = 0
  api.get = async () => ({ items: Array.from({length:20}, () => memo(String(++count))), totalPages:100 })
  for (let page = 0; page < 100; page++) await timeline.load(page === 0)
  assert.equal(timeline.itemCount, 2000)
  timeline.patchMemo(memo('7', {content:'seven'}))
  assert.equal(timeline.memoSource.getData(6).content, 'seven')
  timeline.removeMemo('7')
  assert.equal(timeline.itemCount, 1999)
  timeline.memoSource.append([memo('7'), memo('8')])
  assert.equal(timeline.memoSource.totalCount(), 2000)
  assert.equal(timeline.memoSource.getData(1999).memoId, '7')
  timeline.memoSource.reload([memo('1'), memo('1')])
  timeline.memoSource.append([memo('2')])
  assert.equal(timeline.memoSource.totalCount(), 2)
  assert.equal(copied, 0)
})

test('a coalesced left swipe can reveal only its own row and never executes an action', async () => {
  const timeline = new Timeline()
  timeline.compact = true
  const revealed = []
  timeline.finishSwipe = id => revealed.push(id)
  timeline.onAction = () => assert.fail('a swipe must not execute an action')
  timeline.onMenu = () => assert.fail('unexpected drawer')
  for (const [x, id] of [[208, 'short'], [70, ''], [70, 'm2']]) {
    touch(timeline, TouchType.Down, 230, 130, 0, id)
    touch(timeline, TouchType.Move, x, 128, 0, id)
    touch(timeline, TouchType.Up, x, 128, 0, id)
  }
  await new Promise(resolve => setTimeout(resolve, 0))
  assert.deepEqual(revealed, ['m2'])
})

test('only a deliberate right swipe on the compact timeline opens the drawer', () => {
  const timeline = new Timeline()
  let opened = 0
  timeline.onMenu = () => opened++
  const drag = (x, y) => {
    touch(timeline, TouchType.Down, 110, 200)
    touch(timeline, TouchType.Move, 110 + x / 2, 200 + y / 2)
    touch(timeline, TouchType.Up, 110 + x, 200 + y)
  }
  drag(120, 2) // split view
  timeline.compact = true
  drag(6, 2)
  drag(-104, 1)
  drag(120, -102)
  drag(80, 190)
  assert.equal(opened, 0)
  drag(97, -19)
  assert.equal(opened, 1)
  // Synthesized input can supply only the changed touch, even on pointer down.
  touch(timeline, TouchType.Down, 90, 180, 0)
  touch(timeline, TouchType.Up, 160, 190)
  assert.equal(opened, 2)
})

test('closing an item, scrolling, reversing direction or cancelling cannot also open the drawer', () => {
  const timeline = new Timeline()
  timeline.compact = true
  timeline.onMenu = () => assert.fail('unexpected drawer')
  timeline.swipedId = 'm1'
  touch(timeline, TouchType.Down, 10, 40)
  assert.equal(timeline.closeActions(), true)
  assert.equal(timeline.closeActions(), false)
  touch(timeline, TouchType.Up, 190, 42)

  for (const step of [
    [TouchType.Move, 103, 85], [TouchType.Move, 60, 40],
    [TouchType.Cancel, 120, 40], [TouchType.Down, 110, 40, 2]
  ]) {
    touch(timeline, TouchType.Down, 100, 40)
    touch(timeline, ...step)
    touch(timeline, TouchType.Up, 240, 45)
  }
})

const reuseFnMatch = timelineSrc.match(/export function cardReuseId[\s\S]*?\n\}/)
assert.ok(reuseFnMatch, 'cardReuseId should be exported from Timeline.ets')
const { cardReuseId } = await import(moduleUrl(reuseFnMatch[0]))

function att(id, type, extra = {}) {
  return {
    attachmentId: id,
    filename: id,
    url: '/files/' + id,
    type,
    size: 1024,
    createdAt: 1700000000000,
    ...extra
  }
}

test('cardReuseId partitions attachment layout shapes and relation suffixes cleanly', () => {
  const rel = [memo('r1')]

  assert.equal(cardReuseId(memo('m0')), 't')
  assert.equal(cardReuseId(memo('m0r', { relations: rel })), 'tr')

  assert.equal(cardReuseId(memo('m1', { attachments: [att('a1', 'image/jpeg')] })), 'v1')
  assert.equal(cardReuseId(memo('m1v', { attachments: [att('a1', 'video/mp4')] })), 'v1')
  assert.equal(cardReuseId(memo('m1c', { attachments: [att('a1', 'application/octet-stream', { coverUrl: '/c.jpg' })] })), 'v1')
  assert.equal(cardReuseId(memo('m1r', { attachments: [att('a1', 'image/png')], relations: rel })), 'v1r')

  assert.equal(cardReuseId(memo('m2', { attachments: [att('a1', 'image/jpeg'), att('a2', 'image/png')] })), 'vg')
  assert.equal(cardReuseId(memo('m2r', {
    attachments: [att('a1', 'image/jpeg'), att('a2', 'video/mp4'), att('a3', 'image/webp')],
    relations: rel
  })), 'vgr')

  assert.equal(cardReuseId(memo('m3', { attachments: [att('a1', 'audio/mpeg')] })), 'a')
  assert.equal(cardReuseId(memo('m3m', { attachments: [att('a1', 'audio/mp4'), att('a2', 'audio/ogg')] })), 'a')
  assert.equal(cardReuseId(memo('m3r', { attachments: [att('a1', 'audio/mpeg')], relations: rel })), 'ar')

  assert.equal(cardReuseId(memo('m4', { attachments: [att('a1', 'application/pdf')] })), 'm')
  assert.equal(cardReuseId(memo('m4r', { attachments: [att('a1', 'application/pdf')], relations: rel })), 'mr')
  assert.equal(cardReuseId(memo('m5', { attachments: [att('a1', 'image/jpeg'), att('a2', 'audio/mpeg')] })), 'm')
  assert.equal(cardReuseId(memo('m6', { attachments: [att('a1', 'image/jpeg'), att('a2', 'application/pdf')] })), 'm')
  assert.equal(cardReuseId(memo('m7', { attachments: [att('a1', 'audio/mpeg'), att('a2', 'application/pdf')], relations: rel })), 'mr')
})

test('AttachmentView isolates audio StorageProps, uses media ImageAlt placeholder, and keys single visual', () => {
  const attachmentSrc = source('components/AttachmentView')
  const audioRowIdx = attachmentSrc.indexOf('struct AudioRow')
  const attachmentViewIdx = attachmentSrc.indexOf('export struct AttachmentView')
  assert.ok(audioRowIdx > -1 && attachmentViewIdx > audioRowIdx)

  const audioRowSection = attachmentSrc.slice(audioRowIdx, attachmentViewIdx)
  const attachmentViewSection = attachmentSrc.slice(attachmentViewIdx)

  assert.match(audioRowSection, /@StorageProp\('audio\.activeId'\)/)
  assert.match(audioRowSection, /@StorageProp\('audio\.state'\)/)
  assert.doesNotMatch(attachmentViewSection, /@StorageProp\('audio\./)

  const imageCalls = attachmentViewSection.match(/Image\(/g) || []
  const altCalls = attachmentViewSection.match(/\.alt\(\{\s*placeholder:\s*\$r\('app\.media\.img_placeholder'\),\s*error:\s*\$r\('app\.media\.img_placeholder'\)\s*\}\)/g) || []
  assert.equal(imageCalls.length, 2)
  assert.equal(altCalls.length, imageCalls.length)
  assert.doesNotMatch(attachmentSrc, /\.alt\([^)]*app\.color\./)

  assert.match(attachmentViewSection, /ForEach\(\[this\.visualList\[0\]\],[\s\S]*?\(file: Attachment\) => file\.attachmentId\)/)

  const placeholderSvg = readFileSync(new URL('../entry/src/main/resources/base/media/img_placeholder.svg', import.meta.url), 'utf8')
  assert.match(placeholderSvg, /^<svg\b[^>]*viewBox="0 0 120 120"/)
  assert.match(placeholderSvg, /<\/svg>\s*$/)
})
