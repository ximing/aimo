import type { MemoListItemDto } from '@aimo/dto';

export function moveSource(items: MemoListItemDto[], from: number, to: number): MemoListItemDto[] {
  if (from === to || from < 0 || to < 0 || from >= items.length || to >= items.length) return items;
  const result = [...items];
  result.splice(to, 0, ...result.splice(from, 1));
  return result;
}

// A source keeps its citation number when it moves in the outline.
export function sourceName(item: MemoListItemDto): string {
  return item.content.trim().split('\n')[0] || item.attachments?.[0]?.filename || '附件笔记';
}

export function documentWithSources(
  text: string,
  sources: MemoListItemDto[],
  origin: string
): string {
  const references = sources.map((item, i) => {
    const title = sourceName(item)
      .slice(0, 48)
      .replace(/[\r\n<>[\]\\]/g, ' ');
    const link = origin + '/home?memo=' + encodeURIComponent(item.memoId) + '&view=card';
    return '- [' + (i + 1) + '] [' + title + '](' + link + ')';
  });
  return text.trim() + '\n\n## 参考笔记\n\n' + references.join('\n');
}

export function remapReferences(text: string, numbers: number[]): string {
  return text.replace(/\[(\d+)\]/g, (source, n) => {
    const number = numbers[Number(n) - 1];
    return number ? '[' + number + ']' : source;
  });
}

export function exportMarkdown(content: string) {
  const file = new Blob([content], { type: 'text/markdown;charset=utf-8' });
  const url = URL.createObjectURL(file);
  const link = document.createElement('a');
  link.href = url;
  link.download =
    (content
      .split('\n')[0]
      .replace(/[\\/:*?"<>|#]/g, '')
      .trim()
      .slice(0, 42) || '组合写作') + '.md';
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}
