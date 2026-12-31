import { useEffect, useRef } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { gcj02ToWgs84, isInGcj02Region, wgs84ToGcj02 } from '../../utils/location';

export type MapTileMode = 'amap' | 'osm';

interface LeafletMapProps {
  /** Canonical WGS84 latitude */
  latitude?: number;
  /** Canonical WGS84 longitude */
  longitude?: number;
  /** Tile layer mode: 'amap' (GCJ02 China vector tiles) or 'osm' (WGS84 global tiles) */
  tileMode: MapTileMode;
  /** Allow clicking / dragging pin to pick coordinates */
  interactive?: boolean;
  /** Height CSS class */
  className?: string;
  /** Callback with canonical WGS84 coordinates */
  onPick?: (latitude: number, longitude: number) => void;
}

const DEFAULT_CENTER_WGS84 = { latitude: 39.9087, longitude: 116.3975 }; // Beijing fallback

function createPinIcon(): L.DivIcon {
  return L.divIcon({
    className: 'aimo-map-pin',
    html: `<div style="position:relative;width:28px;height:36px;display:flex;align-items:center;justify-content:center;">
      <svg xmlns="http://www.w3.org/2000/svg" width="28" height="36" viewBox="0 0 28 36" fill="none">
        <path d="M14 1C6.82 1 1 6.82 1 14c0 9.75 13 21 13 21s13-11.25 13-21C27 6.82 21.18 1 14 1z" fill="#16a34a" stroke="#ffffff" stroke-width="2"/>
        <circle cx="14" cy="14" r="4.5" fill="#ffffff"/>
      </svg>
    </div>`,
    iconSize: [28, 36],
    iconAnchor: [14, 35],
  });
}

function wgsToDisplayLatLng(lat: number, lng: number, mode: MapTileMode): [number, number] {
  if (mode === 'amap' && isInGcj02Region(lat, lng)) {
    const gcj = wgs84ToGcj02(lat, lng);
    return [gcj.latitude, gcj.longitude];
  }
  return [lat, lng];
}

function displayLatLngToWgs(
  lat: number,
  lng: number,
  mode: MapTileMode
): { latitude: number; longitude: number } {
  if (mode === 'amap' && isInGcj02Region(lat, lng)) {
    return gcj02ToWgs84(lat, lng);
  }
  return {
    latitude: Math.round(lat * 1_000_000) / 1_000_000,
    longitude: Math.round(lng * 1_000_000) / 1_000_000,
  };
}

function createTileLayer(mode: MapTileMode): L.TileLayer {
  if (mode === 'amap') {
    return L.tileLayer(
      'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}',
      {
        subdomains: ['1', '2', '3', '4'],
        maxZoom: 18,
        attribution: '&copy; 高德地图',
      }
    );
  }
  return L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
    maxZoom: 19,
    attribution: '&copy; OpenStreetMap',
  });
}

