import { useEffect, useState } from 'react';
import { Link } from 'react-router';
import { AlertCircle, Loader2, Tag } from 'lucide-react';
import { Select } from '@/components/ui/controls';
import { toast } from '@/services/toast.service';
import { userModelApi } from '@/api/user-model';
import { getTagModelConfig, updateTagModelConfig } from '@/api/user-feature-config';

interface TagModel {
  id: string;
  name: string;
}

export function TagSettings() {
  const [attempt, setAttempt] = useState(0);
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading');
  const [models, setModels] = useState<TagModel[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    Promise.all([userModelApi.getModels(signal), getTagModelConfig(signal)])
      .then(([list, config]) => {
        if (signal.aborted) return;
        setModels(list.models.map(({ id, name }) => ({ id, name })));
        setSelected(config.userModelId);
        setState('ready');
      })
      .catch(() => {
        if (!signal.aborted) setState('error');
      });
    return () => controller.abort();
  }, [attempt]);

  const save = async (value: string) => {
    if (saving || (selected ?? '') === value) return;
    setSaving(true);
    try {
      const config = await updateTagModelConfig(value || null);
      setSelected(config.userModelId);
      toast.success('标签设置已保存');
    } catch {
      toast.error('未能保存标签设置，请重试');
    } finally {
      setSaving(false);
    }
  };

  const unavailable = selected && !models.some((model) => model.id === selected);
  return (
    <section className="mx-auto max-w-4xl p-6">
      <h2 className="mb-2 text-2xl font-bold text-gray-900 dark:text-white">标签设置</h2>
      <p className="mb-6 text-gray-600 dark:text-gray-400">选择为笔记生成标签时使用的大模型。</p>
      <div className="flex items-start gap-4 rounded-xl border border-gray-200 bg-white p-6 shadow-sm dark:border-dark-700 dark:bg-dark-800">
        <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-primary-100 text-primary-600 dark:bg-primary-900/30 dark:text-primary-400">
          <Tag size={22} aria-hidden />
        </span>
        <div className="min-w-0 flex-1">
          <h3 className="mb-3 font-semibold text-gray-900 dark:text-white">智能标签模型</h3>
          {state === 'loading' && (
            <p role="status" className="flex items-center gap-2 text-sm text-gray-500">
              <Loader2 size={16} className="animate-spin" />
              正在读取设置…
            </p>
          )}
          {state === 'error' && (
            <div
              role="alert"
              className="flex flex-wrap items-center gap-2 text-sm text-gray-600 dark:text-gray-300"
            >
              <AlertCircle size={16} className="text-amber-500" />
              暂时无法读取标签设置
              <button
                type="button"
                className="font-medium text-primary-600 dark:text-primary-400"
                onClick={() => {
                  setState('loading');
                  setAttempt((n) => n + 1);
                }}
              >
                重新加载
              </button>
            </div>
          )}
          {state === 'ready' && (
            <>
              <div className="flex items-center gap-3">
                <Select
                  label="智能标签模型"
                  className="w-full max-w-xs"
                  disabled={saving}
                  value={selected ?? ''}
                  onChange={save}
                  placeholder="原模型已不可用"
                  options={[
                    { value: '', label: '系统默认' },
                    ...models.map(({ id, name }) => ({ value: id, label: name })),
                  ]}
                />
                {saving && (
                  <Loader2 size={16} aria-label="正在保存" className="animate-spin text-gray-400" />
                )}
              </div>
              <p className="mt-3 text-sm text-gray-500 dark:text-gray-400">
                {unavailable
                  ? '原模型已不可用，请重新选择。'
                  : models.length
                    ? '更改后自动保存。'
                    : '当前使用系统默认模型。'}
                <Link
                  to="/settings/models"
                  className="ml-1 text-primary-600 hover:underline dark:text-primary-400"
                >
                  管理大模型
                </Link>
              </p>
            </>
          )}
        </div>
      </div>
    </section>
  );
}
