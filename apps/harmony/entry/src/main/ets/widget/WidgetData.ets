import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { dayKey } from '../discover/Discovery'

// Never reopen the legacy XML file from either process. GSKV persists each write.
const STORE = 'aimo_widget_gskv'
const KEY = 'daily'
const EPOCH_KEY = 'epoch'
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
  dueCount?: number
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
  due: string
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

function validDay(day: string): boolean {
  return typeof day === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(day)
}

function openStore(context: common.Context): preferences.Preferences | undefined {
  try {
    if (preferences.isStorageTypeSupported(preferences.StorageType.GSKV)) {
      return preferences.getPreferencesSync(context, { name: STORE, storageType: preferences.StorageType.GSKV })
    }
  } catch (_) {}
  // A separate process could still be writing. Never fall back to XML.
  return undefined
}

interface SummaryRecord {
  revision: string
  epoch: string
  summary: DailySummary
}

// Only the application rotates this non-secret marker. Never put credentials
// in preferences. A new extension can start before the first application run.
export function widgetEpoch(context: common.Context): string {
  try {
    const value = openStore(context)?.getSync(EPOCH_KEY, 'initial')
    if (typeof value === 'string') return value
  } catch (_) {}
  return ''
}

export function rotateWidgetEpoch(context: common.Context): void {
  try {
    openStore(context)?.putSync(EPOCH_KEY, util.generateRandomUUID())
  } catch (_) {}
}

export function isUsableSummary(summary: DailySummary): boolean {
  return !!summary.owner && validDay(summary.day) &&
    (summary.picks.count !== '—' || summary.history.count !== '—')
}

export function isTodaySummary(summary: DailySummary): boolean {
  return isUsableSummary(summary) && summary.day === dayKey()
}

export function readSummary(context: common.Context): DailySummary {
  try {
    const json = openStore(context)?.getSync(KEY, '')
    if (typeof json === 'string' && json) {
      const record = JSON.parse(json) as SummaryRecord
      const data = record.summary
      if (record.epoch && record.epoch === widgetEpoch(context) && typeof data?.owner === 'string' &&
        data.owner && validDay(data.day) && validSection(data.picks) && validSection(data.history)) {
        return data
      }
    }
  } catch (_) {}
  return emptySummary()
}

export function summaryRevision(context: common.Context): string {
  try {
    const json = openStore(context)?.getSync(KEY, '')
    if (typeof json === 'string' && json) return (JSON.parse(json) as SummaryRecord).revision || ''
  } catch (_) {}
  return ''
}

export function saveSummary(context: common.Context, summary: DailySummary, epoch: string): void {
  try {
    const prefs = openStore(context)
    if (!prefs) return
    if (summary.owner) {
      if (!epoch || epoch !== widgetEpoch(context)) return
      const record: SummaryRecord = { epoch: epoch, revision: util.generateRandomUUID(), summary: summary }
      prefs.putSync(KEY, JSON.stringify(record))
    } else {
      prefs.deleteSync(KEY)
    }
  } catch (_) {
    // Cache failures must not prevent clearing the desktop.
  }
}

// One key per instance avoids lost updates from a read/modify/write of a map.
export function rememberDimension(context: common.Context, formId: string, dim: number): void {
  if (!formId || !dim) return
  try {
    const store = openStore(context)
    const key = 'dim.' + formId
    if (store && store.getSync(key, 0) !== dim) store.putSync(key, dim)
  } catch (_) {}
}

export function forgetDimension(context: common.Context, formId: string): void {
  if (!formId) return
  try { openStore(context)?.deleteSync('dim.' + formId) } catch (_) {}
}

export function readDimension(context: common.Context, formId: string): number {
  if (!formId) return 0
  try {
    const value = openStore(context)?.getSync('dim.' + formId, 0)
    if (typeof value === 'number' && value >= 2) return value
  } catch (_) {}
  return 0
}

// The launcher can be temporarily unable to enumerate cards during logout.
// Retain per-instance IDs only until onRemoveForm, and use them for redaction.
export function rememberedFormIds(context: common.Context): string[] {
  try {
    const entries = openStore(context)?.getAllSync()
    if (entries) {
      return Object.keys(entries).filter((key: string) => key.startsWith('dim.') && key.length > 4)
        .map((key: string) => key.slice(4))
    }
  } catch (_) {}
  return []
}

export function cardData(summary: DailySummary, dim: number = 3): CardData {
  const usable = isUsableSummary(summary)
  const data = usable ? summary : emptySummary()
  const displayDay = usable && validDay(data.day) ? data.day : dayKey()
  return {
    due: data.history.dueCount && Number.isSafeInteger(data.history.dueCount) &&
      data.history.dueCount > 0 && displayDay === dayKey() ?
      (data.history.dueCount > 99 ? '99+' : String(data.history.dueCount)) : '',
    today: displayDay.slice(5).replace('-', '/'),
    dim: dim >= 2 ? dim : 3,
    synced: usable,
    picks: data.picks.count,
    pickId: data.picks.memoId,
    history: data.history.count,
    historyId: data.history.memoId,
    pickNotes: data.picks.notes.slice(0, MAX_NOTES),
    historyNotes: data.history.notes.slice(0, MAX_NOTES)
  }
}
