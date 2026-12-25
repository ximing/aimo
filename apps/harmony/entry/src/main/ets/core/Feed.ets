import { MemoFilter, Memo, MemoPage, Tag } from './Models'
import { midnight } from '../discover/Discovery'

export function currentTagNames(ids: string[], tags: Tag[]): string[] {
  return tags.filter((item: Tag) => ids.includes(item.tagId)).map((item: Tag) => item.name)
}

export function memoListPath(filter: MemoFilter, page: number, names: string[] = filter.tagNames): string {
  let path = '/memos?page=' + page + '&limit=20&sortBy=' + filter.sortBy + '&sortOrder=' + filter.sortOrder
  if (filter.categoryId) path += '&categoryId=' + encodeURIComponent(filter.categoryId)
  // The server resolves names, not IDs. A comma is legal within one tag.
  for (const name of names) {
    path += '&tags=' + encodeURIComponent(name)
  }
  if (filter.startDate) path += '&startDate=' + midnight(filter.startDate).getTime()
  if (filter.endDate) path += '&endDate=' + (midnight(filter.endDate, 1).getTime() - 1)
  return path
}

export function filterLabel(filter: MemoFilter): string {
  const labels: string[] = []
  if (filter.categoryId) labels.push(filter.categoryName || '无分类')
  if (filter.tagNames.length) labels.push('#' + filter.tagNames.join('  #'))
  if (filter.startDate || filter.endDate) labels.push((filter.startDate || '最早') + ' 至 ' + (filter.endDate || '今天'))
  if (filter.sortBy === 'updatedAt') labels.push('按编辑时间')
  if (filter.sortOrder === 'asc') labels.push('从旧到新')
  return labels.join(' · ')
}

export function appendPage(items: Memo[], page: MemoPage): Memo[] {
  const seen = new Set<string>(items.map((memo: Memo) => memo.memoId))
  const added: Memo[] = []
  page.items.forEach((memo: Memo) => {
    if (!seen.has(memo.memoId)) {
      seen.add(memo.memoId)
      added.push(memo)
    }
  })
  return items.concat(added)
}

export function canLoad(page: MemoPage, index: number): boolean {
  const pages = page.pagination?.totalPages ?? page.totalPages
  return page.items.length > 0 && (pages === undefined ? page.items.length === 20 : index < pages)
}

export function stamp(timestamp: number): string {
  const date = new Date(timestamp)
  return date.getFullYear() + '.' + pad(date.getMonth() + 1) + '.' + pad(date.getDate()) +
    '  ' + pad(date.getHours()) + ':' + pad(date.getMinutes())
}

function pad(n: number): string {
  return n.toString().padStart(2, '0')
}

export function briefSize(bytes: number): string {
  return bytes > 1048576 ? (bytes / 1048576).toFixed(1) + ' MB' : Math.ceil(bytes / 1024) + ' KB'
}
