import type {
  MemoLocationCoordinateType,
  MemoLocationDto,
  MemoLocationSource,
} from '@aimo/dto';

const MAX_NAME_LENGTH = 200;
const MAX_ADDRESS_LENGTH = 500;
const MAX_ADMIN_LENGTH = 100;

const PI = Math.PI;
const EARTH_AXIS = 6378245.0;
const EARTH_EE = 0.00669342162296594323;

const VALID_SOURCES = new Set<MemoLocationSource>(['gps', 'map', 'manual', 'search']);

function isCoordinateType(value: unknown): value is MemoLocationCoordinateType {
  return value === 'WGS84' || value === 'GCJ02';
}

function isLocationSource(value: unknown): value is MemoLocationSource {
  return typeof value === 'string' && VALID_SOURCES.has(value as MemoLocationSource);
}

/**
 * Determine whether coordinates lie in China mainland / Hong Kong / Macau (GCJ-02 area).
 * Excludes Taiwan (uses WGS-84) and overseas regions.
 */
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

function roundCoord(value: number): number {
  return Math.round(value * 1_000_000) / 1_000_000;
}

/**
 * Convert WGS-84 coordinates to GCJ-02 (China Mars coordinates).
 * Coordinates outside the GCJ-02 region are returned unchanged.
 */
export function wgs84ToGcj02(lat: number, lng: number): { latitude: number; longitude: number } {
  if (!isInGcj02Region(lat, lng)) {
    return { latitude: roundCoord(lat), longitude: roundCoord(lng) };
  }
  const { dLat, dLng } = gcjDelta(lat, lng);
  return {
    latitude: roundCoord(lat + dLat),
    longitude: roundCoord(lng + dLng),
  };
}

/**
 * Convert GCJ-02 coordinates to WGS-84 using fixed-point iteration (< 0.1m precision).
 * Coordinates outside the GCJ-02 region are returned unchanged.
 */
export function gcj02ToWgs84(lat: number, lng: number): { latitude: number; longitude: number } {
  if (!isInGcj02Region(lat, lng)) {
    return { latitude: roundCoord(lat), longitude: roundCoord(lng) };
  }
  let wLat = lat;
  let wLng = lng;
  for (let i = 0; i < 6; i++) {
    const { dLat, dLng } = gcjDelta(wLat, wLng);
    const estLat = wLat + dLat;
    const estLng = wLng + dLng;
    const errLat = estLat - lat;
    const errLng = estLng - lng;
    wLat -= errLat;
    wLng -= errLng;
    if (Math.abs(errLat) < 1e-7 && Math.abs(errLng) < 1e-7) {
      break;
    }
  }
  return {
    latitude: roundCoord(wLat),
    longitude: roundCoord(wLng),
  };
}

function sanitizeOptionalString(
  raw: unknown,
  fieldLabel: string,
  maxLength: number
): string | undefined {
  if (raw === undefined || raw === null) {
    return undefined;
  }
  if (typeof raw !== 'string') {
    throw new Error(`Location ${fieldLabel} must be a string`);
  }
  const trimmed = raw.trim();
  if (trimmed.length > maxLength) {
    throw new Error(`Location ${fieldLabel} must be at most ${maxLength} characters`);
  }
  return trimmed.length > 0 ? trimmed : undefined;
}

/**
 * Validate and normalize user-provided location payload into canonical WGS-84 storage form.
 * - Accepts WGS84 or GCJ02 coordinate inputs; GCJ02 is converted to WGS84 so all stored
 *   records share a single canonical coordinate reference system across Web, HarmonyOS, and APIs.
 * - Returns null when location is empty/cleared, or a sanitized MemoLocationDto.
 * - Throws Error on malformed input.
 */
