import type {
  LocationProviderType,
  LocationSearchResponseDto,
  MemoLocationCoordinateType,
  MemoLocationDto,
  ReverseGeocodeResponseDto,
} from '@aimo/dto';

import { gcj02ToWgs84, isInGcj02Region, normalizeMemoLocation, wgs84ToGcj02 } from './location.js';

export interface GeocodingOptions {
  amapWebKey: string;
  nominatimBaseUrl: string;
  userAgent: string;
  timeoutMs: number;
}

export interface AmapRegeoResponse {
  status?: string;
  regeocode?: {
    formatted_address?: string;
    addressComponent?: {
      country?: string | string[];
      province?: string | string[];
      city?: string | string[];
      district?: string | string[];
      township?: string | string[];
      streetNumber?: {
        street?: string | string[];
        number?: string | string[];
      };
    };
    pois?: Array<{
      name?: string;
      address?: string | string[];
      location?: string;
    }>;
    aois?: Array<{
      name?: string;
    }>;
  };
}

export interface AmapTextSearchResponse {
  status?: string;
  pois?: Array<{
    name?: string;
    address?: string | string[];
    pname?: string | string[];
    cityname?: string | string[];
    adname?: string | string[];
    location?: string;
  }>;
}

export interface NominatimItem {
  display_name?: string;
  name?: string;
  lat?: string;
  lon?: string;
  address?: {
    country?: string;
    state?: string;
    province?: string;
    region?: string;
    city?: string;
    town?: string;
    village?: string;
    municipality?: string;
    county?: string;
    city_district?: string;
    suburb?: string;
    borough?: string;
    district?: string;
    road?: string;
    house_number?: string;
    amenity?: string;
    building?: string;
    tourism?: string;
    shop?: string;
    leisure?: string;
    office?: string;
  };
}

interface CacheEntry<T> {
  value: T;
  expiresAt: number;
}

const REVERSE_CACHE_TTL_MS = 15 * 60 * 1000;
const SEARCH_CACHE_TTL_MS = 5 * 60 * 1000;
const MAX_CACHE_ENTRIES = 500;

