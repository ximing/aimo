import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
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

test('openSignIn wraps crypto initialization failures cleanly', async () => {
  const attemptUrl = new URL('../entry/src/main/ets/core/LoginAttempt.ts', import.meta.url).href
  const src = readFileSync(new URL('../entry/src/main/ets/core/UnifiedLogin.ets', import.meta.url), 'utf8')
    .replace(/^import .* from '@kit\..*$/gm, '')
    .replace("'./LoginAttempt'", "'" + attemptUrl + "'")
  const mod = await import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(src)).toString('base64'))
  globalThis.cryptoFramework = { createRandom: () => { throw new Error('boom') } }
  globalThis.util = { TextEncoder: { create: () => ({ encodeInto: s => new TextEncoder().encode(s) }) } }
  await assert.rejects(() => mod.openSignIn({ openLink: async () => {} }), /无法初始化安全登录请求/)
})