export function LeafletMap({
  latitude,
  longitude,
  tileMode,
  interactive = true,
  className = 'h-56 w-full',
  onPick,
}: LeafletMapProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const mapRef = useRef<L.Map | null>(null);
  const tileLayerRef = useRef<L.TileLayer | null>(null);
  const markerRef = useRef<L.Marker | null>(null);
  const tileModeRef = useRef<MapTileMode>(tileMode);
  const onPickRef = useRef(onPick);

  tileModeRef.current = tileMode;
  onPickRef.current = onPick;

  const hasCoords =
    typeof latitude === 'number' &&
    typeof longitude === 'number' &&
    Number.isFinite(latitude) &&
    Number.isFinite(longitude);

  // Initialize Leaflet map once
  useEffect(() => {
    const el = containerRef.current;
    if (!el || mapRef.current) return;

    const initialLat = hasCoords ? latitude! : DEFAULT_CENTER_WGS84.latitude;
    const initialLng = hasCoords ? longitude! : DEFAULT_CENTER_WGS84.longitude;
    const [displayLat, displayLng] = wgsToDisplayLatLng(initialLat, initialLng, tileModeRef.current);

    const mapInstance = L.map(el, {
      center: [displayLat, displayLng],
      zoom: hasCoords ? 15 : 11,
      zoomControl: true,
      attributionControl: true,
      scrollWheelZoom: interactive,
    });

    const layer = createTileLayer(tileModeRef.current);
    layer.addTo(mapInstance);
    tileLayerRef.current = layer;

    if (hasCoords) {
      const marker = L.marker([displayLat, displayLng], {
        icon: createPinIcon(),
        draggable: interactive,
      }).addTo(mapInstance);

      if (interactive) {
        marker.on('dragend', () => {
          const pos = marker.getLatLng();
          const wgs = displayLatLngToWgs(pos.lat, pos.lng, tileModeRef.current);
          onPickRef.current?.(wgs.latitude, wgs.longitude);
        });
      }
      markerRef.current = marker;
    }

    if (interactive) {
      mapInstance.on('click', (e: L.LeafletMouseEvent) => {
        const wgs = displayLatLngToWgs(e.latlng.lat, e.latlng.lng, tileModeRef.current);
        onPickRef.current?.(wgs.latitude, wgs.longitude);
      });
    }

    mapRef.current = mapInstance;

    // Ensure tiles size correctly inside Headless UI Dialog transitions
    const resizeTimer = window.setTimeout(() => {
      mapInstance.invalidateSize();
    }, 220);

    return () => {
      window.clearTimeout(resizeTimer);
      mapInstance.remove();
      mapRef.current = null;
      tileLayerRef.current = null;
      markerRef.current = null;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Switch tile layer when tileMode changes
  useEffect(() => {
    const mapInstance = mapRef.current;
    if (!mapInstance) return;

    if (tileLayerRef.current) {
      mapInstance.removeLayer(tileLayerRef.current);
    }
    const nextLayer = createTileLayer(tileMode);
    nextLayer.addTo(mapInstance);
    tileLayerRef.current = nextLayer;

    // Re-project center & marker to match the new tile CRS
    if (hasCoords) {
      const [displayLat, displayLng] = wgsToDisplayLatLng(latitude!, longitude!, tileMode);
      markerRef.current?.setLatLng([displayLat, displayLng]);
      mapInstance.setView([displayLat, displayLng], mapInstance.getZoom(), { animate: false });
    }
  }, [tileMode, hasCoords, latitude, longitude]);

  // Update marker position & center when coordinates change
  useEffect(() => {
    const mapInstance = mapRef.current;
    if (!mapInstance) return;

    if (!hasCoords) {
      if (markerRef.current) {
        mapInstance.removeLayer(markerRef.current);
        markerRef.current = null;
      }
      return;
    }

    const [displayLat, displayLng] = wgsToDisplayLatLng(latitude!, longitude!, tileMode);
    if (markerRef.current) {
      markerRef.current.setLatLng([displayLat, displayLng]);
    } else {
      const marker = L.marker([displayLat, displayLng], {
        icon: createPinIcon(),
        draggable: interactive,
      }).addTo(mapInstance);
      if (interactive) {
        marker.on('dragend', () => {
          const pos = marker.getLatLng();
          const wgs = displayLatLngToWgs(pos.lat, pos.lng, tileModeRef.current);
          onPickRef.current?.(wgs.latitude, wgs.longitude);
        });
      }
      markerRef.current = marker;
    }

    const nextZoom = Math.max(mapInstance.getZoom(), 15);
    mapInstance.setView([displayLat, displayLng], nextZoom, { animate: true });
  }, [hasCoords, latitude, longitude, tileMode, interactive]);

  return (
    <div
      ref={containerRef}
      className={`rounded-lg overflow-hidden border border-gray-200 dark:border-dark-700 bg-gray-100 dark:bg-dark-900 z-0 ${className}`}
    />
  );
}
