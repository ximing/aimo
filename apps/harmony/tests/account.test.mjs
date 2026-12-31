import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'

// Execute the native modules' actual TypeScript logic. Only the OS and HTTP edges
// are substituted, so no credentials, account or provider access is needed.
async function fixture() {
  const source = ['Preferences', 'Push'].map(file => {
    const url = new URL('../entry/src/main/ets/account/' + file + '.ets', import.meta.url)
    return readFileSync(url, 'utf8').replace(/^import .*$/gm, '')
  }).join('\n')
  const mock = `
    export const storage = new Map()
    export const log = []
    export const options = {
      allowed: true, configured: true, deny: false, token: 'device-1', failRemove: false,
    }
    const preferences = {
      getPreferencesSync: () => ({
        getSync: (key, fallback) => storage.get(key) ?? fallback,
        putSync: (key, value) => storage.set(key, value),
        flush: async () => {
          if (options.diskFull) throw new Error('disk full')
        },
      }),
    }
    const ConfigurationConstant = {
      ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1 },
    }
    const notificationManager = {
      isNotificationEnabled: async () => options.allowed,
      requestEnableNotification: async () => {
        log.push('request')
        if (options.deny) throw new Error('denied')
        options.allowed = true
      },
    }
    const pushService = {
      on: (_, __, callback) => { options.rotate = callback },
      off: () => { options.rotate = undefined },
      getToken: async () => options.token,
      deleteToken: async () => { log.push('revoke') },
    }
    const api = {
      get: async (path) => { log.push(path); return { enabled: options.configured } },
      post: async (path, body) => {
        log.push([path, body])
        return { id: 'row-' + body.token, provider: body.provider }
      },
      delete: async (path) => {
        log.push(path)
        if (options.failRemove) throw new Error('offline')
      },
    }
  `
  const code = mock + stripTypeScriptTypes(source)
  const moduleUrl = 'data:text/javascript;base64,' + Buffer.from(code).toString('base64')
  const account = await import(moduleUrl + '#' + crypto.randomUUID())
  account.initAccount({ getApplicationContext: () => ({ setColorMode: v => account.log.push(v) }) })
  return account
}

test('release manifest pins the official Push Kit client id', async () => {
  const module = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8'))
  const client = module.module.metadata.find(item => item.name === 'client_id')
  assert.equal(client.value, '6917625474028941954')
  assert.equal(client.value.includes('$'), false)
})

test('theme follows the OS by default and restores the saved override', async () => {
  const account = await fixture()
  const restored = []
  await account.changeTheme('dark')
  account.initAccount({ getApplicationContext: () => ({ setColorMode: v => restored.push(v) }) })
  await account.changeTheme('light')
  await account.changeTheme('')
  assert.deepEqual(account.log, [-1, 0])
  assert.deepEqual(restored, [0, 1, -1])
})

test('failed preference persistence restores the old palette and stored value', async () => {
  const account = await fixture()
  await account.changeTheme('dark')
  account.options.diskFull = true
  await assert.rejects(account.changeTheme('light'), /无法保存/)
  assert.equal(account.readPreference('theme'), 'dark')
  assert.equal(account.log.at(-1), 0)
})

test('switching accounts without explicit logout does not inherit push permission', async () => {
  const account = await fixture()
  await assert.rejects(account.setPushEnabled('first', true, {}), /登录状态/)
  assert.deepEqual(account.log, [-1])
  await account.syncPush('first')
  await account.setPushEnabled('first', true, {})
  await account.syncPush('second')
  assert.equal(account.log.at(-1), 'revoke')
  assert.equal(account.isPushEnabled('first'), false)
  assert.equal(account.isPushEnabled('second'), false)
  await assert.rejects(account.setPushEnabled('first', true, {}), /登录状态/)
})

test('cold and warm notification handlers accept known destinations and validated memo ids', async () => {
  const account = await fixture()
  const want = id => ({ parameters: { aimoTarget: 'memo', aimoMemoId: id } })
  assert.equal(account.notificationMemoId(want('m-A_12')), 'm-A_12')
  for (const invalid of ['..', 'm/a', '', 'x'.repeat(192), 123, null]) {
    assert.equal(account.notificationMemoId(want(invalid)), '')
  }
  assert.equal(account.notificationMemoId({}), '')
  assert.ok(account.notificationIsReview({ parameters: { aimoTarget: 'review' } }))
  assert.equal(account.notificationMemoId({ parameters: { aimoMemoId: 'abc' } }), '')
})

