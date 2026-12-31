import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

const source = name => readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '')

async function fixture() {
  const script = `
    export const messages = []
    export const watchers = []
    export const removed = []
    export const hiAppEvent = {
      domain: { OS: 'OS' },
      event: { APP_CRASH: 'crash', APP_FREEZE: 'freeze', APP_LAUNCH: 'launch', MAIN_THREAD_JANK: 'main', SCROLL_JANK: 'scroll' },
      addWatcher: value => watchers.push(value),
      removeWatcher: value => removed.push(value)
    }
    const log = (...args) => messages.push(args)
    const hilog = { error: log, info: log, warn: log }
    class UIAbility {}
    ${source('core/Health')}
    ${source('entryability/EntryAbility')}
    // ${Math.random()}
  `
  return import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(script)).toString('base64'))
}

test('system event watcher is detachable, deduplicated and logs only known names and numeric metrics', async () => {
  const health = await fixture()
  health.watchHealth()
  health.watchHealth()
  assert.equal(health.watchers.length, 1)
  const watcher = health.watchers[0]
  assert.deepEqual(watcher.appEventFilters[0].names.toSorted(), ['crash', 'freeze', 'launch', 'main', 'scroll'])
  const group = name => ({
    name,
    appEventInfos: [{ params: { stack: 'private-data', duration: 750, max_app_frametime: 'private-data', animation_finish_time: 521 } }]
  })
  watcher.onReceive('other', [group('main')])
  assert.equal(health.messages.length, 0)
  watcher.onReceive('OS', ['main', 'crash', 'scroll', 'launch', 'freeze', 'private-data'].map(group))
  assert.equal(health.messages.length, 7)
  assert.ok(health.messages.flat().includes(521))
  assert.ok(health.messages.flat().includes(750))
  new health.default().onRejection({ name: 'private-data', message: 'private-data' })
  assert.doesNotMatch(JSON.stringify(health.messages), /private-data/)
  health.unwatchHealth()
  health.unwatchHealth()
  assert.deepEqual(health.removed, [watcher])
})

test('an unavailable system watcher never blocks app startup and can be retried', async () => {
  const health = await fixture()
  const add = health.hiAppEvent.addWatcher
  health.hiAppEvent.addWatcher = () => { throw new Error('unavailable') }
  health.watchHealth()
  health.unwatchHealth()
  assert.equal(health.removed.length, 0)
  health.hiAppEvent.addWatcher = add
  health.watchHealth()
  assert.equal(health.watchers.length, 1)
  health.unwatchHealth()
})
