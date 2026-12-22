import { Popover, PopoverButton, PopoverPanel } from '@headlessui/react';
import { CalendarDays, ChevronLeft, ChevronRight } from 'lucide-react';
import { useState } from 'react';

const isoDay = (day: Date) =>
  [
    day.getFullYear(),
    String(day.getMonth() + 1).padStart(2, '0'),
    String(day.getDate()).padStart(2, '0'),
  ].join('-');

interface DateFieldProps {
  label: string;
  value: string;
  onChange: (day: string) => void;
  min?: string;
  max?: string;
  className?: string;
}

export function DateField({
  label,
  value,
  onChange,
  min,
  max,
  className = 'flex-1',
}: DateFieldProps) {
  const [month, setMonth] = useState(new Date());
  const today = isoDay(new Date());
  const year = month.getFullYear();
  const index = month.getMonth();
  const start = new Date(year, index, 1).getDay();
  const count = new Date(year, index + 1, 0).getDate();
  const outside = (date: string) => Boolean((min && date < min) || (max && date > max));
  return (
    <Popover className={`min-w-0 ${className}`}>
      <PopoverButton
        type="button"
        aria-label={label}
        onClick={() =>
          setMonth(new Date((value || min || (max && max < today ? max : today)) + 'T00:00:00'))
        }
        className="aimo-control flex w-full items-center gap-2 text-left"
      >
        <CalendarDays aria-hidden size={15} className="shrink-0 text-gray-400" />
        <span className="truncate">{value || label}</span>
      </PopoverButton>
      <PopoverPanel
        anchor={{ to: 'bottom start', gap: 5, padding: 8 }}
        className="aimo-popover w-72 p-3"
      >
        {({ close }) => {
          const choose = (day: string) => {
            onChange(day);
            close();
          };
          return (
            <>
              <div className="flex items-center justify-between pb-2">
                <button
                  className="aimo-icon-button"
                  aria-label="上个月"
                  type="button"
                  onClick={() => setMonth(new Date(year, index - 1, 1))}
                >
                  <ChevronLeft size={16} />
                </button>
                <span aria-live="polite" className="text-sm font-medium">
                  {year} 年 {index + 1} 月
                </span>
                <button
                  className="aimo-icon-button"
                  aria-label="下个月"
                  type="button"
                  onClick={() => setMonth(new Date(year, index + 1, 1))}
                >
                  <ChevronRight size={16} />
                </button>
              </div>
              <div className="grid grid-cols-7 gap-y-1 text-center text-sm">
                {'日一二三四五六'.split('').map((weekday) => (
                  <span key={weekday} className="py-1 text-xs text-gray-400">
                    {weekday}
                  </span>
                ))}
                {Array.from({ length: count }, (_, i) => {
                  const day = isoDay(new Date(year, index, i + 1));
                  return (
                    <button
                      type="button"
                      key={day}
                      aria-label={day}
                      aria-pressed={day === value}
                      style={i === 0 ? { gridColumnStart: start + 1 } : undefined}
                      disabled={outside(day)}
                      onClick={() => choose(day)}
                      className={`mx-auto h-8 w-8 rounded-lg focus-visible:ring-2 focus-visible:ring-primary-500 disabled:opacity-30 ${day === value ? 'bg-primary-600 text-white' : 'enabled:hover:bg-primary-50 dark:enabled:hover:bg-dark-700'} ${day === today ? 'font-semibold underline underline-offset-4' : ''}`}
                    >
                      {i + 1}
                    </button>
                  );
                })}
              </div>
              <div className="mt-2 flex justify-between border-t border-gray-100 pt-2 text-sm text-primary-600 dark:border-dark-700 dark:text-primary-400">
                <button type="button" onClick={() => choose('')}>
                  清除
                </button>
                <button
                  type="button"
                  disabled={outside(today)}
                  className="disabled:opacity-40"
                  onClick={() => choose(today)}
                >
                  今天
                </button>
              </div>
            </>
          );
        }}
      </PopoverPanel>
    </Popover>
  );
}
