import type { MemoLocationDto } from '@aimo/dto';

const PI = Math.PI;
const EARTH_AXIS = 6378245.0;
const EARTH_EE = 0.00669342162296594323;

export function isInGcj02Region(lat: number, lng: number): boolean {
  const inChina = lat >= 18.0 && lat <= 53.6 && lng >= 73.5 && lng <= 135.1;
  const inTaiwan = lat >= 21.8 && lat <= 25.4 && lng >= 119.3 && lng <= 122.1;
  return inChina && !inTaiwan;
}

function transformLat(x: number, y: number): number {
  let ret =
    -100.0 +
    2.0 * x +
    3.0 * y +
    0.2 * y * y +
    0.1 * x * y +
    0.2 * Math.sqrt(Math.abs(x));
  ret += ((20.0 * Math.sin(6.0 * x * PI) + 20.0 * Math.sin(2.0 * x * PI)) * 2.0) / 3.0;
  ret += ((20.0 * Math.sin(y * PI) + 40.0 * Math.sin((y / 3.0) * PI)) * 2.0) / 3.0;
  ret += ((160.0 * Math.sin((y / 12.0) * PI) + 320.0 * Math.sin((y * PI) / 30.0)) * 2.0) / 3.0;
  return ret;
}

function transformLng(x: number, y: number): number {
  let ret =
    300.0 +
    x +
    2.0 * y +
    0.1 * x * x +
    0.1 * x * y +
    0.1 * Math.sqrt(Math.abs(x));
  ret += ((20.0 * Math.sin(6.0 * x * PI) + 20.0 * Math.sin(2.0 * x * PI)) * 2.0) / 3.0;
  ret += ((20.0 * Math.sin(x * PI) + 40.0 * Math.sin((x / 3.0) * PI)) * 2.0) / 3.0;
  ret += ((150.0 * Math.sin((x / 12.0) * PI) + 300.0 * Math.sin((x / 30.0) * PI)) * 2.0) / 3.0;
  return ret;
}

function gcjDelta(lat: number, lng: number): { dLat: number; dLng: number } {
  let dLat = transformLat(lng - 105.0, lat - 35.0);
  let dLng = transformLng(lng - 105.0, lat - 35.0);
  const radLat = (lat / 180.0) * PI;
  let magic = Math.sin(radLat);
  magic = 1 - EARTH_EE * magic * magic;
  const sqrtMagic = Math.sqrt(magic);
  dLat = (dLat * 180.0) / (((EARTH_AXIS * (1 - EARTH_EE)) / (magic * sqrtMagic)) * PI);
  dLng = (dLng * 180.0) / ((EARTH_AXIS / sqrtMagic) * Math.cos(radLat) * PI);
  return { dLat, dLng };
}

function roundCoord(v: number): number {
  return Math.round(v * 1_000_000) / 1_000_000;
}

export function wgs84ToGcj02(lat: number, lng: number): { latitude: number; longitude: number } {
  if (!isInGcj02Region(lat, lng)) {
    return { latitude: roundCoord(lat), longitude: roundCoord(lng) };
  }
  const { dLat, dLng } = gcjDelta(lat, lng);
  return { latitude: roundCoord(lat + dLat), longitude: roundCoord(lng + dLng) };
}

export function gcj02ToWgs84(lat: number, lng: number): { latitude: number; longitude: number } {
  if (!isInGcj02Region(lat, lng)) {
    return { latitude: roundCoord(lat), longitude: roundCoord(lng) };
  }
  let wLat = lat;
  let wLng = lng;
  for (let i = 0; i < 6; i++) {
    const { dLat, dLng } = gcjDelta(wLat, wLng);
    const errLat = wLat + dLat - lat;
    const errLng = wLng + dLng - lng;
    wLat -= errLat;
    wLng -= errLng;
    if (Math.abs(errLat) < 1e-7 && Math.abs(errLng) < 1e-7) break;
  }
  return { latitude: roundCoord(wLat), longitude: roundCoord(wLng) };
}

export function hasValidCoordinates(loc?: MemoLocationDto | null): boolean {
  if (!loc) return false;
  return (
    typeof loc.latitude === 'number' &&
    typeof loc.longitude === 'number' &&
    Number.isFinite(loc.latitude) &&
    Number.isFinite(loc.longitude) &&
    loc.latitude >= -90 &&
    loc.latitude <= 90 &&
    loc.longitude >= -180 &&
    loc.longitude <= 180
  );
}

/**
 * Resolve canonical WGS84 coordinates for a location (handles legacy GCJ02 payloads too).
 */
export function toWgs84Point(
  loc?: MemoLocationDto | null
): { latitude: number; longitude: number } | null {
  if (!hasValidCoordinates(loc) || !loc) return null;
  const lat = loc.latitude!;
  const lng = loc.longitude!;
  if (loc.coordinateType === 'GCJ02') {
    return gcj02ToWgs84(lat, lng);
  }
  return { latitude: roundCoord(lat), longitude: roundCoord(lng) };
}

