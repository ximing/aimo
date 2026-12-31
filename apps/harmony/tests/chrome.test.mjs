import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'

const source = readFileSync(new URL('../entry/src/main/ets/design/Chrome.ets', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '')
const code = stripTypeScriptTypes(source)
const { resourceColor } = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'))

test('system bar colors stay opaque when a resource omits alpha', () => {
  assert.equal(resourceColor(0xf5f6f7), '#fff5f6f7')
  assert.equal(resourceColor(0xfff5f6f7), '#fff5f6f7')
  assert.equal(resourceColor(0xff161b1a - 0x100000000), '#ff161b1a')
})
