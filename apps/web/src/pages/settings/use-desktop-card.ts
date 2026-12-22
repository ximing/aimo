import { useCallback, useEffect, useRef, useState } from 'react';
import { toast } from '@/services/toast.service';

type Command = 'status' | 'enable' | 'disable';
type CardWindow = Window & {
  webkit?: {
    messageHandlers?: {
      aimoDesktopCard?: { postMessage: (command: Command) => Promise<boolean> };
    };
  };
};

const statusText = {
  loading: '读取中',
  enabled: '已开启',
  disabled: '已关闭',
  unavailable: '仅限 Mac 客户端',
  error: '读取失败',
};

export function useDesktopCard() {
  const [state, setState] = useState<keyof typeof statusText>('loading');
  const [saving, setSaving] = useState(false);
  const revision = useRef(0);
  const read = useCallback(async () => {
    const handler = (window as CardWindow).webkit?.messageHandlers?.aimoDesktopCard;
    const request = ++revision.current;
    if (!handler) {
      setState('unavailable');
      return;
    }
    try {
      const enabled = await handler.postMessage('status');
      if (request !== revision.current) return;
      setState(typeof enabled !== 'boolean' ? 'error' : enabled ? 'enabled' : 'disabled');
    } catch {
      if (request === revision.current) setState('error');
    }
  }, []);

  useEffect(() => {
    void read();
    window.addEventListener('aimo:desktop-card-changed', read);
    window.addEventListener('focus', read);
    return () => {
      revision.current++;
      window.removeEventListener('aimo:desktop-card-changed', read);
      window.removeEventListener('focus', read);
    };
  }, [read]);

  const change = async (enabled: boolean) => {
    const handler = (window as CardWindow).webkit?.messageHandlers?.aimoDesktopCard;
    if (!handler || saving) return;
    setSaving(true);
    try {
      const actual = await handler.postMessage(enabled ? 'enable' : 'disable');
      if (actual !== enabled) toast.error('请先确认速记草稿已保存，再试一次');
    } catch {
      toast.error('切换桌面小组件失败，请重试');
    } finally {
      await read();
      setSaving(false);
    }
  };
  return { state, text: statusText[state], saving, change, read };
}

export type DesktopCard = ReturnType<typeof useDesktopCard>;
