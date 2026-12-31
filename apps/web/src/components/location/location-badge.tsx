import { useState } from 'react';
import { ChevronRight, MapPin } from 'lucide-react';
import type { MemoLocationDto } from '@aimo/dto';
import {
  formatLocationLabel,
  formatLocationSubtitle,
  hasValidCoordinates,
} from '../../utils/location';
import { LocationPreviewModal } from './location-preview-modal';

interface LocationBadgeProps {
  location?: MemoLocationDto | null;
  variant?: 'pill' | 'card';
}

export function LocationBadge({ location, variant = 'pill' }: LocationBadgeProps) {
  const [previewOpen, setPreviewOpen] = useState(false);

  const label = formatLocationLabel(location);
  if (!label || !location) return null;

  const subtitle = formatLocationSubtitle(location);
  const hasCoords = hasValidCoordinates(location);

  if (variant === 'card') {
    return (
      <>
        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation();
            setPreviewOpen(true);
          }}
          className="w-full flex items-center gap-3 px-3.5 py-2.5 rounded-xl bg-gray-50 dark:bg-dark-900/70 border border-gray-200/80 dark:border-dark-700 hover:border-primary-300 dark:hover:border-primary-700 hover:bg-primary-50/40 dark:hover:bg-primary-950/20 transition-colors text-left cursor-pointer group"
          title="点击查看位置详情"
        >
          <div className="w-8 h-8 rounded-lg bg-primary-50 dark:bg-primary-900/30 flex items-center justify-center shrink-0">
            <MapPin className="w-4 h-4 text-primary-600 dark:text-primary-400" />
          </div>
          <div className="flex-1 min-w-0">
            <div className="text-sm font-medium text-gray-800 dark:text-gray-200 truncate">
              {label}
            </div>
            {subtitle && (
              <div className="text-xs text-gray-500 dark:text-gray-400 truncate mt-0.5">
                {subtitle}
              </div>
            )}
          </div>
          <ChevronRight className="w-4 h-4 text-gray-400 group-hover:text-primary-600 dark:group-hover:text-primary-400 shrink-0 transition-colors" />
        </button>

        <LocationPreviewModal
          isOpen={previewOpen}
          location={location}
          onClose={() => setPreviewOpen(false)}
        />
      </>
    );
  }

  return (
    <>
      <button
        type="button"
        onClick={(e) => {
          e.stopPropagation();
          setPreviewOpen(true);
        }}
        className="inline-flex items-center gap-1 px-2 py-0.5 bg-gray-100 dark:bg-dark-800 hover:bg-primary-50 dark:hover:bg-primary-900/30 text-gray-600 dark:text-gray-400 hover:text-primary-700 dark:hover:text-primary-300 text-xs rounded-full max-w-[190px] transition-colors cursor-pointer"
        title={
          (location.address || location.name || label) +
          (hasCoords ? ' · 点击查看地图' : ' · 点击查看详情')
        }
      >
        <MapPin className="w-3 h-3 shrink-0" />
        <span className="truncate">{label}</span>
      </button>

      <LocationPreviewModal
        isOpen={previewOpen}
        location={location}
        onClose={() => setPreviewOpen(false)}
      />
    </>
  );
}
