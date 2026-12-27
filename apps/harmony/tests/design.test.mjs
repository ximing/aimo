import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { relativeStamp, formatClock, extractHost, fileBadge } from '../entry/src/main/ets/design/Tokens.ts'

function readPalette(path) {
  const raw = JSON.parse(readFileSync(new URL(path, import.meta.url), 'utf8'))
  const map = new Map()
  for (const item of raw.color) map.set(item.name, item.value)
  return map
}

function luminance(hex) {
  const clean = hex.replace('#', '')
  const rgb = [0, 2, 4].map(i => {
    const c = parseInt(clean.slice(i, i + 2), 16) / 255
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4)
  })
  return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
}

function contrast(a, b) {
  const l1 = luminance(a)
  const l2 = luminance(b)
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)
}

test('light and dark palettes declare identical keys and pass contrast checks', () => {
  const light = readPalette('../entry/src/main/resources/base/element/color.json')
  const dark = readPalette('../entry/src/main/resources/dark/element/color.json')
  assert.deepEqual([...light.keys()].sort(), [...dark.keys()].sort())

  for (const [name, palette] of [['light', light], ['dark', dark]]) {
    assert.ok(contrast(palette.get('ink'), palette.get('panel')) >= 7, `${name} ink/panel`)
    assert.ok(contrast(palette.get('ink'), palette.get('paper')) >= 7, `${name} ink/paper`)
    assert.ok(contrast(palette.get('link'), palette.get('panel')) >= 4.5, `${name} link/panel`)
    assert.ok(contrast(palette.get('link'), palette.get('tint')) >= 4.5, `${name} link/tint`)
    assert.ok(contrast(palette.get('category_fg'), palette.get('category_bg')) >= 4.5, `${name} category`)
    assert.ok(contrast(palette.get('amber_fg'), palette.get('amber_bg')) >= 4.5, `${name} amber`)
    assert.ok(contrast(palette.get('danger'), palette.get('panel')) >= 4.5, `${name} danger/panel`)
  }
  assert.ok(contrast('#FFFFFF', light.get('accent')) >= 4.2, 'light white/accent')
})

test('design helpers format relative timestamps, clocks, hosts and file badges', () => {
  const now = Date.now()
  assert.equal(relativeStamp(now - 10_000), '刚刚')
  assert.equal(relativeStamp(now - 12 * 60_000), '12 分钟前')
  assert.equal(relativeStamp(0), '')

  assert.equal(formatClock(0), '00:00')
  assert.equal(formatClock(65_400), '01:05')
  assert.equal(formatClock(-500), '00:00')

  assert.equal(extractHost('https://www.example.com/path/to/doc?a=1'), 'example.com')
  assert.equal(extractHost('http://aimo.plus/notes'), 'aimo.plus')

  assert.equal(fileBadge('video/mp4', 'clip.mp4'), 'VIDEO')
  assert.equal(fileBadge('application/octet-stream', 'movie.mov'), 'VIDEO')
  assert.equal(fileBadge('application/octet-stream', 'demo.mkv'), 'VIDEO')
  assert.equal(fileBadge('application/octet-stream', 'stream.webm'), 'VIDEO')
  assert.equal(fileBadge('application/pdf', 'spec.pdf'), 'PDF')
  assert.equal(fileBadge('text/plain', 'readme.md'), 'TXT')
  assert.equal(fileBadge('application/zip', 'archive.zip'), 'ZIP')
  assert.equal(fileBadge('application/octet-stream', 'unknown.bin'), 'FILE')
})
