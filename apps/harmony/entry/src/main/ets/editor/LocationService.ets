import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import type { geoLocationManager } from '@kit.LocationKit';
import { map, mapCommon, sceneMap, site } from '@kit.MapKit';
import { api } from '../core/Api';
import type { MemoLocation } from '../core/Models';
import type { AddressComponentLike, GeoAddressLike, MapChoiceLike, NamedItemLike, ReverseGeocodeLike } from './LocationData';
import {
  isMainlandOrSar,
  locationFromGeoAddress,
  locationFromMapChoice,
  locationFromSiteReverse,
  mapKitErrorMessage,
  normalizeLocation,
  validCoordinate
} from './LocationData';

const LOCATE_TIMEOUT_MS = 10000;
// Only use a recent, reasonably precise fix as a fallback for "current location".
const LAST_FIX_MAX_AGE_MS = 120000;
const LAST_FIX_MAX_ACCURACY_M = 200;

function usableLastFix(last: geoLocationManager.Location): boolean {
  const age = Date.now() - last.timeStamp;
  return validCoordinate(last.latitude, last.longitude) && age >= 0 && age <= LAST_FIX_MAX_AGE_MS &&
    last.accuracy > 0 && last.accuracy <= LAST_FIX_MAX_ACCURACY_M;
}

interface RecentLocationItem {
  location?: MemoLocation;
  count?: number;
  lastUsedAt?: number;
}

interface RecentLocationsData {
  items?: RecentLocationItem[];
}

interface ServerReverseData {
  location?: MemoLocation;
}

