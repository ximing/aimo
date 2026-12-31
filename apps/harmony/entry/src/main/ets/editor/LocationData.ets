import type { MemoLocation } from '../core/Models';

export const LOCATION_NAME_MAX = 200;
export const LOCATION_ADDRESS_MAX = 500;
export const LOCATION_ADMIN_MAX = 100;

export interface GeoAddressLike {
  placeName?: string;
  countryName?: string;
  administrativeArea?: string;
  locality?: string;
  subLocality?: string;
  roadName?: string;
  subRoadName?: string;
  premises?: string;
}

export interface NamedItemLike {
  name?: string;
}

export interface AddressComponentLike {
  countryName?: string;
  adminLevel1?: string;
  adminLevel2?: string;
  adminLevel3?: string;
  adminLevel4?: string;
  locality?: string;
  subLocality1?: string;
  subLocality2?: string;
}

export interface ReverseGeocodeLike {
  addressDescription?: string;
  addressComponent?: AddressComponentLike;
  pois?: NamedItemLike[];
  aois?: NamedItemLike[];
}

export interface LatLngLike {
  latitude: number;
  longitude: number;
}

export interface MapChoiceLike {
  name?: string;
  address?: string;
  location?: LatLngLike;
  addressComponent?: AddressComponentLike;
}

const VALID_SOURCES: string[] = ['gps', 'map', 'manual', 'search'];

function cleanText(value?: string, maxLength: number = LOCATION_ADDRESS_MAX): string {
  return (value || '').trim().slice(0, maxLength);
}

export function validCoordinate(lat?: number, lng?: number): boolean {
  return lat !== undefined && lng !== undefined &&
    Number.isFinite(lat) && Number.isFinite(lng) &&
    lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
}

export function normalizeLocation(loc?: MemoLocation): MemoLocation | undefined {
  if (!loc) return undefined;
  const name = cleanText(loc.name, LOCATION_NAME_MAX);
  const address = cleanText(loc.address, LOCATION_ADDRESS_MAX);
  const country = cleanText(loc.country, LOCATION_ADMIN_MAX);
  const province = cleanText(loc.province, LOCATION_ADMIN_MAX);
  const city = cleanText(loc.city, LOCATION_ADMIN_MAX);
  const district = cleanText(loc.district, LOCATION_ADMIN_MAX);
  const hasCoords = validCoordinate(loc.latitude, loc.longitude);
  if (!name && !address && !city && !hasCoords) return undefined;
  const next: MemoLocation = {};
  if (name) next.name = name;
  if (address) next.address = address;
  if (country) next.country = country;
  if (province) next.province = province;
  if (city) next.city = city;
  if (district) next.district = district;
  if (loc.source && VALID_SOURCES.includes(loc.source)) {
    next.source = loc.source;
  }
  if (hasCoords) {
    next.latitude = loc.latitude;
    next.longitude = loc.longitude;
    if (loc.coordinateType === 'WGS84' || loc.coordinateType === 'GCJ02') {
      next.coordinateType = loc.coordinateType;
    }
  }
  return next;
}

export function cloneLocation(loc?: MemoLocation): MemoLocation | undefined {
  return normalizeLocation(loc);
}

export function sameLocation(left?: MemoLocation, right?: MemoLocation): boolean {
  const a = normalizeLocation(left);
  const b = normalizeLocation(right);
  if (!a && !b) return true;
  if (!a || !b) return false;
  return (a.name || '') === (b.name || '') &&
    (a.address || '') === (b.address || '') &&
    (a.country || '') === (b.country || '') &&
    (a.province || '') === (b.province || '') &&
    (a.city || '') === (b.city || '') &&
    (a.district || '') === (b.district || '') &&
    a.latitude === b.latitude &&
    a.longitude === b.longitude &&
    (a.coordinateType || '') === (b.coordinateType || '');
}

export function formatCoordinates(lat?: number, lng?: number): string {
  if (!validCoordinate(lat, lng)) return '';
  return (lat as number).toFixed(4) + ', ' + (lng as number).toFixed(4);
}

export function formatLocationLabel(loc?: MemoLocation): string {
  const clean = normalizeLocation(loc);
  if (!clean) return '';
  if (clean.name) return clean.name;
  if (clean.address) return clean.address;
  if (clean.city) return clean.city;
  return formatCoordinates(clean.latitude, clean.longitude);
}

export function formatLocationSubtitle(loc?: MemoLocation): string {
  const clean = normalizeLocation(loc);
  if (!clean) return '';
  if (clean.name && clean.address && clean.address !== clean.name) {
    return clean.address;
  }
  const region = joinUnique([
    clean.province || '',
    clean.city && clean.city !== clean.province ? clean.city : '',
    clean.district || ''
  ]);
  if (region && region !== clean.name && region !== clean.address) {
    return region;
  }
  if (clean.name || clean.address) {
    return formatCoordinates(clean.latitude, clean.longitude);
  }
  return '';
}

export function isMainlandOrSar(lat: number, lng: number): boolean {
  // Approximate bounding box covering China mainland, Hong Kong and Macau (GCJ02 region).
  // Excludes Taiwan (approx lat 21.8-25.4, lng 119.3-122.1) which uses WGS84 in Map Kit.
  const inChina = lat >= 18.0 && lat <= 53.6 && lng >= 73.5 && lng <= 135.1;
  const inTaiwan = lat >= 21.8 && lat <= 25.4 && lng >= 119.3 && lng <= 122.1;
  return inChina && !inTaiwan;
}

