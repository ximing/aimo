import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { dayKey } from '../discover/Discovery'

const STORE = 'aimo_widget'
const KEY = 'daily'
const DIMS_KEY = 'dims'
const MAX_NOTES = 4
const MAX_SNIPPET = 140

export interface WidgetNote {
  id: string
  kind: string
  badge: string
  date: string
  text: string
}

export interface WidgetSection {
  count: string
  memoId: string
  notes: WidgetNote[]
}

export interface DailySummary {
  owner: string
  day: string
  picks: WidgetSection
  history: WidgetSection
}

export interface CardData {
  today: string
  dim: number
  synced: boolean
  picks: string
  pickId: string
  history: string
  historyId: string
  pickNotes: WidgetNote[]
  historyNotes: WidgetNote[]
}

export function emptySection(): WidgetSection {
  return { count: '—', memoId: '', notes: [] }
}

export function emptySummary(): DailySummary {
  return { day: dayKey(), owner: '', picks: emptySection(), history: emptySection() }
}

export function cleanSnippet(content: string | undefined): string {
  if (typeof content !== 'string') return '附件笔记'
  const compact = content.replace(/\s+/g, ' ').trim()
  if (!compact) return '附件笔记'
  return compact.length > MAX_SNIPPET ? compact.slice(0, MAX_SNIPPET - 1) + '…' : compact
}

export function formatWidgetDate(createdAt: number | undefined, isHistory: boolean, year?: number): string {
  if (isHistory && typeof year === 'number' && year > 1900) {
    return year + '年'
  }
  if (typeof createdAt === 'number' && createdAt > 0) {
    const d = new Date(createdAt)
    if (!Number.isNaN(d.getTime())) {
      const m = String(d.getMonth() + 1).padStart(2, '0')
      const day = String(d.getDate()).padStart(2, '0')
      return isHistory ? d.getFullYear() + '年' : m + '/' + day
    }
  }
  return ''
}

function validNote(note: WidgetNote): boolean {
  return !!note &&
    typeof note.id === 'string' && /^[A-Za-z0-9_-]{1,191}$/.test(note.id) &&
    (note.kind === 'pick' || note.kind === 'history') &&
    typeof note.badge === 'string' &&
    typeof note.date === 'string' &&
    typeof note.text === 'string' && note.text.length <= MAX_SNIPPET + 2
}

function validSection(section: WidgetSection): boolean {
  return !!section && /^(—|0|[1-9][0-9]{0,2}|999\+)$/.test(section.count) &&
    typeof section.memoId === 'string' && /^[A-Za-z0-9_-]{0,191}$/.test(section.memoId) &&
    Array.isArray(section.notes) && section.notes.length <= MAX_NOTES &&
    section.notes.every((note: WidgetNote) => validNote(note))
}

export function readSummary(context: common.Context): DailySummary {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE })
    const json = prefs.getSync(KEY, '')
    if (typeof json === 'string' && json) {
      const data = JSON.parse(json) as DailySummary
      if (data.owner && data.day === dayKey() && validSection(data.picks) && validSection(data.history)) {
        return data
      }
    }
  } catch (_) {}
  return emptySummary()
}

export function saveSummary(context: common.Context, summary: DailySummary): void {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE })
    if (summary.owner) {
      prefs.putSync(KEY, JSON.stringify(summary))
    } else {
      prefs.deleteSync(KEY)
    }
    prefs.flushSync()
  } catch (_) {
    // A cache failure must not prevent updating or clearing live cards.
  }
}

export function rememberDimension(context: common.Context, formId: string, dim: number): void {
  if (!formId || !dim) return
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE })
    const raw = prefs.getSync(DIMS_KEY, '{}')
    const map: Record<string, number> = typeof raw === 'string' && raw ? JSON.parse(raw) as Record<string, number> : {}
    map[formId] = dim
    prefs.putSync(DIMS_KEY, JSON.stringify(map))
    prefs.flushSync()
  } catch (_) {}
}

export function forgetDimension(context: common.Context, formId: string): void {
  if (!formId) return
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE })
    const raw = prefs.getSync(DIMS_KEY, '{}')
    if (typeof raw === 'string' && raw) {
      const map = JSON.parse(raw) as Record<string, number>
      if (map[formId] !== undefined) {
        const next: Record<string, number> = {}
        for (const key of Object.keys(map)) {
          if (key !== formId) next[key] = map[key]
        }
        prefs.putSync(DIMS_KEY, JSON.stringify(next))
        prefs.flushSync()
      }
    }
  } catch (_) {}
}

export function readDimension(context: common.Context, formId: string): number {
  if (!formId) return 3
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE })
    const raw = prefs.getSync(DIMS_KEY, '{}')
    if (typeof raw === 'string' && raw) {
      const map = JSON.parse(raw) as Record<string, number>
      if (typeof map[formId] === 'number' && map[formId] >= 2) return map[formId]
    }
  } catch (_) {}
  return 3
}

export function cardData(summary: DailySummary, dim: number = 3): CardData {
  const data = summary.day === dayKey() ? summary : emptySummary()
  const synced = data.picks.count !== '—' || data.history.count !== '—'
  return {
    today: data.day.slice(5).replace('-', '/'),
    dim: dim >= 2 ? dim : 3,
    synced: synced,
    picks: data.picks.count,
    pickId: data.picks.memoId,
    history: data.history.count,
    historyId: data.history.memoId,
    pickNotes: data.picks.notes.slice(0, MAX_NOTES),
    historyNotes: data.history.notes.slice(0, MAX_NOTES)
  }
}
