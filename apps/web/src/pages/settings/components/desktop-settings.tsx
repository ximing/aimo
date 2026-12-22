import { useOutletContext } from 'react-router';
import { Monitor, SquarePen, History, Loader2 } from 'lucide-react';
import { Switch } from '@/components/ui/controls';
import type { DesktopCard } from '../use-desktop-card';

export function DesktopSettings() {
  const { state, text, saving, change, read } = useOutletContext<DesktopCard>();
  const ready = state === 'enabled' || state === 'disabled';
  return (
    <section className="mx-auto max-w-4xl p-6">
      <h2 className="mb-2 text-2xl font-bold text-gray-900 dark:text-white">桌面小组件</h2>
      <p className="mb-6 text-gray-600 dark:text-gray-400">
        在 Mac 桌面回顾旧笔记，随手记录新想法。
      </p>
      <div className="overflow-hidden rounded-xl border border-gray-200 bg-white shadow-sm dark:border-dark-700 dark:bg-dark-800">
        <div className="flex flex-wrap items-center gap-4 p-6">
          <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-primary-100 text-primary-600 dark:bg-primary-900/30 dark:text-primary-400">
            <Monitor size={22} aria-hidden />
          </span>
          <div className="min-w-[11rem] flex-1">
            <h3 className="font-semibold text-gray-900 dark:text-white">在桌面显示小组件</h3>
            <p className="mt-1 text-sm text-gray-500 dark:text-gray-400">
              {state === 'unavailable'
                ? '请在 AIMO 0.9.13 或更新版 Mac 客户端中设置。'
                : '仅对这台 Mac 生效，下次启动时沿用。'}
            </p>
          </div>
          <div className="flex items-center gap-3">
            <span role="status" className="text-sm text-gray-500 dark:text-gray-400">
              {text}
            </span>
            {saving && <Loader2 className="h-4 w-4 animate-spin text-primary-500" />}
            {state === 'error' && (
              <button
                className="text-sm text-primary-600 dark:text-primary-400"
                type="button"
                onClick={read}
              >
                重新读取
              </button>
            )}
            {ready && (
              <Switch
                label="在桌面显示小组件"
                checked={state === 'enabled'}
                onChange={change}
                disabled={saving}
              />
            )}
          </div>
        </div>
        <div className="space-y-4 border-t border-gray-100 px-6 py-5 text-sm text-gray-600 dark:border-dark-700 dark:text-gray-300">
          <div className="flex items-start gap-3">
            <History aria-hidden size={17} className="mt-0.5 shrink-0 text-gray-400" />
            <span>查看今日推荐和历史上的今天，点正文打开原文。</span>
          </div>
          <div className="flex items-start gap-3">
            <SquarePen aria-hidden size={17} className="mt-0.5 shrink-0 text-gray-400" />
            <span>快速记录默认仅自己可见。按 ⌘ Return 保存，按 Esc 保留草稿。</span>
          </div>
        </div>
      </div>
      <p className="mt-4 text-sm leading-6 text-gray-500 dark:text-gray-400">
        关闭主窗口后小组件仍会显示。可在 AIMO 的「窗口」菜单中按 ⌥⌘W 切换显示，按 ⌘Q 退出应用。
      </p>
    </section>
  );
}
