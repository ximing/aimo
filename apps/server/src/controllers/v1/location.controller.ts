import { CurrentUser, Get, JsonController, QueryParam } from 'routing-controllers';
import { Service } from 'typedi';

import { ErrorCode } from '../../constants/error-codes.js';
import { LocationService } from '../../services/location.service.js';
import { logger } from '../../utils/logger.js';
import { ResponseUtil as ResponseUtility } from '../../utils/response.js';

import type { MemoLocationCoordinateType, UserInfoDto } from '@aimo/dto';

@Service()
@JsonController('/api/v1/locations')
export class LocationV1Controller {
  constructor(private locationService: LocationService) {}

  /**
   * GET /api/v1/locations/recent
   * Return deduplicated recent locations used by the authenticated user.
   */
  @Get('/recent')
  async getRecentLocations(
    @CurrentUser() user: UserInfoDto,
    @QueryParam('q') query?: string,
    @QueryParam('limit') limit: number = 12
  ) {
    try {
      if (!user?.uid) {
        return ResponseUtility.error(ErrorCode.UNAUTHORIZED);
      }
      const items = await this.locationService.getRecentLocations(user.uid, query, limit);
      return ResponseUtility.success({ items });
    } catch (error) {
      logger.error('Get recent locations error:', error);
      return ResponseUtility.error(ErrorCode.DB_ERROR);
    }
  }

  /**
   * GET /api/v1/locations/reverse?lat=...&lng=...&coordinateType=WGS84
   * Reverse geocode coordinates into a canonical WGS84 MemoLocationDto.
   */
  @Get('/reverse')
  async reverseGeocode(
    @CurrentUser() user: UserInfoDto,
    @QueryParam('lat') latStr?: string,
    @QueryParam('lng') lngStr?: string,
    @QueryParam('coordinateType') coordinateType: string = 'WGS84'
  ) {
    try {
      if (!user?.uid) {
        return ResponseUtility.error(ErrorCode.UNAUTHORIZED);
      }
      const lat = Number(latStr);
      const lng = Number(lngStr);
      if (
        !latStr ||
        !lngStr ||
        !Number.isFinite(lat) ||
        !Number.isFinite(lng) ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180
      ) {
        return ResponseUtility.error(
          ErrorCode.PARAMS_ERROR,
          'Valid lat and lng query parameters are required'
        );
      }
      if (coordinateType !== 'WGS84' && coordinateType !== 'GCJ02') {
        return ResponseUtility.error(
          ErrorCode.PARAMS_ERROR,
          'coordinateType must be WGS84 or GCJ02'
        );
      }

      const result = await this.locationService.reverseGeocode(
        lat,
        lng,
        coordinateType as MemoLocationCoordinateType
      );
      return ResponseUtility.success(result);
    } catch (error) {
      logger.error('Reverse geocode error:', error);
      return ResponseUtility.error(
        ErrorCode.SYSTEM_ERROR,
        error instanceof Error ? error.message : 'Failed to reverse geocode'
      );
    }
  }

  /**
   * GET /api/v1/locations/search?q=...&lat=...&lng=...&limit=8
   * Search places/POIs by keyword.
   */
  @Get('/search')
  async searchLocations(
    @CurrentUser() user: UserInfoDto,
    @QueryParam('q') query?: string,
    @QueryParam('lat') latStr?: string,
    @QueryParam('lng') lngStr?: string,
    @QueryParam('limit') limit: number = 8
  ) {
    try {
      if (!user?.uid) {
        return ResponseUtility.error(ErrorCode.UNAUTHORIZED);
      }
      const trimmed = (query || '').trim();
      if (!trimmed) {
        return ResponseUtility.success({ items: [], provider: 'fallback' });
      }
      if (trimmed.length > 100) {
        return ResponseUtility.error(ErrorCode.PARAMS_ERROR, 'Query is too long');
      }

      const lat = latStr !== undefined ? Number(latStr) : undefined;
      const lng = lngStr !== undefined ? Number(lngStr) : undefined;
      const hasBias =
        lat !== undefined &&
        lng !== undefined &&
        Number.isFinite(lat) &&
        Number.isFinite(lng) &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;

      const result = await this.locationService.searchLocations(trimmed, {
        latitude: hasBias ? lat : undefined,
        longitude: hasBias ? lng : undefined,
        limit,
      });
      return ResponseUtility.success(result);
    } catch (error) {
      logger.error('Search locations error:', error);
      return ResponseUtility.error(ErrorCode.SYSTEM_ERROR, 'Failed to search locations');
    }
  }
}