test('logged-out token rotation, a new account and unavailable service do not enroll', async () => {
  const account = await fixture()
  account.watchPushToken({})
  account.options.rotate('ignored')
  await account.syncPush()
  await account.syncPush('first')
  assert.deepEqual(account.log, [-1])
  account.options.configured = false
  account.options.allowed = false
  await assert.rejects(account.setPushEnabled('first', true, {}), /尚未开通/)
  assert.deepEqual(account.log, [-1, '/push-devices/harmonyos'])
  account.options.configured = true
  account.options.deny = true
  await assert.rejects(account.setPushEnabled('first', true, {}), /允许/)
  assert.equal(account.log.at(-1), 'request')
  assert.equal(account.isPushEnabled('first'), false)
})

test('enrollment rotates only this installation and logout clears server and local registration', async () => {
  const account = await fixture()
  await account.syncPush('first')
  await account.setPushEnabled('first', true, {})
  assert.equal(account.isPushEnabled('first'), true)
  assert.equal(account.isPushEnabled('second'), false)
  account.watchPushToken({})
  account.options.rotate('device-2')
  await account.removePush()
  assert.equal(account.isPushEnabled('first'), false)
  assert.deepEqual(account.log.slice(-3), [
    ['/push-devices', { provider: 'harmonyos', token: 'device-2', previousId: 'row-device-1' }],
    '/push-devices/harmonyos/row-device-2', 'revoke',
  ])
  const count = account.log.length
  account.options.rotate('ignored')
  account.unwatchPushToken()
  await account.syncPush()
  await account.syncPush('second')
  assert.equal(account.log.length, count)
})

test('a revoked system permission opts out without triggering a request again', async () => {
  const account = await fixture()
  await account.syncPush('first')
  await account.setPushEnabled('first', true, {})
  account.options.allowed = false
  await account.syncPush('first')
  assert.deepEqual(account.log.slice(-2), ['/push-devices/harmonyos/row-device-1', 'revoke'])
  assert.equal(account.isPushEnabled('first'), false)
})

test('a failed logout still revokes the token and avoids automatic re-enrollment', async () => {
  const account = await fixture()
  await account.syncPush('first')
  await account.setPushEnabled('first', true, {})
  account.options.failRemove = true
  await assert.rejects(account.removePush(), /未能确认/)
  assert.equal(account.isPushEnabled('first'), false)
  await account.syncPush('first')
  assert.equal(account.log.at(-1), 'revoke')
})

test('cold-start expiry can invalidate a saved registration before the account loads', async () => {
  const previous = await fixture()
  await previous.syncPush('first')
  await previous.setPushEnabled('first', true, {})
  const account = await fixture()
  for (const [key, value] of previous.storage) account.storage.set(key, value)
  assert.equal(account.isPushEnabled('first'), true)
  account.expirePush()
  await account.syncPush('second')
  assert.deepEqual(account.log, [-1, 'revoke'])
  assert.equal(account.isPushEnabled('first'), false)
})

test('401 expiry cancels queued enrollment without issuing authenticated requests', async () => {
  const account = await fixture()
  await account.syncPush('first')
  await account.setPushEnabled('first', true, {})
  const count = account.log.length
  const queued = account.syncPush('first')
  account.expirePush()
  await queued
  await account.syncPush('second')
  assert.equal(account.isPushEnabled('first'), false)
  assert.deepEqual(account.log.slice(count), ['revoke'])
})

test('repeated onPageShow syncPush deduplicates unchanged tokens while token rotation still posts', async () => {
  const account = await fixture()
  await account.syncPush('first')
  await account.setPushEnabled('first', true, {})
  const postsAfterEnable = account.log.filter(e => Array.isArray(e) && e[0] === '/push-devices').length
  assert.equal(postsAfterEnable, 1)

  // Repeated onPageShow syncPush calls within 60s skip redundant POST /push-devices.
  await account.syncPush('first')
  await account.syncPush('first')
  assert.equal(account.log.filter(e => Array.isArray(e) && e[0] === '/push-devices').length, 1)

  // Explicit token rotation with the same token is also deduplicated.
  account.watchPushToken({})
  account.options.rotate('device-1')
  await account.syncPush('first')
  assert.equal(account.log.filter(e => Array.isArray(e) && e[0] === '/push-devices').length, 1)

  // Rotating to a genuinely new token still posts to /push-devices.
  account.options.rotate('device-2')
  await account.syncPush('first')
  assert.equal(account.log.filter(e => Array.isArray(e) && e[0] === '/push-devices').length, 2)
  assert.deepEqual(account.log.filter(e => Array.isArray(e) && e[0] === '/push-devices').at(-1), [
    '/push-devices', { provider: 'harmonyos', token: 'device-2', previousId: 'row-device-1' }
  ])
  account.unwatchPushToken()
})
