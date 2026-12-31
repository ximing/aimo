import { and, desc, eq, isNotNull } from 'drizzle-orm';
import { Service } from 'typedi';

import { config } from '../config/config.js';
import { getDatabase } from '../db/connection.js';
import { memos } from '../db/schema/memos.js';
import { GeocodingEngine } from '../utils/geocoding.js';
import { parseStoredMemoLocation } from '../utils/location.js';
import { logger } from '../utils/logger.js';

import type {
  LocationSearchResponseDto,
  MemoLocationCoordinateType,
  RecentLocationItemDto,
  ReverseGeocodeResponseDto,
} from '@aimo/dto';

@Service()
export class LocationService {
  private engine: GeocodingEngine;

  constructor() {
    this.engine = new GeocodingEngine(
      () => config.location,
      (message, error) => logger.warn(message, error)
    );
  }

  /**
   * Return deduplicated recent & frequently used locations for the current user.
   */
  async getRecentLocations(
    uid: string,
    query?: string,
    limit: number = 12
  ): Promise<RecentLocationItemDto[]> {
    const safeLimit = Math.max(1, Math.min(50, Math.floor(limit || 12)));
    const keyword = query?.trim().toLowerCase() || '';
    const db = getDatabase();

    const rows = await db
      .select({
        location: memos.location,
        createdAt: memos.createdAt,
      })
      .from(memos)
      .where(and(eq(memos.uid, uid), eq(memos.deletedAt, 0), isNotNull(memos.location)))
      .orderBy(desc(memos.createdAt))
      .limit(400);

    const grouped = new Map<string, RecentLocationItemDto>();

    for (const row of rows) {
      const loc = parseStoredMemoLocation(row.location);
      if (!loc) continue;

      if (keyword) {
        const haystack = [loc.name, loc.address, loc.city, loc.district, loc.province]
          .filter(Boolean)
          .join(' ')
          .toLowerCase();
        if (!haystack.includes(keyword)) {
          continue;
        }
      }

      const nameKey = (loc.name || loc.address || '').trim().toLowerCase();
      const coordKey =
        loc.latitude !== undefined && loc.longitude !== undefined
          ? `${loc.latitude.toFixed(3)},${loc.longitude.toFixed(3)}`
          : '';
      const dedupeKey = nameKey ? `n:${nameKey}` : `c:${coordKey}`;
      if (!dedupeKey || dedupeKey === 'c:') continue;

      const ts = row.createdAt instanceof Date ? row.createdAt.getTime() : Number(row.createdAt);
      const existing = grouped.get(dedupeKey);
      if (existing) {
        existing.count += 1;
        if (ts > existing.lastUsedAt) {
          existing.lastUsedAt = ts;
          if (
            (loc.latitude !== undefined && existing.location.latitude === undefined) ||
            (loc.address && !existing.location.address)
          ) {
            existing.location = loc;
          }
        }
      } else {
        grouped.set(dedupeKey, {
          location: loc,
          count: 1,
          lastUsedAt: ts,
        });
      }
    }

    return [...grouped.values()]
      .sort((a, b) => b.lastUsedAt - a.lastUsedAt || b.count - a.count)
      .slice(0, safeLimit);
  }

  async reverseGeocode(
    latitude: number,
    longitude: number,
    coordinateType: MemoLocationCoordinateType = 'WGS84'
  ): Promise<ReverseGeocodeResponseDto> {
    return this.engine.reverseGeocode(latitude, longitude, coordinateType);
  }

  async searchLocations(
    query: string,
    options?: {
      latitude?: number;
      longitude?: number;
      limit?: number;
    }
  ): Promise<LocationSearchResponseDto> {
    return this.engine.searchLocations(query, options);
  }
}