/**
 * Resolve GCJ02 coordinates for China-based tile layers and AMap external links.
 */
export function toGcj02Point(
  loc?: MemoLocationDto | null
): { latitude: number; longitude: number } | null {
  if (!hasValidCoordinates(loc) || !loc) return null;
  const lat = loc.latitude!;
  const lng = loc.longitude!;
  if (loc.coordinateType === 'GCJ02') {
    return { latitude: roundCoord(lat), longitude: roundCoord(lng) };
  }
  return wgs84ToGcj02(lat, lng);
}

export function normalizeWebLocation(loc?: MemoLocationDto | null): MemoLocationDto | null {
  if (!loc) return null;
  const name = loc.name?.trim();
  const address = loc.address?.trim();
  const country = loc.country?.trim();
  const province = loc.province?.trim();
  const city = loc.city?.trim();
  const district = loc.district?.trim();
  const hasCoords = hasValidCoordinates(loc);

  if (!name && !address && !city && !hasCoords) {
    return null;
  }

  const next: MemoLocationDto = {};
  if (name) next.name = name.slice(0, 200);
  if (address) next.address = address.slice(0, 500);
  if (country) next.country = country.slice(0, 100);
  if (province) next.province = province.slice(0, 100);
  if (city) next.city = city.slice(0, 100);
  if (district) next.district = district.slice(0, 100);
  if (loc.source) next.source = loc.source;
  if (hasCoords) {
    const wgs = toWgs84Point(loc)!;
    next.latitude = wgs.latitude;
    next.longitude = wgs.longitude;
    next.coordinateType = 'WGS84';
  }
  return next;
}

export function sameWebLocation(
  left?: MemoLocationDto | null,
  right?: MemoLocationDto | null
): boolean {
  const a = normalizeWebLocation(left);
  const b = normalizeWebLocation(right);
  if (!a && !b) return true;
  if (!a || !b) return false;
  return (
    (a.name || '') === (b.name || '') &&
    (a.address || '') === (b.address || '') &&
    (a.city || '') === (b.city || '') &&
    (a.district || '') === (b.district || '') &&
    a.latitude === b.latitude &&
    a.longitude === b.longitude
  );
}

export function formatCoordinates(lat?: number, lng?: number): string {
  if (
    typeof lat !== 'number' ||
    typeof lng !== 'number' ||
    !Number.isFinite(lat) ||
    !Number.isFinite(lng)
  ) {
    return '';
  }
  return `${lat.toFixed(4)}, ${lng.toFixed(4)}`;
}

export function formatLocationLabel(loc?: MemoLocationDto | null): string {
  if (!loc) return '';
  if (loc.name?.trim()) return loc.name.trim();
  if (loc.address?.trim()) return loc.address.trim();
  if (loc.city?.trim()) return loc.city.trim();
  return formatCoordinates(loc.latitude, loc.longitude);
}

export function formatLocationSubtitle(loc?: MemoLocationDto | null): string {
  if (!loc) return '';
  const name = loc.name?.trim() || '';
  const address = loc.address?.trim() || '';
  if (name && address && address !== name) {
    return address;
  }
  const region = [loc.province, loc.city !== loc.province ? loc.city : '', loc.district]
    .filter(Boolean)
    .join('');
  if (region && region !== name && region !== address) {
    return region;
  }
  if (name || address) {
    return formatCoordinates(loc.latitude, loc.longitude);
  }
  return '';
}

export interface ExternalMapLink {
  id: 'amap' | 'apple' | 'google' | 'osm';
  label: string;
  url: string;
}

export function buildExternalMapLinks(loc?: MemoLocationDto | null): ExternalMapLink[] {
  const wgs = toWgs84Point(loc);
  if (!wgs || !loc) return [];
  const gcj = toGcj02Point(loc)!;
  const label = encodeURIComponent(loc.name || loc.address || '笔记位置');
  const inChina = isInGcj02Region(wgs.latitude, wgs.longitude);

  const amapLink: ExternalMapLink = {
    id: 'amap',
    label: '高德地图',
    url: `https://uri.amap.com/marker?position=${gcj.longitude},${gcj.latitude}&name=${label}&coordinate=gaode&callnative=1`,
  };
  const appleLink: ExternalMapLink = {
    id: 'apple',
    label: 'Apple 地图',
    url: `https://maps.apple.com/?ll=${wgs.latitude},${wgs.longitude}&q=${label}`,
  };
  const googleLink: ExternalMapLink = {
    id: 'google',
    label: 'Google 地图',
    url: `https://www.google.com/maps/search/?api=1&query=${wgs.latitude},${wgs.longitude}`,
  };
  const osmLink: ExternalMapLink = {
    id: 'osm',
    label: 'OpenStreetMap',
    url: `https://www.openstreetmap.org/?mlat=${wgs.latitude}&mlon=${wgs.longitude}#map=16/${wgs.latitude}/${wgs.longitude}`,
  };

  return inChina ? [amapLink, appleLink, googleLink, osmLink] : [googleLink, appleLink, osmLink, amapLink];
}
