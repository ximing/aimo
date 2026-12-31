/**
 * Location service DTOs (reverse geocoding, POI search, recent places)
 */

import type { MemoLocationDto } from './memo.js';

export type LocationProviderType = 'amap' | 'nominatim' | 'recent' | 'fallback';

export interface RecentLocationItemDto {
  /** Canonical normalized location */
  location: MemoLocationDto;
  /** How many memos used this location */
  count: number;
  /** Latest memo timestamp (ms) using this location */
  lastUsedAt: number;
}

export interface RecentLocationsResponseDto {
  items: RecentLocationItemDto[];
}

export interface ReverseGeocodeResponseDto {
  location: MemoLocationDto;
  provider: LocationProviderType;
}

export interface LocationSearchResponseDto {
  items: MemoLocationDto[];
  provider: LocationProviderType;
}
