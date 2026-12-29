import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ArrowDown, ArrowUp, Download, GripVertical, Lock, Quote, Sparkles, X } from 'lucide-react';
import type { MemoListItemDto } from '@aimo/dto';
import { composeMemos } from '../../../api/ai';
import { createMemo } from '../../../api/memo';
import {
  documentWithSources,
  exportMarkdown,
  moveSource,
  remapReferences,
  sourceName,
} from './composition';

interface ComposerProps {
  sources: MemoListItemDto[];
  onClose: () => void;
  onSaved: () => void;
}

const quiet =
  'inline-flex items-center justify-center gap-1.5 rounded-lg px-3 py-2 text-sm text-gray-700 hover:bg-gray-100 disabled:opacity-40 dark:text-gray-200 dark:hover:bg-dark-700';
const primary =
  'inline-flex items-center justify-center gap-1.5 rounded-lg bg-primary-700 px-4 py-2 text-sm font-medium text-white hover:bg-primary-800 disabled:opacity-45';
const icon =
  'rounded p-1.5 text-gray-500 hover:bg-gray-200 disabled:opacity-25 dark:text-gray-400 dark:hover:bg-dark-700';

export function Composer({ sources, onClose, onSaved }: ComposerProps) {
  const dialog = useRef<HTMLDialogElement>(null);
  const editor = useRef<HTMLTextAreaElement>(null);
  const request = useRef<AbortController | null>(null);
  const saving = useRef(false);
  const caret = useRef<number | null>(null);
  const [order, setOrder] = useState(sources);
  const [text, setText] = useState('');
  const [brief, setBrief] = useState('');
  const [suggestion, setSuggestion] = useState('');
  const [generating, setGenerating] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState('');
  const [confirmExit, setConfirmExit] = useState(false);
  const [drag, setDrag] = useState<number | null>(null);
  const [saveId] = useState(
    () =>
      globalThis.crypto.randomUUID?.() ??
      'write-' + Date.now() + '-' + Math.random().toString(36).slice(2)
  );
  const dirty = !!(text || brief || suggestion);
  const canGenerate = sources.filter((item) => item.content.trim()).length >= 2;
  const numberOf = (item: MemoListItemDto) =>
    sources.findIndex((source) => source.memoId === item.memoId) + 1;

  useEffect(() => {
    const node = dialog.current!;
    node.showModal();
    editor.current?.focus();
    return () => {
      request.current?.abort();
      node.close();
    };
  }, []);

  useEffect(() => {
    if (!dirty) return;
    const warn = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = true;
    };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [dirty]);

  function close() {
    if (saving.current) return;
    if (confirmExit) return setConfirmExit(false);
    if (dirty || generating) return setConfirmExit(true);
    onClose();
  }

  useLayoutEffect(() => {
    const input = editor.current;
    if (input && caret.current !== null) {
      input.focus();
      input.setSelectionRange(caret.current, caret.current);
      caret.current = null;
    }
  }, [text]);

  function insert(value: string, block = false) {
    const input = editor.current!;
    const before = text.slice(0, input.selectionEnd);
    const after = text.slice(input.selectionEnd);
    const next = before + (block && before ? '\n\n' : '') + value;
    setText(next + (block && after ? '\n\n' : '') + after);
    setError('');
    caret.current = next.length;
  }

  function joinNotes() {
    insert(
      order
        .map((item) => (item.content.trim() || sourceName(item)) + ' [' + numberOf(item) + ']')
        .join('\n\n'),
      true
    );
  }

  async function generate() {
    if (request.current || saving.current) return;
    const controller = new AbortController();
    request.current = controller;
    setError('');
    setGenerating(true);
    try {
      const response = await composeMemos(
        {
          sources: order.map(({ memoId, updatedAt }) => ({ memoId, updatedAt })),
          brief,
        },
        controller.signal
      );
      if (controller.signal.aborted) return;
      if (response.code !== 0 || !response.data?.draft) {
        setError(response.msg || response.message || '生成失败，请稍后重试');
        return;
      }
      setSuggestion(remapReferences(response.data.draft, order.map(numberOf)));
    } catch {
      if (!controller.signal.aborted)
        setError('暂时无法生成初稿，正文已保留。请检查网络或模型设置。');
    } finally {
      if (request.current === controller) {
        request.current = null;
        setGenerating(false);
      }
    }
  }

  const output = () => documentWithSources(text, sources, window.location.origin);

  async function save() {
    if (saving.current || generating || !text.trim()) return;
    saving.current = true;
    setPending(true);
    setError('');
    try {
      const response = await createMemo({
        clientRequestId: saveId,
        content: output(),
        type: 'text',
        isPublic: false,
        relationIds: sources.map((item) => item.memoId),
      });
      if (response.code === 0 && response.data?.memo?.memoId) {
        onSaved();
      } else {
        setError(
          response.code === 409
            ? '这份草稿可能已保存，请先核对笔记列表。'
            : '暂时无法保存，请确认来源笔记仍可访问。'
        );
      }
    } catch {
      setError('保存结果未确认。可以重试相同内容，或先导出 Markdown 保留草稿。');
    } finally {
      saving.current = false;
      setPending(false);
    }
  }

  return (
    <dialog
      ref={dialog}
      aria-labelledby="composer-heading"
      data-aimo-busy="true"
      onCancel={(e) => {
        e.preventDefault();
        close();
      }}
      className="fixed inset-0 m-auto h-[min(88dvh,850px)] max-h-[96dvh] w-[min(1120px,96vw)] max-w-[96vw] overflow-hidden rounded-2xl bg-white p-0 text-gray-900 shadow-2xl backdrop:bg-black/40 dark:bg-dark-900 dark:text-gray-100"
    >
      <div className="flex h-full flex-col">
        <header className="flex shrink-0 items-center justify-between gap-2 border-b border-gray-200 px-4 py-3 dark:border-dark-700 sm:px-6">
          <h2 id="composer-heading" className="text-base font-semibold sm:text-lg">
            组合写作
          </h2>
          <div className="flex items-center gap-1">
            <button
              className={quiet}
              disabled={!text.trim()}
              onClick={() => exportMarkdown(output())}
              title="导出 Markdown"
              aria-label="导出 Markdown"
            >
              <Download size={16} />
              <span className="hidden sm:inline">导出 Markdown</span>
            </button>
            <button
              className={primary}
              disabled={!text.trim() || pending || generating || !!suggestion}
              onClick={save}
            >
              <Lock size={15} />
              {pending ? '保存中…' : '保存为私密笔记'}
            </button>
            <button className={icon} aria-label="关闭写作" onClick={close} disabled={pending}>
              <X size={20} />
            </button>
          </div>
        </header>
        {confirmExit && (
          <div
            role="alert"
            className="flex flex-wrap items-center justify-end gap-2 bg-amber-50 p-2 text-sm text-amber-950 dark:bg-amber-950 dark:text-amber-100"
          >
            <span>退出将丢弃这次写作的草稿。</span>
            <button className={quiet} onClick={() => setConfirmExit(false)}>
              继续写作
            </button>
            <button className="rounded-lg bg-red-700 px-3 py-2 text-white" onClick={onClose}>
              丢弃退出
            </button>
          </div>
        )}
        <div className="flex min-h-0 flex-1 flex-col md:flex-row">
          <aside className="max-h-[26%] shrink-0 overflow-y-auto border-b border-gray-200 bg-gray-50 dark:border-dark-700 dark:bg-dark-950 md:max-h-none md:w-[32%] md:border-b-0 md:border-r">
            <div className="sticky top-0 z-10 flex items-center justify-between bg-gray-50 px-4 py-2 dark:bg-dark-950">
              <h3 className="text-sm font-semibold">素材 · {order.length}</h3>
              <button className={quiet} disabled={pending} onClick={joinNotes}>
                拼接原文
              </button>
            </div>
            <ol className="divide-y divide-gray-200 px-4 dark:divide-dark-700">
              {order.map((item, i) => {
                const ref = numberOf(item);
                return (
                  <li
                    key={item.memoId}
                    className={drag === i ? 'opacity-50' : ''}
                    onDragOver={(event) => {
                      if (drag !== null) event.preventDefault();
                    }}
                    onDrop={(event) => {
                      event.preventDefault();
                      if (drag !== null) setOrder(moveSource(order, drag, i));
                      setDrag(null);
                    }}
                  >
                    <div className="flex items-center gap-1 pt-3 text-xs text-gray-500 dark:text-gray-400">
                      <span
                        draggable={!generating && !pending}
                        title="拖动调整素材顺序"
                        onDragStart={(event) => {
                          setDrag(i);
                          event.dataTransfer.setData('text/plain', String(ref));
                        }}
                        onDragEnd={() => setDrag(null)}
                        className="cursor-grab p-1"
                      >
                        <GripVertical size={15} />
                      </span>
                      <span className="font-semibold text-primary-700 dark:text-primary-300">
                        [{ref}]
                      </span>
                      <span className="mr-auto">
                        {new Date(item.createdAt).toLocaleDateString('zh-CN')}
                      </span>
                      <button
                        className={icon}
                        aria-label={'上移素材 ' + ref}
                        disabled={i === 0 || generating || pending}
                        onClick={() => setOrder(moveSource(order, i, i - 1))}
                      >
                        <ArrowUp size={14} />
                      </button>
                      <button
                        className={icon}
                        aria-label={'下移素材 ' + ref}
                        disabled={i === order.length - 1 || generating || pending}
                        onClick={() => setOrder(moveSource(order, i, i + 1))}
                      >
                        <ArrowDown size={14} />
                      </button>
                      <button
                        className="inline-flex items-center gap-1 rounded px-1 py-1.5 font-medium text-primary-700 hover:bg-primary-100 dark:text-primary-300 dark:hover:bg-primary-950"
                        aria-label={'插入引用 ' + ref}
                        disabled={pending}
                        onClick={() => insert('[' + ref + ']')}
                      >
                        <Quote size={13} />
                        引用
                      </button>
                    </div>
                    <details className="group pb-4 pl-2 pt-1 text-sm leading-6">
                      <summary className="cursor-pointer list-none whitespace-pre-wrap break-words text-gray-700 group-open:text-primary-700 dark:text-gray-200 dark:group-open:text-primary-300">
                        <span className="line-clamp-3 group-open:line-clamp-none">
                          {item.content.trim() || sourceName(item)}
                        </span>
                      </summary>
                      <a
                        className="text-xs text-primary-700 underline dark:text-primary-300"
                        href={'/home?memo=' + encodeURIComponent(item.memoId) + '&view=card'}
                        target="_blank"
                        rel="noreferrer"
                      >
                        打开原笔记
                      </a>
                    </details>
                  </li>
                );
              })}
            </ol>
          </aside>
          <section
            aria-label="正文编辑"
            className="flex min-h-0 min-w-0 flex-1 flex-col px-4 py-3 md:px-8 md:py-5"
          >
            <div className="flex items-center gap-2">
              <input
                aria-label="写作要求"
                className="min-w-0 flex-1 rounded-lg border border-gray-200 bg-transparent px-3 py-2 text-sm focus:border-primary-600 focus:outline-none dark:border-dark-600"
                placeholder="写作要求，例如整理成项目周报"
                maxLength={500}
                value={brief}
                disabled={generating || pending}
                onChange={(e) => setBrief(e.target.value)}
              />
              {generating ? (
                <button className={quiet} onClick={() => request.current?.abort()}>
                  停止生成
                </button>
              ) : (
                <button
                  className={quiet + ' shrink-0'}
                  disabled={!canGenerate || pending || !!suggestion}
                  onClick={generate}
                >
                  <Sparkles size={16} />
                  AI 生成初稿
                </button>
              )}
            </div>
            <p className="mb-3 mt-2 text-xs leading-5 text-gray-500 dark:text-gray-400">
              {canGenerate
                ? '点击生成会将所选正文和写作要求发送给默认模型，不含附件。'
                : 'AI 生成至少需要两条含正文的笔记。可以手动写作。'}
            </p>
            {error && (
              <p role="alert" className="mb-2 text-sm text-red-700 dark:text-red-300">
                {error}
              </p>
            )}
            {suggestion && (
              <section
                aria-label="初稿预览"
                className="mb-2 flex max-h-[48%] min-h-0 flex-col rounded-xl bg-primary-50 p-3 dark:bg-primary-950"
              >
                <div className="flex items-center justify-between gap-2">
                  <h3 className="text-sm font-semibold">初稿预览</h3>
                  <div className="flex items-center gap-1">
                    <button className={quiet} onClick={() => setSuggestion('')}>
                      放弃
                    </button>
                    <button
                      className={primary}
                      onClick={() => {
                        insert(suggestion, true);
                        setSuggestion('');
                      }}
                    >
                      插入正文
                    </button>
                  </div>
                </div>
                <p className="mt-2 min-h-0 overflow-y-auto whitespace-pre-wrap break-words text-sm leading-6">
                  {suggestion}
                </p>
              </section>
            )}
            <textarea
              ref={editor}
              aria-label="写作正文"
              readOnly={pending}
              value={text}
              onChange={(e) => setText(e.target.value)}
              className="min-h-0 w-full flex-1 resize-none border-t border-gray-100 bg-transparent py-5 text-[16px] leading-8 placeholder:text-gray-400 focus:outline-none dark:border-dark-700"
              placeholder="在这里写作，或按素材顺序拼接原文…"
            />
            <div className="flex justify-between gap-2 border-t border-gray-100 pt-3 text-xs text-gray-500 dark:border-dark-700 dark:text-gray-400">
              <span>保存和导出时附上 {sources.length} 条参考笔记</span>
              <span>{text.trim().length} 字</span>
            </div>
          </section>
        </div>
      </div>
    </dialog>
  );
}
