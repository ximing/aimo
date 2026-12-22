import {
  Listbox,
  ListboxButton,
  ListboxOption,
  ListboxOptions,
  Switch as HeadlessSwitch,
} from '@headlessui/react';
import { Check, ChevronDown, Minus, Plus } from 'lucide-react';
import { useState, type ComponentPropsWithRef } from 'react';

type Choice<T> = { value: T; label: string; disabled?: boolean };
type SelectProps<T> = {
  id?: string;
  label: string;
  options: readonly Choice<T>[];
  value: T;
  onChange: (next: T) => void;
  disabled?: boolean;
  className?: string;
  placeholder?: string;
};

export function Select<T extends string | number>({
  id,
  label,
  options,
  value,
  onChange,
  disabled,
  className = 'w-full',
  placeholder = '请选择',
}: SelectProps<T>) {
  const selected = options.find((item) => item.value === value);
  return (
    <Listbox value={value} onChange={onChange} disabled={disabled || !options.length}>
      <ListboxButton
        type="button"
        id={id}
        aria-label={label}
        className={`aimo-control flex min-w-0 items-center justify-between gap-2 text-left data-[open]:border-primary-500 ${className}`}
      >
        <span className={`truncate ${selected ? '' : 'text-gray-400'}`}>
          {selected?.label ?? placeholder}
        </span>
        <ChevronDown aria-hidden className="h-4 w-4 shrink-0 text-gray-400" />
      </ListboxButton>
      <ListboxOptions
        anchor={{ to: 'bottom start', gap: 5, padding: 8 }}
        modal={false}
        aria-label={label}
        className="aimo-popover max-h-64 w-[var(--button-width)] min-w-28 overflow-auto p-1 focus:outline-none"
      >
        {options.map((option) => (
          <ListboxOption
            key={option.value}
            value={option.value}
            disabled={option.disabled}
            className="group flex cursor-pointer select-none items-center justify-between gap-2 rounded-md px-2.5 py-2 text-sm data-[focus]:bg-gray-100 dark:data-[focus]:bg-dark-700 data-[selected]:font-medium data-[selected]:text-primary-600 dark:data-[selected]:text-primary-400 data-[disabled]:cursor-not-allowed data-[disabled]:opacity-50"
          >
            <span className="min-w-0 break-words">{option.label}</span>
            <Check
              aria-hidden
              className="h-4 w-4 shrink-0 invisible group-data-[selected]:visible"
            />
          </ListboxOption>
        ))}
      </ListboxOptions>
    </Listbox>
  );
}

export function Switch({
  label,
  checked,
  onChange,
  disabled,
  id,
}: {
  label: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
  disabled?: boolean;
  id?: string;
}) {
  return (
    <HeadlessSwitch
      id={id}
      aria-label={label}
      type="button"
      checked={checked}
      onChange={onChange}
      disabled={disabled}
      className="group inline-flex h-6 w-11 shrink-0 cursor-pointer items-center rounded-full bg-gray-300 p-1 transition-colors data-[checked]:bg-primary-600 focus-visible:ring-2 focus-visible:ring-primary-500 focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50 dark:bg-dark-600 dark:data-[checked]:bg-primary-500"
    >
      <span
        aria-hidden
        className="h-4 w-4 rounded-full bg-white shadow-sm transition-transform group-data-[checked]:translate-x-5"
      />
    </HeadlessSwitch>
  );
}

// Preserve native text editing, including composition, autocomplete and forwarded refs.
export function TextField({
  className = 'aimo-control w-full',
  ...props
}: ComponentPropsWithRef<'input'>) {
  return (
    <input
      {...props}
      className={`appearance-none placeholder:text-gray-400 disabled:cursor-not-allowed ${className}`}
    />
  );
}

export function FilePicker(props: Omit<ComponentPropsWithRef<'input'>, 'type'>) {
  return <input {...props} type="file" hidden />;
}

export function TextArea({
  className = 'aimo-control w-full',
  ...props
}: ComponentPropsWithRef<'textarea'>) {
  return (
    <textarea
      {...props}
      className={`appearance-none placeholder:text-gray-400 disabled:cursor-not-allowed ${className}`}
    />
  );
}

export function NumberField({
  label,
  value,
  min,
  max,
  onChange,
  disabled,
  id,
}: {
  label: string;
  value: number;
  min: number;
  max: number;
  onChange: (next: number) => void;
  disabled?: boolean;
  id?: string;
}) {
  const [draft, setDraft] = useState<string | null>(null);
  const update = (n: number) => {
    setDraft(null);
    const next = Math.max(min, Math.min(max, n));
    if (next !== value) onChange(next);
  };
  return (
    <div className="aimo-control inline-flex w-32 shrink-0 items-center p-1 focus-within:ring-2 focus-within:ring-primary-500">
      <button
        type="button"
        aria-label={`减少${label}`}
        className="aimo-icon-button"
        disabled={disabled || value <= min}
        onClick={() => update(value - 1)}
      >
        <Minus aria-hidden size={15} />
      </button>
      <TextField
        id={id}
        aria-label={label}
        role="spinbutton"
        aria-valuemin={min}
        aria-valuemax={max}
        aria-valuenow={value}
        inputMode="numeric"
        value={draft ?? value}
        disabled={disabled}
        className="w-0 flex-1 bg-transparent text-center outline-none disabled:opacity-50"
        onChange={(event) => {
          const text = event.target.value;
          if (!/^\d*$/.test(text)) return;
          setDraft(text);
          if (text && Number(text) >= min && Number(text) <= max) onChange(Number(text));
        }}
        onBlur={() => update(draft ? Number(draft) : value)}
        onKeyDown={(event) => {
          if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
            event.preventDefault();
            update(value + (event.key === 'ArrowUp' ? 1 : -1));
          } else if (event.key === 'Enter') {
            update(draft ? Number(draft) : value);
          }
        }}
      />
      <button
        type="button"
        aria-label={`增加${label}`}
        className="aimo-icon-button"
        disabled={disabled || value >= max}
        onClick={() => update(value + 1)}
      >
        <Plus aria-hidden size={15} />
      </button>
    </div>
  );
}

export function Slider({
  label,
  min,
  max,
  value,
  onChange,
}: {
  label: string;
  min: number;
  max: number;
  value: number;
  onChange: (value: number) => void;
}) {
  const fill = ((value - min) / (max - min)) * 100;
  return (
    <input
      type="range"
      className="aimo-slider"
      aria-label={label}
      min={min}
      max={max}
      value={value}
      style={{
        backgroundImage: `linear-gradient(to right, currentColor ${fill}%, transparent ${fill}%)`,
      }}
      onChange={(event) => onChange(event.target.valueAsNumber)}
    />
  );
}