export function normalizeMemoLocation(input: unknown): MemoLocationDto | null {
  if (input === null || input === undefined) {
    return null;
  }

  if (typeof input !== 'object' || Array.isArray(input)) {
    throw new Error('Location must be an object');
  }

  const raw = input as Record<string, unknown>;
  const result: MemoLocationDto = {};

  const name = sanitizeOptionalString(raw.name, 'name', MAX_NAME_LENGTH);
  if (name) result.name = name;

  const address = sanitizeOptionalString(raw.address, 'address', MAX_ADDRESS_LENGTH);
  if (address) result.address = address;

  const country = sanitizeOptionalString(raw.country, 'country', MAX_ADMIN_LENGTH);
  if (country) result.country = country;

  const province = sanitizeOptionalString(raw.province, 'province', MAX_ADMIN_LENGTH);
  if (province) result.province = province;

  const city = sanitizeOptionalString(raw.city, 'city', MAX_ADMIN_LENGTH);
  if (city) result.city = city;

  const district = sanitizeOptionalString(raw.district, 'district', MAX_ADMIN_LENGTH);
  if (district) result.district = district;

  if (raw.source !== undefined && raw.source !== null && raw.source !== '') {
    if (!isLocationSource(raw.source)) {
      throw new Error('Location source must be gps, map, manual, or search');
    }
    result.source = raw.source;
  }

  const hasLat = raw.latitude !== undefined && raw.latitude !== null;
  const hasLng = raw.longitude !== undefined && raw.longitude !== null;
  if (hasLat !== hasLng) {
    throw new Error('Location latitude and longitude must both be provided');
  }

  if (hasLat && hasLng) {
    if (
      typeof raw.latitude !== 'number' ||
      typeof raw.longitude !== 'number' ||
      !Number.isFinite(raw.latitude) ||
      !Number.isFinite(raw.longitude)
    ) {
      throw new Error('Location coordinates must be finite numbers');
    }
    if (raw.latitude < -90 || raw.latitude > 90 || raw.longitude < -180 || raw.longitude > 180) {
      throw new Error('Location coordinates out of range');
    }

    let inputCoordType: MemoLocationCoordinateType = 'WGS84';
    if (raw.coordinateType !== undefined && raw.coordinateType !== null) {
      if (!isCoordinateType(raw.coordinateType)) {
        throw new Error('Location coordinateType must be WGS84 or GCJ02');
      }
      inputCoordType = raw.coordinateType;
    }

    if (inputCoordType === 'GCJ02') {
      const converted = gcj02ToWgs84(raw.latitude, raw.longitude);
      result.latitude = converted.latitude;
      result.longitude = converted.longitude;
    } else {
      result.latitude = roundCoord(raw.latitude);
      result.longitude = roundCoord(raw.longitude);
    }
    result.coordinateType = 'WGS84';
  }

  if (
    result.name === undefined &&
    result.address === undefined &&
    result.city === undefined &&
    result.latitude === undefined
  ) {
    return null;
  }

  return result;
}

/**
 * Extract indexed scalar columns for MySQL storage alongside the JSON location payload.
 */
export function extractLocationColumns(location: MemoLocationDto | null | undefined): {
  locationName: string | null;
  locationCity: string | null;
  locationLat: number | null;
  locationLng: number | null;
} {
  if (!location) {
    return {
      locationName: null,
      locationCity: null,
      locationLat: null,
      locationLng: null,
    };
  }
  return {
    locationName: (location.name || location.address || '').slice(0, MAX_NAME_LENGTH) || null,
    locationCity: (location.city || location.province || '').slice(0, MAX_ADMIN_LENGTH) || null,
    locationLat: location.latitude ?? null,
    locationLng: location.longitude ?? null,
  };
}

/**
 * Build a concise text representation of a memo's location for semantic embedding enrichment.
 */
export function buildLocationSearchText(location: MemoLocationDto | null | undefined): string {
  if (!location) {
    return '';
  }
  const parts: string[] = [];
  const pushUnique = (value?: string) => {
    const trimmed = value?.trim();
    if (!trimmed) return;
    if (parts.some((existing) => existing.includes(trimmed))) return;
    parts.push(trimmed);
  };
  pushUnique(location.name);
  pushUnique(location.city);
  pushUnique(location.district);
  pushUnique(location.address);
  return parts.join(' ');
}

/**
 * Safely parse a stored location (MySQL JSON object or LanceDB JSON string).
 * Never throws on legacy or malformed records.
 */
export function parseStoredMemoLocation(raw: unknown): MemoLocationDto | undefined {
  if (raw === null || raw === undefined || raw === '') {
    return undefined;
  }
  try {
    const parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
    return normalizeMemoLocation(parsed) ?? undefined;
  } catch {
    return undefined;
  }
}

/**
 * Serialize a location for LanceDB string column storage.
 */
export function serializeMemoLocation(location: MemoLocationDto | null | undefined): string | null {
  if (!location) {
    return null;
  }
  return JSON.stringify(location);
}
