import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { stripTypeScriptTypes } from 'node:module'

const readEts = name => readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
const toUrl = text => 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(text)).toString('base64')

const protocolUrl = toUrl(readEts('core/Protocol'))
const locationUrl = toUrl(readEts('editor/LocationData'))
const editorDataUrl = toUrl(readEts('editor/EditorData')
  .replace("'../core/Protocol'", "'" + protocolUrl + "'")
  .replace("'./LocationData'", "'" + locationUrl + "'"))

const {
  normalizeLocation,
  sameLocation,
  formatCoordinates,
  formatLocationLabel,
  formatLocationSubtitle,
  isMainlandOrSar,
  locationFromGeoAddress,
  locationFromSiteReverse,
  locationFromMapChoice,
  mapKitErrorMessage
} = await import(locationUrl)
const { checkDraft, memoWrite } = await import(editorDataUrl)

const core = 'SystemCapability.Location.Location.Core'
const geocoder = 'SystemCapability.Location.Location.Geocoder'
const mapCore = 'SystemCapability.Map.Core'
const context = {applicationInfo:{}}

function locationService(t, ...supported) {
  const service = readEts('editor/LocationService')
    .replace(/^import .* from '@kit\..*$/gm, '')
    .replaceAll("import('@ohos.geoLocationManager')", "loader.load()")
    .replace("import { api } from '../core/Api';", "export const api = {};")
    .replaceAll("'./LocationData'", "'" + locationUrl + "'")
  return import(toUrl([
    'export const permissions = {checkAccessTokenSync:()=>0}',
    'const abilityAccessCtrl = {createAtManager:()=>permissions, GrantStatus:{PERMISSION_GRANTED:0}}',
    'export const capabilities = new Set(' + JSON.stringify(supported) + ')',
    'const canIUse = capability => capabilities.has(capability)',
    'export const geoLocationManager = {isLocationEnabled:()=>true, LocatingPriority:{}}',
    'export const loader = {load: async () => ({default:geoLocationManager})}',
    'export const sceneMap = {}, map = {}, site = {}',
    'const mapCommon = {CoordinateType:{WGS84:0, GCJ02:1}}',
    service
  ].join('\n')) + '#' + encodeURIComponent(t.name))
}

test('without location support, skip permission and GPS, and keep map selection optional', async t => {
  const { permissions, loader, sceneMap, capabilities, locateCurrentPosition, pickLocationOnMap } =
    await locationService(t, mapCore)
  const calls = []
  permissions.checkAccessTokenSync = () => { calls.push('permission'); return 0 }
  loader.load = async () => { calls.push('load'); throw new Error('unavailable') }
  await assert.rejects(locateCurrentPosition(context), /暂不支持定位，请手动填写位置/)
  sceneMap.chooseLocation = async (_, options) => {
    calls.push('choose')
    assert.equal('location' in options, false)
    return {name:'公园', location:{latitude:39.9, longitude:116.4}}
  }
  assert.equal((await pickLocationOnMap(context)).name, '公园')
  capabilities.delete(mapCore)
  await assert.rejects(pickLocationOnMap(context), /暂不支持地图选点/)
  assert.deepEqual(calls, ['choose'])
})

test('a failed module load leaves manual entry and the default map center available', async t => {
  const { loader, permissions, sceneMap, locateCurrentPosition, pickLocationOnMap } = await locationService(t, core, mapCore)
  const calls = []
  loader.load = async () => { calls.push('load'); throw new Error('missing module') }
  permissions.checkAccessTokenSync = () => { calls.push('permission'); return 0 }
  await assert.rejects(locateCurrentPosition(context), /定位服务暂不可用.*手动填写位置/)
  assert.deepEqual(calls, ['load'])
  sceneMap.chooseLocation = async (_, options) => {
    assert.equal('location' in options, false)
    return {name:'公园', location:{latitude:39.9, longitude:116.4}}
  }
  assert.equal((await pickLocationOnMap(context)).name, '公园')
  assert.deepEqual(calls, ['load', 'permission', 'load'])
})

for (const phase of ['position', 'cached fix', 'geocoder', 'map center']) {
  test('cancellation while importing the location module for ' + phase + ' stops further work', async t => {
    const { permissions, loader, geoLocationManager: geo, api, map, sceneMap, locateCurrentPosition, pickLocationOnMap } =
      await locationService(t, core, geocoder, mapCore)
    const calls = []
    let active = true
    let loading = phase === 'position' || phase === 'map center'
    loader.load = async () => {
      if (loading) {
        await Promise.resolve()
        active = false
      }
      return {default:geo}
    }
    permissions.checkAccessTokenSync = () => { if (!active) calls.push('permission'); return 0 }
    geo.isLocationEnabled = () => { if (!active) calls.push('switch'); return true }
    geo.getCurrentLocation = async () => {
      if (!active) calls.push('position')
      loading = true
      if (phase === 'cached fix') throw new Error('timeout')
      return {latitude:39.9, longitude:116.4}
    }
    geo.getLastLocation = () => calls.push('cache')
    geo.isGeocoderAvailable = () => { calls.push('probe'); return true }
    geo.getAddressesFromLocation = () => calls.push('geocode')
    api.get = () => calls.push('server')
    map.rectifyCoordinate = () => calls.push('convert')
    sceneMap.chooseLocation = () => calls.push('choose')
    if (phase === 'map center') {
      assert.equal(await pickLocationOnMap(context, undefined, () => active), undefined)
    } else {
      await assert.rejects(locateCurrentPosition(context, () => active), /取消/)
    }
    assert.equal(active, false)
    assert.deepEqual(calls, [])
  })
}

test('leaving during map conversion skips both fallback conversion and the picker', async t => {
  const { map, sceneMap, pickLocationOnMap } = await locationService(t, mapCore)
  let active = true
  const calls = []
  map.rectifyCoordinate = async () => { calls.push('rectify'); active = false; throw new Error('offline') }
  map.convertCoordinateSync = () => calls.push('convert')
  sceneMap.chooseLocation = () => calls.push('choose')
  const point = {latitude:39.9, longitude:116.4, coordinateType:'WGS84'}
  assert.equal(await pickLocationOnMap(context, point, () => active), undefined)
  assert.deepEqual(calls, ['rectify'])
})

test('system geocoder requires its own capability and cancelled lookups never forward coordinates', async t => {
  const { geoLocationManager: geo, capabilities, api, locateCurrentPosition } = await locationService(t, core)
  const calls = []
  geo.getCurrentLocation = async () => ({latitude:39.9, longitude:116.4})
  geo.isGeocoderAvailable = () => { calls.push('probe'); return true }
  geo.getAddressesFromLocation = async () => [{placeName:'本地名称'}]
  api.get = async () => { calls.push('server'); return {location:{name:'服务端名称'}} }
  assert.equal((await locateCurrentPosition(context)).name, '服务端名称')
  assert.deepEqual(calls, ['server'])
  capabilities.add(geocoder)
  assert.equal((await locateCurrentPosition(context)).name, '本地名称')
  let active = true
  geo.getAddressesFromLocation = async () => { active = false; return [] }
  await assert.rejects(locateCurrentPosition(context, () => active), /取消/)
  assert.deepEqual(calls, ['server', 'probe', 'probe'])
})

test('inactive requests skip permission and cached coordinates, and ignore late map choices', async t => {
  const { permissions, geoLocationManager: geo, sceneMap, locateCurrentPosition, pickLocationOnMap } =
    await locationService(t, core, mapCore)
  const calls = []
  permissions.checkAccessTokenSync = () => { calls.push('permission'); return 0 }
  geo.getLastLocation = () => calls.push('cache')
  let active = false
  await assert.rejects(locateCurrentPosition(context, () => active), /取消/)
  assert.equal(await pickLocationOnMap(context, undefined, () => active), undefined)
  assert.deepEqual(calls, [])
  active = true
  geo.getCurrentLocation = async () => { active = false; throw new Error('timeout') }
  await assert.rejects(locateCurrentPosition(context, () => active), /取消/)
  assert.deepEqual(calls, ['permission'])
  active = true
  const point = {latitude:39.9, longitude:116.4, coordinateType:'GCJ02'}
  sceneMap.chooseLocation = async () => { active = false; return {name:'公园', location:point} }
  assert.equal(await pickLocationOnMap(context, point, () => active), undefined)
})

test('cached locations must be fresh and accurate, cancelled updates cannot issue a reverse-geocoding request', async t => {
  const { geoLocationManager: geo, api, locateCurrentPosition } = await locationService(t, core)
  let requests = 0
  api.get = async () => { requests++; return {} }
  const position = {latitude:39.9, longitude:116.4, timeStamp:Date.now(), accuracy:20}
  geo.getCurrentLocation = async () => { throw new Error('timeout') }
  for (const change of [{timeStamp:Date.now() - 121000}, {timeStamp:Date.now() + 60000},
    {accuracy:201}, {accuracy:0}, {latitude:91}, {timeStamp:undefined}]) {
    geo.getLastLocation = () => ({...position, ...change})
    await assert.rejects(locateCurrentPosition(context), /重试或在地图上确认位置/)
  }
  assert.equal(requests, 0)
  geo.getLastLocation = () => position
  assert.equal((await locateCurrentPosition(context)).latitude, 39.9)
  assert.equal(requests, 1)
  let active = true
  geo.getCurrentLocation = async () => { active = false; return position }
  await assert.rejects(locateCurrentPosition(context, () => active), /取消/)
  assert.equal(requests, 1)
})

test('manual typing and recent-place selection interrupt an older location request before changing fields', async () => {
  const meta = readEts('editor/Metadata')
  const change = meta.slice(meta.indexOf('  private applyLocationFieldEdits'), meta.indexOf('  @Builder\n  private locationPicker'))
  const { Metadata } = await import(toUrl([
    'import {cloneLocation, normalizeLocation} from "' + locationUrl + '"',
    'export class Metadata { syncLocationDrafts() {}', change, '}'
  ].join('\n')))
  const fields = new Metadata()
  const before = []
  fields.onOverrideLocation = () => before.push(fields.location?.name)
  fields.applyLocationFieldEdits('manual', '')
  fields.selectRecentLocation({name:'recent'})
  assert.deepEqual(before, [undefined, 'manual'])
  assert.equal(fields.location.name, 'recent')
})

const platform = toUrl([
  "import * as fs from 'node:fs'",
  "import { randomUUID } from 'node:crypto'",
  'export const util = { generateRandomUUID: randomUUID, TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text) } } }',
  'export const offline = { accepted: () => false }',
  'export const disposeImport = () => {}',
  'export const isManaged = () => false',
  'export const io = { ...fs, accessSync: fs.existsSync, listFileSync: fs.readdirSync,',
  ' OpenMode: { CREATE: 64, WRITE_ONLY: 1, READ_ONLY: 0 },',
  ' readTextSync: p => fs.readFileSync(p, "utf8"), mkdirSync: p => fs.mkdirSync(p, { recursive: true }),',
  ' openSync: (p, mode) => ({ fd: fs.openSync(p, mode ? "w" : "r") }),',
  ' closeSync: file => fs.closeSync(file.fd), writeSync: (fd, data) => fs.writeSync(fd, Buffer.from(data)),',
  ' fsyncSync: fs.fsyncSync, renameSync: fs.renameSync, unlinkSync: fs.unlinkSync }'
].join('\n'))

const draftStoreCode = readEts('editor/DraftStore')
  .replace(/^import .* from '@kit\..*$/gm, '')
  .replace("'../core/Offline'", "'" + platform + "'")
  .replace("'./ImportFiles'", "'" + platform + "'")
  .replace("'./EditorData'", "'" + editorDataUrl + "'")
  .replace("'./LocationData'", "'" + locationUrl + "'")
  .replace(/^/, 'import { io as fs, util } from "' + platform + '";\n')

const { DraftStore } = await import(toUrl(draftStoreCode))

const baseDraft = () => ({
  content: '今天逛西湖',
  source: '',
  isPublic: false,
  categoryId: '',
  tags: [],
  relations: [],
  files: []
})

test('location normalization, equality, and formatting work cleanly', () => {
  assert.equal(normalizeLocation(undefined), undefined)
  assert.equal(normalizeLocation({ name: '   ', address: '' }), undefined)
  assert.deepEqual(
    normalizeLocation({
      name: '  西湖风景名胜区 ',
      address: ' 浙江省杭州市西湖区龙井路1号 ',
      latitude: 30.2429,
      longitude: 120.1487,
      coordinateType: 'GCJ02'
    }),
    {
      name: '西湖风景名胜区',
      address: '浙江省杭州市西湖区龙井路1号',
      latitude: 30.2429,
      longitude: 120.1487,
      coordinateType: 'GCJ02'
    }
  )
  assert.equal(sameLocation(undefined, { name: ' ' }), true)
  assert.equal(
    sameLocation(
      { name: 'A', latitude: 30.2, longitude: 120.1, coordinateType: 'WGS84' },
      { name: 'A', latitude: 30.2, longitude: 120.1, coordinateType: 'GCJ02' }
    ),
    false
  )
  assert.equal(formatCoordinates(30.24294, 120.14871), '30.2429, 120.1487')
  assert.equal(formatLocationLabel({ latitude: 30.2429, longitude: 120.1487 }), '30.2429, 120.1487')
  assert.equal(
    formatLocationSubtitle({ name: '西湖', address: '杭州市西湖区' }),
    '杭州市西湖区'
  )
  assert.equal(
    formatLocationSubtitle({ name: '西湖', address: '西湖', latitude: 30.2429, longitude: 120.1487 }),
    '30.2429, 120.1487'
  )
})

test('reverse geocode and map picker results normalize to MemoLocation', () => {
  const fromGeo = locationFromGeoAddress(39.9042, 116.4074, {
    placeName: '北京市东城区东长安街1号',
    countryName: '中国',
    administrativeArea: '北京市',
    locality: '北京市',
    subLocality: '东城区',
    roadName: '东长安街',
    premises: '1号'
  })
  assert.deepEqual(fromGeo, {
    name: '东长安街1号',
    address: '北京市东城区东长安街1号',
    country: '中国',
    province: '北京市',
    city: '北京市',
    district: '东城区',
    latitude: 39.9042,
    longitude: 116.4074,
    coordinateType: 'WGS84',
    source: 'gps'
  })

  const fromSite = locationFromSiteReverse(39.9042, 116.4074, {
    addressDescription: '北京市朝阳区望京SOHO',
    addressComponent: {
      countryName: '中国',
      adminLevel1: '北京市',
      locality: '北京市',
      subLocality1: '朝阳区'
    },
    pois: [{ name: '望京SOHO' }]
  })
  assert.deepEqual(fromSite, {
    name: '望京SOHO',
    address: '北京市朝阳区望京SOHO',
    country: '中国',
    province: '北京市',
    city: '北京市',
    district: '朝阳区',
    latitude: 39.9042,
    longitude: 116.4074,
    coordinateType: 'WGS84',
    source: 'gps'
  })

  const fromMapPoi = locationFromMapChoice({
    name: '故宫博物院',
    address: '北京市东城区景山前街4号',
    addressComponent: {
      countryName: '中国',
      adminLevel1: '北京市',
      locality: '北京市',
      subLocality1: '东城区'
    },
    location: { latitude: 39.918, longitude: 116.397 }
  })
  assert.deepEqual(fromMapPoi, {
    name: '故宫博物院',
    address: '北京市东城区景山前街4号',
    country: '中国',
    province: '北京市',
    city: '北京市',
    district: '东城区',
    latitude: 39.918,
    longitude: 116.397,
    coordinateType: 'GCJ02',
    source: 'map'
  })

  // Generic marker name falls back to address component / address.
  const fromGenericPin = locationFromMapChoice({
    name: '标记点',
    address: '上海市静安区南京西路',
    location: { latitude: 31.23, longitude: 121.45 },
    addressComponent: { subLocality1: '静安区', subLocality2: '南京西路街道' }
  })
  assert.equal(fromGenericPin.name, '静安区南京西路街道')
  assert.equal(fromGenericPin.coordinateType, 'GCJ02')
  assert.equal(fromGenericPin.district, '静安区')
  assert.equal(fromGenericPin.source, 'map')

  // Overseas and Taiwan use WGS84.
  assert.equal(isMainlandOrSar(39.918, 116.397), true)
  assert.equal(isMainlandOrSar(25.033, 121.565), false)
  assert.equal(isMainlandOrSar(37.7749, -122.4194), false)
  assert.match(mapKitErrorMessage(1002600003), /Map Kit/)
  assert.match(mapKitErrorMessage(1002600002), /网络/)
})

test('memoWrite includes, preserves, updates, and clears location cleanly', () => {
  const locA = {
    name: '天安门',
    address: '北京市东城区',
    latitude: 39.9087,
    longitude: 116.3975,
    coordinateType: 'GCJ02'
  }
  const locB = { name: '家里' }

  // New note with location
  const created = memoWrite({ ...baseDraft(), location: locA })
  assert.deepEqual(created.location, locA)

  // Editing without changing location omits location field
  const original = { memoId: 'm1', location: locA, attachments: [], tags: [], relations: [] }
  const untouched = memoWrite({ ...baseDraft(), location: { ...locA } }, original)
  assert.equal('location' in untouched, false)

  // Editing to another location sends the new object
  const updated = memoWrite({ ...baseDraft(), location: locB }, original)
  assert.deepEqual(updated.location, locB)

  // Clearing location sends explicit null
  const cleared = memoWrite(baseDraft(), original)
  assert.equal(cleared.location, null)

  // Invalid coordinates rejected by checkDraft
  assert.throws(
    () => checkDraft({ ...baseDraft(), location: { latitude: 95, longitude: 116 } }),
    /坐标无效/
  )
  assert.throws(
    () => checkDraft({ ...baseDraft(), location: { latitude: 39.9 } }),
    /坐标无效/
  )
})

test('DraftStore persists and restores location metadata', t => {
  const dir = mkdtempSync(join(tmpdir(), 'aimo-loc-draft-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const loc = {
    name: '朝阳公园',
    address: '北京市朝阳区朝阳公园南路1号',
    latitude: 39.9441,
    longitude: 116.4823,
    coordinateType: 'GCJ02'
  }
  const store = new DraftStore(dir, 'u1')
  store.write({ ...baseDraft(), location: loc })
  const restored = new DraftStore(dir, 'u1').read()
  assert.deepEqual(restored.values.location, loc)
})