function asNonEmptyString(value: unknown): string | undefined {
  if (typeof value !== 'string') return undefined;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function joinUniqueParts(parts: Array<string | undefined>): string {
  const out: string[] = [];
  for (const part of parts) {
    const clean = part?.trim();
    if (!clean) continue;
    if (out.some((existing) => existing.includes(clean))) continue;
    out.push(clean);
  }
  return out.join('');
}

function parseAmapLngLat(raw?: string): { latitude: number; longitude: number } | undefined {
  if (!raw || typeof raw !== 'string') return undefined;
  const parts = raw.split(',');
  if (parts.length !== 2) return undefined;
  const lng = Number(parts[0]);
  const lat = Number(parts[1]);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return undefined;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return undefined;
  return { latitude: lat, longitude: lng };
}

export function formatAmapRegeoLocation(
  data: AmapRegeoResponse,
  wgsLat: number,
  wgsLng: number
): MemoLocationDto | null {
  if (data.status !== '1' || !data.regeocode) {
    return null;
  }

  const comp = data.regeocode.addressComponent;
  const country = asNonEmptyString(comp?.country);
  const province = asNonEmptyString(comp?.province);
  const city = asNonEmptyString(comp?.city) || province;
  const district = asNonEmptyString(comp?.district);
  const township = asNonEmptyString(comp?.township);
  const street = joinUniqueParts([
    asNonEmptyString(comp?.streetNumber?.street),
    asNonEmptyString(comp?.streetNumber?.number),
  ]);

  const address = asNonEmptyString(data.regeocode.formatted_address);
  const firstPoi = asNonEmptyString(data.regeocode.pois?.[0]?.name);
  const firstAoi = asNonEmptyString(data.regeocode.aois?.[0]?.name);
  const name =
    firstPoi ||
    firstAoi ||
    (street || undefined) ||
    joinUniqueParts([district, township]) ||
    address;

  return normalizeMemoLocation({
    name,
    address,
    country,
    province,
    city,
    district,
    latitude: wgsLat,
    longitude: wgsLng,
    coordinateType: 'WGS84',
    source: 'gps',
  });
}

export function formatAmapSearchLocations(data: AmapTextSearchResponse): MemoLocationDto[] {
  if (data.status !== '1' || !Array.isArray(data.pois)) {
    return [];
  }

  const items: MemoLocationDto[] = [];
  for (const poi of data.pois) {
    const coords = parseAmapLngLat(poi.location);
    const name = asNonEmptyString(poi.name);
    const province = asNonEmptyString(poi.pname);
    const city = asNonEmptyString(poi.cityname) || province;
    const district = asNonEmptyString(poi.adname);
    const streetAddr = asNonEmptyString(poi.address);
    const fullAddress = joinUniqueParts([
      province,
      city !== province ? city : undefined,
      district,
      streetAddr,
    ]);

    const normalized = normalizeMemoLocation({
      name: name || fullAddress,
      address: fullAddress || name,
      country: '中国',
      province,
      city,
      district,
      latitude: coords?.latitude,
      longitude: coords?.longitude,
      coordinateType: 'GCJ02', // normalizeMemoLocation converts to canonical WGS84
      source: 'search',
    });
    if (normalized) {
      items.push(normalized);
    }
  }
  return items;
}

export function formatNominatimLocation(
  item: NominatimItem,
  fallbackLat?: number,
  fallbackLng?: number,
  source: 'gps' | 'search' = 'search'
): MemoLocationDto | null {
  const lat = item.lat !== undefined ? Number(item.lat) : fallbackLat;
  const lng = item.lon !== undefined ? Number(item.lon) : fallbackLng;
  const addr = item.address;

  const country = asNonEmptyString(addr?.country);
  const province = asNonEmptyString(addr?.state || addr?.province || addr?.region);
  const city = asNonEmptyString(
    addr?.city || addr?.municipality || addr?.town || addr?.village || province
  );
  const district = asNonEmptyString(
    addr?.city_district || addr?.district || addr?.suburb || addr?.borough || addr?.county
  );

  const poiName = asNonEmptyString(
    item.name ||
      addr?.amenity ||
      addr?.tourism ||
      addr?.building ||
      addr?.shop ||
      addr?.leisure ||
      addr?.office
  );
  const roadName = joinUniqueParts([addr?.road, addr?.house_number]);
  const displayName = asNonEmptyString(item.display_name);

  const firstSegment = displayName ? asNonEmptyString(displayName.split(',')[0]) : undefined;
  const name =
    poiName ||
    roadName ||
    firstSegment ||
    joinUniqueParts([city, district]) ||
    displayName?.slice(0, 80);

  const structuredAddress = joinUniqueParts([
    province,
    city !== province ? city : undefined,
    district,
    addr?.road,
    addr?.house_number,
  ]);
  const address =
    structuredAddress.length >= 4
      ? structuredAddress
      : displayName || structuredAddress || undefined;

  return normalizeMemoLocation({
    name,
    address,
    country,
    province,
    city,
    district,
    latitude: lat !== undefined && Number.isFinite(lat) ? lat : undefined,
    longitude: lng !== undefined && Number.isFinite(lng) ? lng : undefined,
    coordinateType: 'WGS84',
    source,
  });
}

export class GeocodingEngine {
  private reverseCache = new Map<string, CacheEntry<ReverseGeocodeResponseDto>>();
  private searchCache = new Map<string, CacheEntry<LocationSearchResponseDto>>();

  constructor(
    private getOptions: () => GeocodingOptions,
    private onWarn: (message: string, error: unknown) => void = () => {}
  ) {}

  private getFromCache<T>(cache: Map<string, CacheEntry<T>>, key: string): T | undefined {
    const entry = cache.get(key);
    if (!entry) return undefined;
    if (Date.now() > entry.expiresAt) {
      cache.delete(key);
      return undefined;
    }
    return entry.value;
  }

  private setCache<T>(cache: Map<string, CacheEntry<T>>, key: string, value: T, ttlMs: number) {
    if (cache.size >= MAX_CACHE_ENTRIES) {
      const oldestKey = cache.keys().next().value;
      if (oldestKey !== undefined) {
        cache.delete(oldestKey);
      }
    }
    cache.set(key, { value, expiresAt: Date.now() + ttlMs });
  }

  private async fetchJson<T>(url: string, headers?: Record<string, string>): Promise<T> {
    const opts = this.getOptions();
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), opts.timeoutMs);
    try {
      const response = await fetch(url, {
        method: 'GET',
        headers: {
          Accept: 'application/json',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.5',
          ...headers,
        },
        signal: controller.signal,
      });
      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`);
      }
      return (await response.json()) as T;
    } finally {
      clearTimeout(timer);
    }
  }

  async reverseGeocode(
    latitude: number,
    longitude: number,
    coordinateType: MemoLocationCoordinateType = 'WGS84'
  ): Promise<ReverseGeocodeResponseDto> {
    if (
      !Number.isFinite(latitude) ||
      !Number.isFinite(longitude) ||
      latitude < -90 ||
      latitude > 90 ||
      longitude < -180 ||
      longitude > 180
    ) {
      throw new Error('Location coordinates out of range');
    }

    const wgs =
      coordinateType === 'GCJ02'
        ? gcj02ToWgs84(latitude, longitude)
        : {
            latitude: Math.round(latitude * 1_000_000) / 1_000_000,
            longitude: Math.round(longitude * 1_000_000) / 1_000_000,
          };

    const cacheKey = `${wgs.latitude.toFixed(4)},${wgs.longitude.toFixed(4)}`;
    const cached = this.getFromCache(this.reverseCache, cacheKey);
    if (cached) {
      return cached;
    }

    const opts = this.getOptions();

    if (opts.amapWebKey && isInGcj02Region(wgs.latitude, wgs.longitude)) {
      try {
        const gcj = wgs84ToGcj02(wgs.latitude, wgs.longitude);
        const params = new URLSearchParams({
          key: opts.amapWebKey,
          location: `${gcj.longitude},${gcj.latitude}`,
          extensions: 'all',
          radius: '300',
          output: 'JSON',
        });
        const data = await this.fetchJson<AmapRegeoResponse>(
          `https://restapi.amap.com/v3/geocode/regeo?${params.toString()}`
        );
        const amapResult = formatAmapRegeoLocation(data, wgs.latitude, wgs.longitude);
        if (amapResult) {
          const response: ReverseGeocodeResponseDto = {
            location: amapResult,
            provider: 'amap',
          };
          this.setCache(this.reverseCache, cacheKey, response, REVERSE_CACHE_TTL_MS);
          return response;
        }
      } catch (error) {
        this.onWarn('AMap reverse geocode failed, falling back to Nominatim:', error);
      }
    }

    try {
      const params = new URLSearchParams({
        format: 'jsonv2',
        lat: String(wgs.latitude),
        lon: String(wgs.longitude),
        zoom: '18',
        addressdetails: '1',
        'accept-language': 'zh-CN,zh,en',
      });
      const data = await this.fetchJson<NominatimItem>(
        `${opts.nominatimBaseUrl}/reverse?${params.toString()}`,
        { 'User-Agent': opts.userAgent }
      );
      const nominatimResult = formatNominatimLocation(data, wgs.latitude, wgs.longitude, 'gps');
      if (nominatimResult) {
        const response: ReverseGeocodeResponseDto = {
          location: nominatimResult,
          provider: 'nominatim',
        };
        this.setCache(this.reverseCache, cacheKey, response, REVERSE_CACHE_TTL_MS);
        return response;
      }
    } catch (error) {
      this.onWarn('Nominatim reverse geocode failed, returning coordinate fallback:', error);
    }

    return {
      location: {
        latitude: wgs.latitude,
        longitude: wgs.longitude,
        coordinateType: 'WGS84',
        source: 'gps',
      },
      provider: 'fallback',
    };
  }

  async searchLocations(
    query: string,
    options?: {
      latitude?: number;
      longitude?: number;
      limit?: number;
    }
  ): Promise<LocationSearchResponseDto> {
    const trimmed = query.trim();
    if (!trimmed) {
      return { items: [], provider: 'fallback' };
    }

    const limit = Math.max(1, Math.min(15, Math.floor(options?.limit || 8)));
    const biasKey =
      options?.latitude !== undefined &&
      options?.longitude !== undefined &&
      Number.isFinite(options.latitude) &&
      Number.isFinite(options.longitude)
        ? `@${options.latitude.toFixed(2)},${options.longitude.toFixed(2)}`
        : '';
    const cacheKey = `${trimmed.toLowerCase()}|${limit}${biasKey}`;

    const cached = this.getFromCache(this.searchCache, cacheKey);
    if (cached) {
      return cached;
    }

    const opts = this.getOptions();
    const preferAmap =
      Boolean(opts.amapWebKey) &&
      (options?.latitude === undefined ||
        options?.longitude === undefined ||
        isInGcj02Region(options.latitude, options.longitude));

    if (preferAmap) {
      try {
        const params = new URLSearchParams({
          key: opts.amapWebKey,
          keywords: trimmed,
          offset: String(limit),
          page: '1',
          extensions: 'base',
          output: 'JSON',
        });
        const data = await this.fetchJson<AmapTextSearchResponse>(
          `https://restapi.amap.com/v3/place/text?${params.toString()}`
        );
        const items = formatAmapSearchLocations(data);
        if (items.length > 0) {
          const response: LocationSearchResponseDto = { items, provider: 'amap' };
          this.setCache(this.searchCache, cacheKey, response, SEARCH_CACHE_TTL_MS);
          return response;
        }
      } catch (error) {
        this.onWarn('AMap POI search failed, falling back to Nominatim:', error);
      }
    }

    try {
      const params = new URLSearchParams({
        format: 'jsonv2',
        q: trimmed,
        limit: String(limit),
        addressdetails: '1',
        'accept-language': 'zh-CN,zh,en',
      });
      if (
        options?.latitude !== undefined &&
        options?.longitude !== undefined &&
        Number.isFinite(options.latitude) &&
        Number.isFinite(options.longitude)
      ) {
        const delta = 0.25;
        const left = Math.max(-180, options.longitude - delta);
        const right = Math.min(180, options.longitude + delta);
        const top = Math.min(90, options.latitude + delta);
        const bottom = Math.max(-90, options.latitude - delta);
        params.set('viewbox', `${left},${top},${right},${bottom}`);
      }
      const data = await this.fetchJson<NominatimItem[]>(
        `${opts.nominatimBaseUrl}/search?${params.toString()}`,
        { 'User-Agent': opts.userAgent }
      );
      const items: MemoLocationDto[] = [];
      if (Array.isArray(data)) {
        for (const entry of data) {
          const normalized = formatNominatimLocation(entry, undefined, undefined, 'search');
          if (normalized) {
            items.push(normalized);
          }
        }
      }
      const provider: LocationProviderType = 'nominatim';
      const response: LocationSearchResponseDto = { items, provider };
      if (items.length > 0) {
        this.setCache(this.searchCache, cacheKey, response, SEARCH_CACHE_TTL_MS);
      }
      return response;
    } catch (error) {
      this.onWarn('Nominatim search failed:', error);
      return { items: [], provider: 'fallback' };
    }
  }
}
