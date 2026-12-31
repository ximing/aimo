import { Fragment, useEffect, useRef, useState } from 'react';
import { Dialog, Transition } from '@headlessui/react';
import {
  Crosshair,
  Loader2,
  MapPin,
  Search,
  Trash2,
  X,
  Clock,
  Layers,
} from 'lucide-react';
import type { MemoLocationDto, RecentLocationItemDto } from '@aimo/dto';
import * as locationApi from '../../api/location';
import {
  formatCoordinates,
  formatLocationLabel,
  hasValidCoordinates,
  isInGcj02Region,
  normalizeWebLocation,
  toWgs84Point,
} from '../../utils/location';
import { LeafletMap, type MapTileMode } from './leaflet-map';

interface LocationPickerModalProps {
  isOpen: boolean;
  initialLocation?: MemoLocationDto | null;
  onClose: () => void;
  onConfirm: (location: MemoLocationDto | null) => void;
}

export function LocationPickerModal({
  isOpen,
  initialLocation,
  onClose,
  onConfirm,
}: LocationPickerModalProps) {
  const [draft, setDraft] = useState<MemoLocationDto | null>(null);
  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<MemoLocationDto[]>([]);
  const [searching, setSearching] = useState(false);
  const [recentLocations, setRecentLocations] = useState<RecentLocationItemDto[]>([]);
  const [locating, setLocating] = useState(false);
  const [reversing, setReversing] = useState(false);
  const [error, setError] = useState('');
  const [tileMode, setTileMode] = useState<MapTileMode>('amap');

  const reverseSeqRef = useRef(0);
  const searchSeqRef = useRef(0);

  // Sync initial state when modal opens
  useEffect(() => {
    if (!isOpen) return;
    const normalized = normalizeWebLocation(initialLocation);
    setDraft(normalized);
    setSearchQuery('');
    setSearchResults([]);
    setError('');
    if (normalized && hasValidCoordinates(normalized)) {
      const wgs = toWgs84Point(normalized)!;
      setTileMode(isInGcj02Region(wgs.latitude, wgs.longitude) ? 'amap' : 'osm');
    } else {
      setTileMode('amap');
    }

    locationApi
      .getRecentLocations({ limit: 8 })
      .then((res) => {
        if (res.code === 0 && res.data?.items) {
          setRecentLocations(res.data.items);
        }
      })
      .catch(() => {
        // Non-blocking: recent locations are optional
      });
  }, [isOpen, initialLocation]);

  const handleSearch = async (keyword?: string) => {
    const q = (keyword ?? searchQuery).trim();
    if (!q) {
      setSearchResults([]);
      return;
    }
    const seq = ++searchSeqRef.current;
    setSearching(true);
    setError('');
    try {
      const wgs = toWgs84Point(draft);
      const res = await locationApi.searchLocations(q, {
        lat: wgs?.latitude,
        lng: wgs?.longitude,
        limit: 8,
      });
      if (seq !== searchSeqRef.current) return;
      if (res.code === 0 && res.data?.items) {
        setSearchResults(res.data.items);
        if (res.data.items.length === 0) {
          setError('未找到匹配的地点，你可以直接在地图点击选点或手动填写名称');
        }
      }
    } catch {
      if (seq === searchSeqRef.current) {
        setError('地点搜索失败，请稍后重试或直接在地图点选');
      }
    } finally {
      if (seq === searchSeqRef.current) {
        setSearching(false);
      }
    }
  };

  const resolveCoordinates = async (lat: number, lng: number, source: 'gps' | 'map') => {
    const seq = ++reverseSeqRef.current;
    setReversing(true);
    setError('');

    // Immediately reflect pin position on the map
    setDraft((prev) => ({
      ...prev,
      latitude: lat,
      longitude: lng,
      coordinateType: 'WGS84',
      source,
    }));

    try {
      const res = await locationApi.reverseGeocode(lat, lng, 'WGS84');
      if (seq !== reverseSeqRef.current) return;
      if (res.code === 0 && res.data?.location) {
        setDraft({
          ...res.data.location,
          source,
        });
      }
    } catch {
      // Coordinate-only location remains valid even when reverse geocoding fails
    } finally {
      if (seq === reverseSeqRef.current) {
        setReversing(false);
      }
    }
  };

  const handleLocateCurrent = () => {
    if (!('geolocation' in navigator)) {
      setError('当前浏览器不支持定位，请搜索地点或在地图点击选点');
      return;
    }
    setLocating(true);
    setError('');
    navigator.geolocation.getCurrentPosition(
      async (pos) => {
        const lat = Math.round(pos.coords.latitude * 1_000_000) / 1_000_000;
        const lng = Math.round(pos.coords.longitude * 1_000_000) / 1_000_000;
        setTileMode(isInGcj02Region(lat, lng) ? 'amap' : 'osm');
        setLocating(false);
        await resolveCoordinates(lat, lng, 'gps');
      },
      (geoErr) => {
        setLocating(false);
        if (geoErr.code === geoErr.PERMISSION_DENIED) {
          setError('浏览器定位权限被拒绝，请在地址栏允许定位，或在地图上直接选点');
        } else if (geoErr.code === geoErr.TIMEOUT) {
          setError('获取当前位置超时，请重试或直接在地图点选');
        } else {
          setError('无法获取当前位置（非 HTTPS 环境或定位不可用），请搜索或在地图点选');
        }
      },
      {
        enableHighAccuracy: true,
        timeout: 10000,
        maximumAge: 30000,
      }
    );
  };

  const handleSelectCandidate = (loc: MemoLocationDto) => {
    const normalized = normalizeWebLocation(loc);
    if (!normalized) return;
    setDraft(normalized);
    setSearchResults([]);
    setError('');
    if (hasValidCoordinates(normalized)) {
      const wgs = toWgs84Point(normalized)!;
      setTileMode(isInGcj02Region(wgs.latitude, wgs.longitude) ? 'amap' : 'osm');
    }
  };

  const handleConfirm = () => {
    const normalized = normalizeWebLocation(draft);
    onConfirm(normalized);
    onClose();
  };

  const handleClear = () => {
    onConfirm(null);
    onClose();
  };

  const wgsPoint = toWgs84Point(draft);

  return (
    <Transition appear show={isOpen} as={Fragment}>
      <Dialog as="div" className="relative z-50" onClose={onClose}>
        <Transition.Child
          as={Fragment}
          enter="ease-out duration-200"
          enterFrom="opacity-0"
          enterTo="opacity-100"
          leave="ease-in duration-150"
          leaveFrom="opacity-100"
          leaveTo="opacity-0"
        >
          <div className="fixed inset-0 bg-black/35 backdrop-blur-[1px]" />
        </Transition.Child>

        <div className="fixed inset-0 overflow-y-auto">
          <div className="flex min-h-full items-center justify-center p-4">
            <Transition.Child
              as={Fragment}
              enter="ease-out duration-200"
              enterFrom="opacity-0 scale-95"
              enterTo="opacity-100 scale-100"
              leave="ease-in duration-150"
              leaveFrom="opacity-100 scale-100"
              leaveTo="opacity-0 scale-95"
            >
              <Dialog.Panel className="w-full max-w-xl transform overflow-hidden rounded-xl bg-white dark:bg-dark-800 shadow-2xl border border-gray-200 dark:border-dark-700 transition-all">
                {/* Header */}
                <div className="flex items-center justify-between px-5 py-3.5 border-b border-gray-100 dark:border-dark-700">
                  <div className="flex items-center gap-2">
                    <MapPin className="w-4 h-4 text-primary-600 dark:text-primary-400" />
                    <Dialog.Title className="text-base font-semibold text-gray-900 dark:text-white">
                      选择位置
                    </Dialog.Title>
                  </div>
                  <button
                    type="button"
                    onClick={onClose}
                    className="p-1 text-gray-400 hover:text-gray-600 dark:hover:text-gray-200 rounded-full hover:bg-gray-100 dark:hover:bg-dark-700 transition-colors cursor-pointer"
                    aria-label="关闭"
                  >
                    <X className="w-5 h-5" />
                  </button>
                </div>

                {/* Body */}
                <div className="p-5 space-y-4">
                  {/* Search + Locate current bar */}
                  <div className="flex items-center gap-2">
                    <div className="relative flex-1">
                      <Search className="w-4 h-4 text-gray-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
                      <input
                        type="text"
                        value={searchQuery}
                        onChange={(e) => setSearchQuery(e.target.value)}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter') {
                            e.preventDefault();
                            handleSearch();
                          }
                        }}
                        placeholder="搜索地点、建筑、城市..."
                        className="w-full pl-9 pr-16 py-2 text-sm rounded-lg border border-gray-200 dark:border-dark-600 bg-gray-50 dark:bg-dark-700 text-gray-900 dark:text-gray-100 placeholder-gray-400 focus:outline-none focus:border-primary-500"
                      />
                      <button
                        type="button"
                        onClick={() => handleSearch()}
                        disabled={searching || !searchQuery.trim()}
                        className="absolute right-1.5 top-1/2 -translate-y-1/2 px-2.5 py-1 text-xs font-medium text-primary-600 dark:text-primary-400 hover:bg-primary-50 dark:hover:bg-primary-900/30 rounded disabled:opacity-40 cursor-pointer"
                      >
                        {searching ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : '搜索'}
                      </button>
                    </div>

                    <button
                      type="button"
                      onClick={handleLocateCurrent}
                      disabled={locating}
                      className="inline-flex items-center gap-1.5 px-3 py-2 text-xs font-medium rounded-lg border border-primary-200 dark:border-primary-800 bg-primary-50 dark:bg-primary-900/20 text-primary-700 dark:text-primary-300 hover:bg-primary-100 dark:hover:bg-primary-900/40 transition-colors disabled:opacity-50 shrink-0 cursor-pointer"
                    >
                      {locating ? (
                        <Loader2 className="w-3.5 h-3.5 animate-spin" />
                      ) : (
                        <Crosshair className="w-3.5 h-3.5" />
                      )}
                      <span>{locating ? '定位中' : '当前定位'}</span>
                    </button>
                  </div>

                  {/* Search results list */}
                  {searchResults.length > 0 && (
                    <div className="max-h-40 overflow-y-auto rounded-lg border border-gray-200 dark:border-dark-700 divide-y divide-gray-100 dark:divide-dark-700 bg-white dark:bg-dark-900">
                      {searchResults.map((item, idx) => (
                        <button
                          key={`${item.name || ''}-${item.latitude ?? idx}-${idx}`}
                          type="button"
                          onClick={() => handleSelectCandidate(item)}
                          className="w-full text-left px-3 py-2 hover:bg-primary-50 dark:hover:bg-primary-900/20 transition-colors cursor-pointer"
                        >
                          <div className="text-sm font-medium text-gray-800 dark:text-gray-200 truncate">
                            {formatLocationLabel(item)}
                          </div>
                          {item.address && item.address !== item.name && (
                            <div className="text-xs text-gray-500 dark:text-gray-400 truncate mt-0.5">
                              {item.address}
                            </div>
                          )}
                        </button>
                      ))}
                    </div>
                  )}

                  {/* Interactive Map */}
                  <div className="relative">
                    <LeafletMap
                      latitude={wgsPoint?.latitude}
                      longitude={wgsPoint?.longitude}
                      tileMode={tileMode}
                      interactive
                      className="h-56 w-full"
                      onPick={(lat, lng) => resolveCoordinates(lat, lng, 'map')}
                    />
                    <div className="absolute top-2 right-2 z-[400] flex items-center gap-1 bg-white/90 dark:bg-dark-800/90 backdrop-blur-sm rounded-md shadow border border-gray-200 dark:border-dark-600 p-0.5 text-xs">
                      <Layers className="w-3.5 h-3.5 text-gray-500 ml-1" />
                      <button
                        type="button"
                        onClick={() => setTileMode('amap')}
                        className={`px-2 py-0.5 rounded transition-colors cursor-pointer ${
                          tileMode === 'amap'
                            ? 'bg-primary-600 text-white'
                            : 'text-gray-600 dark:text-gray-300 hover:bg-gray-100 dark:hover:bg-dark-700'
                        }`}
                      >
                        高德
                      </button>
                      <button
                        type="button"
                        onClick={() => setTileMode('osm')}
                        className={`px-2 py-0.5 rounded transition-colors cursor-pointer ${
                          tileMode === 'osm'
                            ? 'bg-primary-600 text-white'
                            : 'text-gray-600 dark:text-gray-300 hover:bg-gray-100 dark:hover:bg-dark-700'
                        }`}
                      >
                        OSM
                      </button>
                    </div>
                    <div className="mt-1.5 flex items-center justify-between text-xs text-gray-500 dark:text-gray-400">
                      <span>点击地图或拖动标记即可选点</span>
                      {reversing ? (
                        <span className="inline-flex items-center gap-1 text-primary-600 dark:text-primary-400">
                          <Loader2 className="w-3 h-3 animate-spin" />
                          正在解析地址...
                        </span>
                      ) : wgsPoint ? (
                        <span className="font-mono text-[11px]">
                          WGS84: {formatCoordinates(wgsPoint.latitude, wgsPoint.longitude)}
                        </span>
                      ) : null}
                    </div>
                  </div>

                  {/* Error banner */}
                  {error && (
                    <div className="px-3 py-2 rounded-lg bg-amber-50 dark:bg-amber-900/20 border border-amber-200 dark:border-amber-800 text-xs text-amber-700 dark:text-amber-300">
                      {error}
                    </div>
                  )}

                  {/* Recent locations */}
                  {recentLocations.length > 0 && (
                    <div className="space-y-1.5">
                      <div className="flex items-center gap-1 text-xs font-medium text-gray-500 dark:text-gray-400">
                        <Clock className="w-3.5 h-3.5" />
                        <span>常用地点</span>
                      </div>
                      <div className="flex flex-wrap gap-1.5">
                        {recentLocations.map((item, idx) => (
                          <button
                            key={`${item.location.name || idx}-${idx}`}
                            type="button"
                            onClick={() => handleSelectCandidate(item.location)}
                            className="inline-flex items-center gap-1 px-2.5 py-1 text-xs rounded-full bg-gray-100 dark:bg-dark-700 text-gray-700 dark:text-gray-300 hover:bg-primary-50 dark:hover:bg-primary-900/30 hover:text-primary-700 dark:hover:text-primary-300 transition-colors max-w-[180px] cursor-pointer"
                            title={item.location.address || item.location.name}
                          >
                            <MapPin className="w-3 h-3 shrink-0" />
                            <span className="truncate">{formatLocationLabel(item.location)}</span>
                          </button>
                        ))}
                      </div>
                    </div>
                  )}

                  {/* Editable Name & Address */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-1">
                    <div>
                      <label className="block text-xs font-medium text-gray-600 dark:text-gray-400 mb-1">
                        地点名称
                      </label>
                      <input
                        type="text"
                        maxLength={200}
                        value={draft?.name || ''}
                        onChange={(e) =>
                          setDraft((prev) => ({
                            ...prev,
                            name: e.target.value,
                            source: prev?.source || 'manual',
                          }))
                        }
                        placeholder="如：西湖、家里、常去的咖啡馆"
                        className="w-full px-3 py-1.5 text-sm rounded-lg border border-gray-200 dark:border-dark-600 bg-white dark:bg-dark-700 text-gray-900 dark:text-gray-100 placeholder-gray-400 focus:outline-none focus:border-primary-500"
                      />
                    </div>
                    <div>
                      <label className="block text-xs font-medium text-gray-600 dark:text-gray-400 mb-1">
                        详细地址（可选）
                      </label>
                      <input
                        type="text"
                        maxLength={500}
                        value={draft?.address || ''}
                        onChange={(e) =>
                          setDraft((prev) => ({
                            ...prev,
                            address: e.target.value,
                            source: prev?.source || 'manual',
                          }))
                        }
                        placeholder="自动解析或手动补充"
                        className="w-full px-3 py-1.5 text-sm rounded-lg border border-gray-200 dark:border-dark-600 bg-white dark:bg-dark-700 text-gray-900 dark:text-gray-100 placeholder-gray-400 focus:outline-none focus:border-primary-500"
                      />
                    </div>
                  </div>
                </div>

                {/* Footer */}
                <div className="px-5 py-3.5 bg-gray-50 dark:bg-dark-700/40 border-t border-gray-100 dark:border-dark-700 flex items-center justify-between">
                  <div>
                    {(draft || initialLocation) && (
                      <button
                        type="button"
                        onClick={handleClear}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-medium text-red-600 dark:text-red-400 hover:bg-red-50 dark:hover:bg-red-900/20 rounded-lg transition-colors cursor-pointer"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                        <span>清除位置</span>
                      </button>
                    )}
                  </div>
                  <div className="flex items-center gap-2">
                    <button
                      type="button"
                      onClick={onClose}
                      className="px-3.5 py-1.5 text-sm font-medium text-gray-600 dark:text-gray-300 hover:bg-gray-200/70 dark:hover:bg-dark-700 rounded-lg transition-colors cursor-pointer"
                    >
                      取消
                    </button>
                    <button
                      type="button"
                      onClick={handleConfirm}
                      disabled={!normalizeWebLocation(draft)}
                      className="px-4 py-1.5 text-sm font-medium text-white bg-primary-600 hover:bg-primary-700 rounded-lg transition-colors disabled:opacity-50 disabled:cursor-not-allowed cursor-pointer"
                    >
                      确定
                    </button>
                  </div>
                </div>
              </Dialog.Panel>
            </Transition.Child>
          </div>
        </div>
      </Dialog>
    </Transition>
  );
}