function hasLocationPermission(context: common.UIAbilityContext): boolean {
  try {
    const manager = abilityAccessCtrl.createAtManager();
    return manager.checkAccessTokenSync(
      context.applicationInfo.accessTokenId,
      'ohos.permission.APPROXIMATELY_LOCATION'
    ) === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch {
    return false;
  }
}

export async function requestLocationPermission(context: common.UIAbilityContext,
  active: () => boolean = () => true): Promise<boolean> {
  if (!active()) return false;
  if (hasLocationPermission(context)) {
    return true;
  }
  try {
    const manager = abilityAccessCtrl.createAtManager();
    await manager.requestPermissionsFromUser(context, [
      'ohos.permission.APPROXIMATELY_LOCATION',
      'ohos.permission.LOCATION'
    ]);
    return active() && hasLocationPermission(context);
  } catch {
    return false;
  }
}

async function toMapLatLng(context: common.UIAbilityContext, loc: MemoLocation,
  active: () => boolean = () => true): Promise<mapCommon.LatLng | undefined> {
  if (!active() || !validCoordinate(loc.latitude, loc.longitude)) {
    return undefined;
  }
  const lat = loc.latitude as number;
  const lng = loc.longitude as number;
  const point: mapCommon.LatLng = { latitude: lat, longitude: lng };
  if (loc.coordinateType === 'GCJ02') {
    return point;
  }
  if (!canIUse('SystemCapability.Map.Core')) {
    return point;
  }
  try {
    const rectified = await map.rectifyCoordinate(context, [{
      coordinateType: mapCommon.CoordinateType.WGS84,
      location: point
    }]);
    if (!active()) return undefined;
    if (rectified && rectified.length > 0 && rectified[0].location) {
      return rectified[0].location;
    }
  } catch {
    // Fall back to synchronous conversion for mainland China coordinates.
  }
  if (!active()) return undefined;
  if (isMainlandOrSar(lat, lng)) {
    try {
      return map.convertCoordinateSync(mapCommon.CoordinateType.WGS84, mapCommon.CoordinateType.GCJ02, point);
    } catch {
      return point;
    }
  }
  return point;
}

async function systemAddress(lat: number, lng: number, active: () => boolean): Promise<GeoAddressLike | undefined> {
  if (!active() || !canIUse('SystemCapability.Location.Location.Geocoder')) return undefined;
  try {
    const geo = await import('@ohos.geoLocationManager');
    if (!active() || !geo.default.isGeocoderAvailable()) return undefined;
    const addresses = await geo.default.getAddressesFromLocation({
      latitude: lat,
      longitude: lng,
      maxItems: 1,
      locale: 'zh'
    });
    if (!active() || !addresses || addresses.length === 0) return undefined;
    const first = addresses[0];
    return {
      placeName: first.placeName,
      countryName: first.countryName,
      administrativeArea: first.administrativeArea,
      locality: first.locality,
      subLocality: first.subLocality,
      roadName: first.roadName,
      subRoadName: first.subRoadName,
      premises: first.premises
    };
  } catch {
    // Map Kit or the server may still resolve this location.
    return undefined;
  }
}

async function reverseGeocode(context: common.UIAbilityContext, lat: number, lng: number,
  active: () => boolean): Promise<MemoLocation> {
  const resolved = locationFromGeoAddress(lat, lng, await systemAddress(lat, lng, active));
  if (resolved.name || resolved.address) {
    return resolved;
  }

  if (active() && canIUse('SystemCapability.Map.Core')) {
    try {
      const mapPoint = await toMapLatLng(context, resolved, active);
      if (mapPoint && active()) {
        const result = await site.reverseGeocode(context, {
          location: mapPoint,
          language: 'zh',
          radius: 100
        });
        if (!active()) return resolved;
        const pois: NamedItemLike[] = [];
        for (const item of result.pois || []) {
          pois.push({ name: item.name });
        }
        const aois: NamedItemLike[] = [];
        for (const item of result.aois || []) {
          aois.push({ name: item.name });
        }
        const comp: AddressComponentLike | undefined = result.addressComponent ? {
          countryName: result.addressComponent.countryName,
          adminLevel1: result.addressComponent.adminLevel1,
          adminLevel2: result.addressComponent.adminLevel2,
          adminLevel3: result.addressComponent.adminLevel3,
          adminLevel4: result.addressComponent.adminLevel4,
          locality: result.addressComponent.locality,
          subLocality1: result.addressComponent.subLocality1,
          subLocality2: result.addressComponent.subLocality2
        } : undefined;
        const reverseLike: ReverseGeocodeLike = {
          addressDescription: result.addressDescription,
          addressComponent: comp,
          pois: pois,
          aois: aois
        };
        const formatted = locationFromSiteReverse(lat, lng, reverseLike);
        if (formatted.name || formatted.address) {
          return formatted;
        }
      }
    } catch {
      // Map Kit may be unavailable or offline; try server reverse geocode next.
    }
  }

  // Never pass cancelled coordinates to a subsequent session.
  if (!active()) return resolved;
  // Fallback to Aimo server reverse geocode so even devices without Map Kit get clean place names.
  try {
    const res = await api.get<ServerReverseData>(
      '/locations/reverse?lat=' + encodeURIComponent(String(lat)) +
      '&lng=' + encodeURIComponent(String(lng)) + '&coordinateType=WGS84'
    );
    if (!active()) return resolved;
    const serverLoc = normalizeLocation(res?.location);
    if (serverLoc && (serverLoc.name || serverLoc.address)) {
      serverLoc.source = 'gps';
      return serverLoc;
    }
  } catch {
    // Offline or older server without /locations/reverse; raw coordinates remain usable.
  }

  return resolved;
}

export async function loadRecentLocations(limit: number = 8): Promise<MemoLocation[]> {
  try {
    const res = await api.get<RecentLocationsData>('/locations/recent?limit=' + String(limit));
    const out: MemoLocation[] = [];
    for (const entry of res?.items || []) {
      const normalized = normalizeLocation(entry.location);
      if (normalized) {
        out.push(normalized);
      }
    }
    return out;
  } catch {
    return [];
  }
}

async function recentFix(context: common.UIAbilityContext,
  active: () => boolean): Promise<geoLocationManager.Location | undefined> {
  if (!active() || !canIUse('SystemCapability.Location.Location.Core') || !hasLocationPermission(context)) {
    return undefined;
  }
  try {
    const geo = await import('@ohos.geoLocationManager');
    if (!active()) return undefined;
    const last = geo.default.getLastLocation();
    return usableLastFix(last) ? last : undefined;
  } catch {
    // A cached location is optional for both locating and map selection.
    return undefined;
  }
}

export async function locateCurrentPosition(context: common.UIAbilityContext,
  active: () => boolean = () => true): Promise<MemoLocation> {
  if (!active()) throw new Error('已取消定位');
  if (!canIUse('SystemCapability.Location.Location.Core')) {
    throw new Error('当前设备暂不支持定位，请手动填写位置');
  }
  const geo = await import('@ohos.geoLocationManager').catch((): undefined => undefined);
  if (!active()) throw new Error('已取消定位');
  if (!geo) throw new Error('定位服务暂不可用，请重试或手动填写位置');

  const granted = await requestLocationPermission(context, active);
  if (!active()) throw new Error('已取消定位');
  if (!granted) {
    throw new Error('请在系统设置中允许 Aimo 获取位置权限');
  }
  let enabled = true;
  try {
    enabled = geo.default.isLocationEnabled();
  } catch {
    // A failed switch query does not rule out a successful location request.
  }
  if (!enabled) throw new Error('请先在系统设置中开启位置服务');

  let position: geoLocationManager.Location | undefined = undefined;
  try {
    position = await geo.default.getCurrentLocation({
      locatingPriority: geo.default.LocatingPriority.PRIORITY_LOCATING_SPEED,
      locatingTimeoutMs: LOCATE_TIMEOUT_MS
    });
  } catch {
    position = await recentFix(context, active);
  }
  if (!active()) throw new Error('已取消定位');
  if (!position || !validCoordinate(position.latitude, position.longitude)) {
    throw new Error('暂无可靠的当前位置，请重试或在地图上确认位置');
  }
  const resolved = await reverseGeocode(context, position.latitude, position.longitude, active);
  if (!active()) throw new Error('已取消定位');
  return resolved;
}

export async function pickLocationOnMap(
  context: common.UIAbilityContext,
  current?: MemoLocation,
  active: () => boolean = () => true
): Promise<MemoLocation | undefined> {
  if (!active()) return undefined;
  if (!canIUse('SystemCapability.Map.Core')) {
    throw new Error('当前设备暂不支持地图选点');
  }
  let initial: mapCommon.LatLng | undefined = undefined;
  if (current && validCoordinate(current.latitude, current.longitude)) {
    initial = await toMapLatLng(context, current, active);
  } else {
    const last = await recentFix(context, active);
    if (!active()) return undefined;
    if (last) {
      initial = await toMapLatLng(context, {
        latitude: last.latitude,
        longitude: last.longitude,
        coordinateType: 'WGS84'
      }, active);
    }
  }

  if (!active()) return undefined;
  let cancelled = false;
  const options: sceneMap.LocationChoosingOptions = {
    searchEnabled: true,
    showNearbyPoi: true,
    language: 'zh',
    cancelCallback: () => {
      cancelled = true;
    }
  };
  if (initial) {
    options.location = initial;
  }

  try {
    const picked = await sceneMap.chooseLocation(context, options);
    if (cancelled || !active()) return undefined;
    const comp: AddressComponentLike | undefined = picked.addressComponent ? {
      countryName: picked.addressComponent.countryName,
      adminLevel1: picked.addressComponent.adminLevel1,
      adminLevel2: picked.addressComponent.adminLevel2,
      adminLevel3: picked.addressComponent.adminLevel3,
      adminLevel4: picked.addressComponent.adminLevel4,
      locality: picked.addressComponent.locality,
      subLocality1: picked.addressComponent.subLocality1,
      subLocality2: picked.addressComponent.subLocality2
    } : undefined;
    const choice: MapChoiceLike = {
      name: picked.name,
      address: picked.address,
      location: picked.location ? {
        latitude: picked.location.latitude,
        longitude: picked.location.longitude
      } : undefined,
      addressComponent: comp
    };
    return locationFromMapChoice(choice);
  } catch (err) {
    const bizErr = err as BusinessError;
    const msg = bizErr?.message || '';
    if (cancelled || !active() || /cancel/i.test(msg)) {
      return undefined;
    }
    throw new Error(mapKitErrorMessage(bizErr?.code, msg));
  }
}

export async function openLocationOnMap(context: common.UIAbilityContext, loc: MemoLocation): Promise<void> {
  if (!canIUse('SystemCapability.Map.Core')) {
    throw new Error('当前设备暂不支持地图查看');
  }
  const mapPoint = await toMapLatLng(context, loc);
  if (!mapPoint) {
    throw new Error('该位置缺少经纬度坐标，无法在地图中打开');
  }
  const options: sceneMap.LocationQueryOptions = {
    location: mapPoint,
    name: loc.name || loc.address || '笔记位置',
    address: loc.address || ''
  };
  try {
    await sceneMap.queryLocation(context, options);
  } catch (err) {
    const bizErr = err as BusinessError;
    if (/cancel/i.test(bizErr?.message || '')) {
      return;
    }
    throw new Error(mapKitErrorMessage(bizErr?.code, bizErr?.message));
  }
}
