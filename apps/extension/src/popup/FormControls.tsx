import { useEffect, useRef, useState, type CSSProperties, type ComponentPropsWithRef } from 'react';
import type { Category } from '../api/aimo.js';
import { useTheme } from './theme-context.js';
import { COLORS } from './colors.js';

function useFieldStyle(): CSSProperties {
  const theme = useTheme().isDarkMode ? 'dark' : 'light';
  return {
    width: '100%',
    minWidth: 0,
    padding: '10px 12px',
    appearance: 'none',
    fontFamily: 'inherit',
    fontSize: '14px',
    borderRadius: '8px',
    border: '1px solid ' + COLORS.border[theme],
    backgroundColor: COLORS.input[theme],
    color: COLORS.text[theme],
    outlineColor: COLORS.primary,
    outlineOffset: 1,
  };
}

export function TextField({
  invalid,
  ...props
}: ComponentPropsWithRef<'input'> & { invalid?: boolean }) {
  const style = useFieldStyle();
  return (
    <input
      {...props}
      aria-invalid={invalid}
      style={{ ...style, ...(invalid ? { borderColor: '#ef4444' } : {}), ...props.style }}
    />
  );
}

export function TextArea(props: ComponentPropsWithRef<'textarea'>) {
  const style = useFieldStyle();
  return (
    <textarea
      {...props}
      style={{
        ...style,
        minHeight: 80,
        padding: 8,
        fontSize: 13,
        lineHeight: 1.4,
        resize: 'vertical',
        ...props.style,
      }}
    />
  );
}

export function CategoryPicker({
  value,
  categories,
  onChange,
  disabled,
}: {
  value: string;
  categories: Category[];
  onChange: (id: string) => void;
  disabled: boolean;
}) {
  const style = useFieldStyle();
  const [expanded, setExpanded] = useState(false);
  const trigger = useRef<HTMLButtonElement>(null);
  const options = useRef<HTMLDivElement>(null);
  const items = [{ id: '', name: '不选择分类' }, ...categories];
  const selection = Math.max(
    0,
    items.findIndex((item) => item.id === value)
  );
  useEffect(() => {
    if (expanded)
      options.current?.querySelector<HTMLButtonElement>('[aria-selected=true]')?.focus();
  }, [expanded]);
  const close = () => {
    setExpanded(false);
    trigger.current?.focus();
  };
  return (
    <div
      style={{ position: 'relative' }}
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setExpanded(false);
      }}
    >
      <button
        ref={trigger}
        type="button"
        disabled={disabled}
        aria-label="默认分类"
        aria-haspopup="listbox"
        aria-expanded={expanded}
        aria-controls={expanded ? 'category-options' : undefined}
        style={{
          ...style,
          cursor: disabled ? 'not-allowed' : 'pointer',
          width: '100%',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: 8,
        }}
        onClick={() => setExpanded(!expanded)}
        onKeyDown={(event) => {
          if (['ArrowUp', 'ArrowDown'].includes(event.key)) {
            event.preventDefault();
            setExpanded(true);
          }
        }}
      >
        <span style={{ whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
          {items[selection].name}
        </span>
        <svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16" fill="none">
          <path d="m4 6 4 4 4-4" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" />
        </svg>
      </button>
      {expanded && (
        <div
          ref={options}
          id="category-options"
          aria-label="默认分类"
          role="listbox"
          style={{
            ...style,
            padding: 4,
            position: 'absolute',
            zIndex: 5,
            left: 0,
            right: 0,
            top: 'calc(100% + 4px)',
            maxHeight: 148,
            overflowY: 'auto',
            boxShadow: '0 6px 16px #0002',
          }}
        >
          {items.map((item, i) => (
            <button
              key={item.id}
              type="button"
              role="option"
              aria-selected={i === selection}
              tabIndex={-1}
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                textAlign: 'left',
                overflowWrap: 'anywhere',
                width: '100%',
                background: i === selection ? '#22c55e18' : 'transparent',
                padding: '8px 10px',
                color: 'inherit',
                border: 'none',
                borderRadius: 6,
                cursor: 'pointer',
              }}
              onKeyDown={(event) => {
                if (event.key === 'Escape') {
                  event.stopPropagation();
                  close();
                  return;
                }
                const move: Record<string, number> = {
                  ArrowUp: i - 1,
                  ArrowDown: i + 1,
                  Home: 0,
                  End: items.length - 1,
                };
                const next = move[event.key];
                if (next === undefined) return;
                event.preventDefault();
                const target = options.current?.children[(next + items.length) % items.length] as
                  | HTMLElement
                  | undefined;
                target?.focus();
              }}
              onClick={() => {
                onChange(item.id);
                close();
              }}
            >
              {item.name}
              {i === selection && (
                <span aria-hidden="true" style={{ color: COLORS.primary }}>
                  ✓
                </span>
              )}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
