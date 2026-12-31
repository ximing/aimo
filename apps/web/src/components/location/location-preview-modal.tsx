import { Fragment, useEffect, useState } from 'react';
import { Dialog, Transition } from '@headlessui/react';
import { Copy, Check, ExternalLink, Layers, MapPin, X } from 'lucide-react';
import type { MemoLocationDto } from '@aimo/dto';
import copy from 'copy-to-clipboard';
import {
  buildExternalMapLinks,
  formatCoordinates,
  formatLocationLabel,
  formatLocationSubtitle,
  isInGcj02Region,
  toWgs84Point,
} from '../../utils/location';
import { LeafletMap, type MapTileMode } from './leaflet-map';

interface LocationPreviewModalProps {
  isOpen: boolean;
  location: MemoLocationDto | null | undefined;
  onClose: () => void;
}

export function LocationPreviewModal({ isOpen, location, onClose }: LocationPreviewModalProps) {
  const [copied, setCopied] = useState(false);
  const wgs = toWgs84Point(location);
  const [tileMode, setTileMode] = useState<MapTileMode>('amap');

  useEffect(() => {
    if (!isOpen) return;
    setCopied(false);
    if (wgs) {
      setTileMode(isInGcj02Region(wgs.latitude, wgs.longitude) ? 'amap' : 'osm');
    }
  }, [isOpen, wgs]);

  if (!location) return null;

  const title = formatLocationLabel(location);
  const subtitle = formatLocationSubtitle(location);
  const externalLinks = buildExternalMapLinks(location);
  const copyText = [location.name, location.address].filter(Boolean).join(' ') || title;

  const handleCopy = () => {
    if (copy(copyText)) {
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    }
  };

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
              <Dialog.Panel
                className="w-full max-w-lg transform overflow-hidden rounded-xl bg-white dark:bg-dark-800 shadow-2xl border border-gray-200 dark:border-dark-700 transition-all"
                onClick={(e) => e.stopPropagation()}
              >
                <div className="flex items-center justify-between px-5 py-3.5 border-b border-gray-100 dark:border-dark-700">
                  <div className="flex items-center gap-2 min-w-0">
                    <MapPin className="w-4 h-4 text-primary-600 dark:text-primary-400 shrink-0" />
                    <Dialog.Title className="text-base font-semibold text-gray-900 dark:text-white truncate">
                      {title || '位置信息'}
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

                <div className="p-5 space-y-4">
                  {wgs && (
                    <div className="relative">
                      <LeafletMap
                        latitude={wgs.latitude}
                        longitude={wgs.longitude}
                        tileMode={tileMode}
                        interactive={false}
                        className="h-60 w-full"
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
                    </div>
                  )}

                  <div className="space-y-1.5">
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <div className="text-sm font-semibold text-gray-900 dark:text-white">
                          {title}
                        </div>
                        {subtitle && (
                          <div className="text-xs text-gray-500 dark:text-gray-400 mt-0.5 break-words">
                            {subtitle}
                          </div>
                        )}
                      </div>
                      <button
                        type="button"
                        onClick={handleCopy}
                        className="inline-flex items-center gap-1 px-2.5 py-1 text-xs font-medium rounded-md border border-gray-200 dark:border-dark-600 text-gray-600 dark:text-gray-300 hover:bg-gray-50 dark:hover:bg-dark-700 shrink-0 cursor-pointer"
                      >
                        {copied ? (
                          <>
                            <Check className="w-3.5 h-3.5 text-primary-600" />
                            <span>已复制</span>
                          </>
                        ) : (
                          <>
                            <Copy className="w-3.5 h-3.5" />
                            <span>复制</span>
                          </>
                        )}
                      </button>
                    </div>

                    {wgs && (
                      <div className="text-xs font-mono text-gray-400 dark:text-gray-500">
                        {formatCoordinates(wgs.latitude, wgs.longitude)} (WGS84)
                      </div>
                    )}
                  </div>

                  {externalLinks.length > 0 && (
                    <div className="pt-2 border-t border-gray-100 dark:border-dark-700">
                      <div className="text-xs text-gray-500 dark:text-gray-400 mb-2">
                        在外部地图中打开
                      </div>
                      <div className="flex flex-wrap gap-2">
                        {externalLinks.map((link) => (
                          <a
                            key={link.id}
                            href={link.url}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="inline-flex items-center gap-1 px-3 py-1.5 text-xs font-medium rounded-lg bg-gray-100 dark:bg-dark-700 text-gray-700 dark:text-gray-200 hover:bg-primary-50 dark:hover:bg-primary-900/30 hover:text-primary-700 dark:hover:text-primary-300 transition-colors"
                          >
                            <span>{link.label}</span>
                            <ExternalLink className="w-3 h-3" />
                          </a>
                        ))}
                      </div>
                    </div>
                  )}
                </div>
              </Dialog.Panel>
            </Transition.Child>
          </div>
        </div>
      </Dialog>
    </Transition>
  );
}
