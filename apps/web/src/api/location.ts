import type {
  LocationSearchResponseDto,
  MemoLocationCoordinateType,
  RecentLocationsResponseDto,
  ReverseGeocodeResponseDto,
} from '@aimo/dto';
import request from '../utils/request';

export const getRecentLocations = (params?: { q?: string; limit?: number }) => {
  return request.get<unknown, { code: number; data: RecentLocationsResponseDto }>(
    '/api/v1/locations/recent',
    { params }
  );
};

export const reverseGeocode = (
  lat: number,
  lng: number,
  coordinateType: MemoLocationCoordinateType = 'WGS84'
) => {
  return request.get<unknown, { code: number; data: ReverseGeocodeResponseDto }>(
    '/api/v1/locations/reverse',
    {
      params: { lat, lng, coordinateType },
    }
  );
};

export const searchLocations = (
  q: string,
  options?: { lat?: number; lng?: number; limit?: number }
) => {
  return request.get<unknown, { code: number; data: LocationSearchResponseDto }>(
    '/api/v1/locations/search',
    {
      params: {
        q,
        ...(options?.lat !== undefined ? { lat: options.lat } : {}),
        ...(options?.lng !== undefined ? { lng: options.lng } : {}),
        ...(options?.limit !== undefined ? { limit: options.limit } : {}),
      },
    }
  );
};
