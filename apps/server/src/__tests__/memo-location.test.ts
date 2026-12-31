import {
  buildLocationSearchText,
  extractLocationColumns,
  gcj02ToWgs84,
  isInGcj02Region,
  normalizeMemoLocation,
  parseStoredMemoLocation,
  serializeMemoLocation,
  wgs84ToGcj02,
} from '../utils/location.js';
import {
  formatAmapRegeoLocation,
  formatAmapSearchLocations,
  formatNominatimLocation,
  GeocodingEngine,
} from '../utils/geocoding.js';

describe('memo location utils', () => {
  test('normalizes valid location objects, trims fields, and canonicalizes GCJ02 to WGS84', () => {
    const gcj = wgs84ToGcj02(30.2429, 120.1487);
    const normalized = normalizeMemoLocation({
      name: '  西湖  ',
      address: ' 浙江省杭州市西湖区 ',
      country: ' 中国 ',
      province: ' 浙江省 ',
      city: ' 杭州市 ',
      district: ' 西湖区 ',
      latitude: gcj.latitude,
      longitude: gcj.longitude,
      coordinateType: 'GCJ02',
      source: 'map',
    });

    expect(normalized).not.toBeNull();
    expect(normalized!.name).toBe('西湖');
    expect(normalized!.address).toBe('浙江省杭州市西湖区');
    expect(normalized!.country).toBe('中国');
    expect(normalized!.province).toBe('浙江省');
    expect(normalized!.city).toBe('杭州市');
    expect(normalized!.district).toBe('西湖区');
    expect(normalized!.coordinateType).toBe('WGS84');
    expect(normalized!.source).toBe('map');
    // Round-trip accuracy should be well within 1 meter (~0.00001 deg)
    expect(Math.abs(normalized!.latitude! - 30.2429)).toBeLessThan(0.00001);
    expect(Math.abs(normalized!.longitude! - 120.1487)).toBeLessThan(0.00001);
  });

  test('WGS84 <-> GCJ02 round-trip is accurate in mainland China and identity outside', () => {
    expect(isInGcj02Region(39.9087, 116.3975)).toBe(true); // Beijing
    expect(isInGcj02Region(22.3193, 114.1694)).toBe(true); // Hong Kong
    expect(isInGcj02Region(25.033, 121.565)).toBe(false); // Taipei (WGS84)
    expect(isInGcj02Region(37.7749, -122.4194)).toBe(false); // San Francisco

    const gcj = wgs84ToGcj02(39.9087, 116.3975);
    // GCJ-02 offset in Beijing is hundreds of meters
    expect(Math.abs(gcj.latitude - 39.9087) + Math.abs(gcj.longitude - 116.3975)).toBeGreaterThan(
      0.003
    );
    const back = gcj02ToWgs84(gcj.latitude, gcj.longitude);
    expect(Math.abs(back.latitude - 39.9087)).toBeLessThan(0.00001);
    expect(Math.abs(back.longitude - 116.3975)).toBeLessThan(0.00001);

    // Overseas coordinates stay identical
    expect(wgs84ToGcj02(37.7749, -122.4194)).toEqual({ latitude: 37.7749, longitude: -122.4194 });
    expect(gcj02ToWgs84(37.7749, -122.4194)).toEqual({ latitude: 37.7749, longitude: -122.4194 });
  });

  test('defaults coordinateType to WGS84 when coordinates are provided without type', () => {
    expect(
      normalizeMemoLocation({
        name: '公司',
        latitude: 39.9929,
        longitude: 116.4807,
      })
    ).toEqual({
      name: '公司',
      latitude: 39.9929,
      longitude: 116.4807,
      coordinateType: 'WGS84',
    });
  });

  test('returns null for empty or nullish inputs', () => {
    expect(normalizeMemoLocation(null)).toBeNull();
    expect(normalizeMemoLocation(undefined)).toBeNull();
    expect(normalizeMemoLocation({ name: '   ', address: '' })).toBeNull();
  });

  test('validates coordinate pairs, ranges, types, source, and field lengths', () => {
    expect(() => normalizeMemoLocation('invalid')).toThrow(/object/i);
    expect(() => normalizeMemoLocation({ latitude: 39.9 })).toThrow(/both/i);
    expect(() => normalizeMemoLocation({ latitude: 91, longitude: 116 })).toThrow(/range/i);
    expect(() => normalizeMemoLocation({ latitude: 39.9, longitude: 181 })).toThrow(/range/i);
    expect(() =>
      normalizeMemoLocation({ latitude: 39.9, longitude: 116.4, coordinateType: 'BD09' })
    ).toThrow(/WGS84 or GCJ02/i);
    expect(() =>
      normalizeMemoLocation({ name: 'Test', source: 'satellite' })
    ).toThrow(/source/i);
    expect(() => normalizeMemoLocation({ name: 'a'.repeat(201) })).toThrow(/200/);
    expect(() => normalizeMemoLocation({ address: 'a'.repeat(501) })).toThrow(/500/);
    expect(() => normalizeMemoLocation({ city: 'a'.repeat(101) })).toThrow(/100/);
  });

  test('extracts indexed columns and builds deduplicated search text', () => {
    const loc = normalizeMemoLocation({
      name: '望京SOHO',
      address: '北京市朝阳区望京街10号',
      province: '北京市',
      city: '北京市',
      district: '朝阳区',
      latitude: 39.9963,
      longitude: 116.481,
      coordinateType: 'WGS84',
    });
    expect(extractLocationColumns(loc)).toEqual({
      locationName: '望京SOHO',
      locationCity: '北京市',
      locationLat: 39.9963,
      locationLng: 116.481,
    });
    expect(extractLocationColumns(null)).toEqual({
      locationName: null,
      locationCity: null,
      locationLat: null,
      locationLng: null,
    });
    expect(buildLocationSearchText(loc)).toContain('望京SOHO');
    expect(buildLocationSearchText(loc)).toContain('北京市');
  });

  test('serializes and parses stored MySQL objects and LanceDB JSON strings safely', () => {
    const loc = {
      name: '故宫博物院',
      address: '北京市东城区景山前街4号',
      latitude: 39.918,
      longitude: 116.397,
      coordinateType: 'WGS84' as const,
    };
    const serialized = serializeMemoLocation(loc);
    expect(typeof serialized).toBe('string');
    expect(parseStoredMemoLocation(serialized)).toEqual(loc);
    expect(parseStoredMemoLocation(loc)).toEqual(loc);
    expect(parseStoredMemoLocation(null)).toBeUndefined();
    expect(parseStoredMemoLocation('{malformed json')).toBeUndefined();
  });

  test('formats Nominatim reverse/search responses into canonical MemoLocationDto', () => {
    const loc = formatNominatimLocation(
      {
        name: '故宫博物院',
        display_name: '故宫博物院, 景山前街, 东城区, 北京市, 中国',
        lat: '39.916345',
        lon: '116.397155',
        address: {
          country: '中国',
          city: '北京市',
          district: '东城区',
          road: '景山前街',
          house_number: '4号',
        },
      },
      undefined,
      undefined,
      'search'
    );

    expect(loc).toEqual({
      name: '故宫博物院',
      address: '北京市东城区景山前街4号',
      country: '中国',
      city: '北京市',
      district: '东城区',
      latitude: 39.916345,
      longitude: 116.397155,
      coordinateType: 'WGS84',
      source: 'search',
    });
  });

  test('GeocodingEngine reverseGeocode falls back gracefully when external provider fails', async () => {
    const originalFetch = globalThis.fetch;
    globalThis.fetch = (async () => {
      throw new Error('network unreachable');
    }) as typeof fetch;

    try {
      const engine = new GeocodingEngine(() => ({
        amapWebKey: '',
        nominatimBaseUrl: 'https://nominatim.openstreetmap.org',
        userAgent: 'AimoTest/1.0',
        timeoutMs: 1000,
      }));
      const res = await engine.reverseGeocode(39.9087, 116.3975, 'WGS84');
      expect(res.provider).toBe('fallback');
      expect(res.location).toEqual({
        latitude: 39.9087,
        longitude: 116.3975,
        coordinateType: 'WGS84',
        source: 'gps',
      });
    } finally {
      globalThis.fetch = originalFetch;
    }
  });

  test('formats AMap regeo and search responses into canonical WGS84 MemoLocationDto', () => {
    const gcj = wgs84ToGcj02(39.918, 116.397);
    const regeo = formatAmapRegeoLocation(
      {
        status: '1',
        regeocode: {
          formatted_address: '北京市东城区景山前街4号',
          addressComponent: {
            country: '中国',
            province: '北京市',
            city: [],
            district: '东城区',
          },
          pois: [{ name: '故宫博物院' }],
        },
      },
      39.918,
      116.397
    );
    expect(regeo).toEqual({
      name: '故宫博物院',
      address: '北京市东城区景山前街4号',
      country: '中国',
      province: '北京市',
      city: '北京市',
      district: '东城区',
      latitude: 39.918,
      longitude: 116.397,
      coordinateType: 'WGS84',
      source: 'gps',
    });

    const searched = formatAmapSearchLocations({
      status: '1',
      pois: [
        {
          name: '故宫博物院',
          address: '景山前街4号',
          pname: '北京市',
          cityname: '北京市',
          adname: '东城区',
          location: `${gcj.longitude},${gcj.latitude}`,
        },
      ],
    });
    expect(searched).toHaveLength(1);
    expect(searched[0].coordinateType).toBe('WGS84');
    expect(Math.abs(searched[0].latitude! - 39.918)).toBeLessThan(0.00001);
    expect(Math.abs(searched[0].longitude! - 116.397)).toBeLessThan(0.00001);
  });
});
