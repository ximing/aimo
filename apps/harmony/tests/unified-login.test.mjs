import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { stripTypeScriptTypes } from 'node:module'
import { activeVerifier, browserCode, callbackPrefix } from '../entry/src/main/ets/core/LoginAttempt.ts'

test('only the registered application return link carries an eight-digit code', () => {
  const module = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8')).module
  const entry = module.abilities.find(a => a.name === module.mainElement)
  const skills = entry.skills.filter(s => s.actions.includes('ohos.want.action.viewData'))
  assert.ok(skills.some(s => s.uris?.some(u => u.scheme === 'aimonotes' && u.host === 'auth' && u.path === 'callback')))
  assert.equal(entry.launchType,'singleton')
  const url = 'aimonotes://auth/callback?code=01234567'
  assert.equal(browserCode(url),'01234567')
  for (const invalid of [url+'0',url+'&code=12345678',url+'#extra',url.replace('auth','evil'),callbackPrefix+'error=oidc_failed','https://auth/callback?code=01234567']) {
    assert.equal(browserCode(invalid),'')
  }
})

test('only an unexpired login attempt survives application restart', () => {
  const start = 1798311000000
  const value = 'c'.repeat(64)
  const saved = start + ':' + value
  assert.equal(activeVerifier(saved,start+600001),value)
  assert.equal(activeVerifier(saved,start+690000),'')
  assert.equal(activeVerifier(saved,start-1),'')
  assert.equal(activeVerifier(saved+'1',start),'')
  assert.equal(activeVerifier('',start),'')
})

async function loginKit(missing = '') {
  const attemptUrl = new URL('../entry/src/main/ets/core/LoginAttempt.ts', import.meta.url).href
  const provider = readFileSync(new URL('../entry/src/main/ets/core/LoginCrypto.ts', import.meta.url), 'utf8')
    .replace(/^import .* from '@kit\..*$/gm, '')
  const src = readFileSync(new URL('../entry/src/main/ets/core/UnifiedLogin.ets', import.meta.url), 'utf8')
    .replace(/^import .* from '@kit\..*$/gm, '')
    .replace("import { loginCrypto } from './LoginCrypto'", '')
    .replace("'./LoginAttempt'", "'" + attemptUrl + "'")
  const fixture = [
    'const canIUse = name => name !== ' + JSON.stringify(missing),
    'export const cryptoFramework = {}, asset = {}',
    'const util = { TextEncoder: { create: () => ({ encodeInto: s => new TextEncoder().encode(s) }) } }',
    provider, src,
  ].join('\n')
  return import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(fixture)).toString('base64'))
}

test('openSignIn wraps crypto initialization failures cleanly', async () => {
  const kit = await loginKit('failed-init')
  kit.cryptoFramework.createRandom = () => { throw new Error('boom') }
  await assert.rejects(() => kit.openSignIn({ openLink: assert.fail }), /无法初始化安全登录请求/)
})

test('login requires all crypto capabilities before generating or saving a request or opening the browser', async () => {
  for (const suffix of ['', '.Rand', '.MessageDigest']) {
    const kit = await loginKit('SystemCapability.Security.CryptoFramework' + suffix)
    const calls = []
    kit.cryptoFramework.createRandom = () => calls.push('random')
    kit.asset.addSync = () => calls.push('save')
    await assert.rejects(() => kit.openSignIn({ openLink: () => calls.push('open') }), /当前设备不支持安全登录/)
    assert.deepEqual(calls, [])
  }
})

test('supported devices retain a 32-byte verifier in local assets and send only its SHA256 challenge', async () => {
  const kit = await loginKit()
  const bytes = new Uint8Array(32).fill(10)
  const verifier = Buffer.from(bytes).toString('hex')
  const expected = createHash('sha256').update(verifier).digest('hex')
  kit.cryptoFramework.createRandom = () => ({
    generateRandomSync(length) { assert.equal(length, 32); return { data: bytes } }
  })
  kit.cryptoFramework.createMd = name => {
    assert.equal(name, 'SHA256')
    const hash = createHash(name)
    return { updateSync: input => hash.update(input.data), digestSync: () => ({ data: hash.digest() }) }
  }
  let saved
  Object.assign(kit.asset, {
    Tag: { ALIAS: 1, SECRET: 2, ACCESSIBILITY: 3, SYNC_TYPE: 4, CONFLICT_RESOLUTION: 5 },
    Accessibility: { DEVICE_UNLOCKED: 10 }, SyncType: { NEVER: 20 }, ConflictResolution: { OVERWRITE: 30 },
    addSync: map => { saved = map }
  })
  let link
  await kit.openSignIn({ openLink: async url => { link = url } })
  assert.equal(activeVerifier(new TextDecoder().decode(saved.get(kit.asset.Tag.SECRET)), Date.now()), verifier)
  assert.equal(saved.get(kit.asset.Tag.ACCESSIBILITY), kit.asset.Accessibility.DEVICE_UNLOCKED)
  assert.equal(saved.get(kit.asset.Tag.SYNC_TYPE), kit.asset.SyncType.NEVER)
  assert.equal(link, 'https://aimo.plus/api/v1/auth/oidc/start?client=harmony&challenge=' + expected)
})
