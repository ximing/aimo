import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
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
