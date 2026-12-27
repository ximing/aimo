export class ASize {
  static readonly hit: number = 44
  static readonly compactHit: number = 38
  static readonly icon: number = 20
  static readonly iconSm: number = 16
  static readonly button: number = 40
  static readonly buttonSm: number = 34
  static readonly field: number = 46
  static readonly header: number = 56
}

export class AType {
  static readonly hero: number = 28
  static readonly title: number = 20
  static readonly nav: number = 18
  static readonly section: number = 16
  static readonly body: number = 15.5
  static readonly label: number = 14
  static readonly control: number = 13
  static readonly caption: number = 12
  static readonly micro: number = 11
}

export class ASpace {
  static readonly xs: number = 4
  static readonly sm: number = 8
  static readonly md: number = 12
  static readonly lg: number = 16
  static readonly xl: number = 20
  static readonly xxl: number = 24
}

export class ARadius {
  static readonly xs: number = 6
  static readonly sm: number = 8
  static readonly md: number = 12
  static readonly lg: number = 16
  static readonly xl: number = 20
  static readonly pill: number = 999
}

function pad2(n: number): string {
  return n < 10 ? '0' + n : String(n)
}

export function relativeStamp(timestamp: number): string {
  if (!timestamp) return ''
  const date = new Date(timestamp)
  const now = new Date()
  const diffMs = now.getTime() - date.getTime()
  const diffMin = Math.floor(diffMs / 60000)

  const sameYear = date.getFullYear() === now.getFullYear()
  const sameDay = sameYear && date.getMonth() === now.getMonth() && date.getDate() === now.getDate()
  const hhmm = pad2(date.getHours()) + ':' + pad2(date.getMinutes())

  if (sameDay && diffMs >= -60000) {
    if (diffMin < 1) return '刚刚'
    if (diffMin < 60) return diffMin + ' 分钟前'
    return '今天 ' + hhmm
  }

  const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1)
  if (date.getFullYear() === yesterday.getFullYear() &&
    date.getMonth() === yesterday.getMonth() &&
    date.getDate() === yesterday.getDate()) {
    return '昨天 ' + hhmm
  }

  if (sameYear) {
    return (date.getMonth() + 1) + '月' + date.getDate() + '日 ' + hhmm
  }
  return date.getFullYear() + '年' + (date.getMonth() + 1) + '月' + date.getDate() + '日'
}

export function formatClock(ms: number): string {
  const totalSec = Math.max(0, Math.floor(ms / 1000))
  const min = Math.floor(totalSec / 60)
  const sec = totalSec % 60
  return pad2(min) + ':' + pad2(sec)
}

export function extractHost(url: string): string {
  const trimmed = url.trim()
  const match = /^https?:\/\/([^/?#]+)/i.exec(trimmed)
  return match ? match[1].replace(/^www\./i, '') : trimmed
}

export function fileBadge(mime: string, filename: string): string {
  const lower = (filename || '').toLowerCase()
  const type = (mime || '').toLowerCase()
  if (type.startsWith('video/') || lower.endsWith('.mp4') || lower.endsWith('.mov') ||
    lower.endsWith('.mkv') || lower.endsWith('.webm')) return 'VIDEO'
  if (type.includes('pdf') || lower.endsWith('.pdf')) return 'PDF'
  if (lower.endsWith('.doc') || lower.endsWith('.docx')) return 'DOC'
  if (lower.endsWith('.xls') || lower.endsWith('.xlsx') || lower.endsWith('.csv')) return 'XLS'
  if (lower.endsWith('.ppt') || lower.endsWith('.pptx')) return 'PPT'
  if (lower.endsWith('.md') || lower.endsWith('.txt')) return 'TXT'
  if (lower.endsWith('.zip') || lower.endsWith('.rar') || lower.endsWith('.7z')) return 'ZIP'
  return 'FILE'
}