function joinUnique(parts: string[]): string {
  const out: string[] = [];
  for (const raw of parts) {
    const part = raw.trim();
    if (!part) continue;
    if (out.length === 0 || !out[out.length - 1].includes(part)) {
      out.push(part);
    }
  }
  return out.join('');
}

function applyAdminComponent(target: MemoLocation, comp?: AddressComponentLike): void {
  if (!comp) return;
  const country = cleanText(comp.countryName, LOCATION_ADMIN_MAX);
  const province = cleanText(comp.adminLevel1, LOCATION_ADMIN_MAX);
  const city = cleanText(comp.locality || comp.adminLevel2 || province, LOCATION_ADMIN_MAX);
  const district = cleanText(comp.subLocality1 || comp.adminLevel3, LOCATION_ADMIN_MAX);
  if (country) target.country = country;
  if (province) target.province = province;
  if (city) target.city = city;
  if (district) target.district = district;
}

export function locationFromGeoAddress(lat: number, lng: number, geo?: GeoAddressLike): MemoLocation {
  const base: MemoLocation = { latitude: lat, longitude: lng, coordinateType: 'WGS84', source: 'gps' };
  if (!geo) return base;
  const full = cleanText(geo.placeName, LOCATION_ADDRESS_MAX) ||
    cleanText(joinUnique([
      geo.administrativeArea || '',
      geo.locality || '',
      geo.subLocality || '',
      geo.roadName || '',
      geo.subRoadName || '',
      geo.premises || ''
    ]), LOCATION_ADDRESS_MAX);

  const shortCandidate = cleanText(
    joinUnique([geo.roadName || '', geo.premises || '']) ||
    joinUnique([geo.subLocality || '', geo.roadName || '']) ||
    joinUnique([geo.locality || '', geo.subLocality || '']) ||
    full,
    LOCATION_NAME_MAX
  );

  const country = cleanText(geo.countryName, LOCATION_ADMIN_MAX);
  const province = cleanText(geo.administrativeArea, LOCATION_ADMIN_MAX);
  const city = cleanText(geo.locality || geo.administrativeArea, LOCATION_ADMIN_MAX);
  const district = cleanText(geo.subLocality, LOCATION_ADMIN_MAX);

  if (shortCandidate) base.name = shortCandidate;
  if (full) base.address = full;
  if (country) base.country = country;
  if (province) base.province = province;
  if (city) base.city = city;
  if (district) base.district = district;
  return base;
}

export function locationFromSiteReverse(lat: number, lng: number, result?: ReverseGeocodeLike): MemoLocation {
  const base: MemoLocation = { latitude: lat, longitude: lng, coordinateType: 'WGS84', source: 'gps' };
  if (!result) return base;
  const address = cleanText(result.addressDescription, LOCATION_ADDRESS_MAX);
  let name = '';
  if (result.pois && result.pois.length > 0 && result.pois[0].name) {
    name = cleanText(result.pois[0].name, LOCATION_NAME_MAX);
  } else if (result.aois && result.aois.length > 0 && result.aois[0].name) {
    name = cleanText(result.aois[0].name, LOCATION_NAME_MAX);
  } else if (result.addressComponent) {
    const comp = result.addressComponent;
    name = cleanText(
      joinUnique([comp.subLocality1 || comp.adminLevel3 || '', comp.subLocality2 || comp.adminLevel4 || '']) ||
      cleanText(comp.locality || comp.adminLevel2 || '', LOCATION_NAME_MAX),
      LOCATION_NAME_MAX
    );
  }
  if (!name && address) name = cleanText(address, LOCATION_NAME_MAX);
  if (name) base.name = name;
  if (address) base.address = address;
  applyAdminComponent(base, result.addressComponent);
  return base;
}

const GENERIC_MARKER_NAMES: string[] = ['标记点', 'Selected location', 'Marker'];

export function locationFromMapChoice(choice: MapChoiceLike): MemoLocation | undefined {
  const lat = choice.location?.latitude;
  const lng = choice.location?.longitude;
  const address = cleanText(choice.address, LOCATION_ADDRESS_MAX);
  const rawName = cleanText(choice.name, LOCATION_NAME_MAX);
  let name = rawName && !GENERIC_MARKER_NAMES.includes(rawName) ? rawName : '';
  if (!name && choice.addressComponent) {
    const comp = choice.addressComponent;
    name = cleanText(
      joinUnique([comp.subLocality1 || comp.adminLevel3 || '', comp.subLocality2 || comp.adminLevel4 || '']),
      LOCATION_NAME_MAX
    );
  }
  if (!name && address) {
    name = cleanText(address, LOCATION_NAME_MAX);
  }

  const loc: MemoLocation = { source: 'map' };
  if (name) loc.name = name;
  if (address) loc.address = address;
  applyAdminComponent(loc, choice.addressComponent);
  if (validCoordinate(lat, lng)) {
    loc.latitude = lat;
    loc.longitude = lng;
    loc.coordinateType = isMainlandOrSar(lat as number, lng as number) ? 'GCJ02' : 'WGS84';
  }
  return normalizeLocation(loc);
}

export function mapKitErrorMessage(code?: number, message?: string): string {
  if (code === 1002600003 || code === 1002600004) {
    return '地图服务未开通或当前签名不含地图权限，请在华为 AGC 开通 Map Kit 并更新签名';
  }
  if (code === 1002600002) {
    return '无法连接地图服务，请检查网络后重试';
  }
  if (code === 801) {
    return '当前设备暂不支持地图选点';
  }
  if (message && message.trim()) {
    return '地图选点失败：' + message.trim();
  }
  return '无法打开地图选点，请稍后重试';
}
