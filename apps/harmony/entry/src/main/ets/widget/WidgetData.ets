import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { dayKey } from '../discover/Discovery'

const STORE = 'aimo_widget'
const KEY = 'daily'

export interface WidgetSection {
  count: string
  memoId: string
}

export interface DailySummary {
  owner: string
  day: string
  picks: WidgetSection
  history: WidgetSection
}

interface CardData {
  today: string
  picks: string
  pickId: string
  history: string
  historyId: string
}

export function emptySection(): WidgetSection {
  return { count: '—', memoId: '' }
}

export function emptySummary(): DailySummary {
  return { day: dayKey(), owner: '', picks: emptySection(), history: emptySection() }
}

function validSection(section: WidgetSection): boolean {
  return !!section && /^(—|0|[1-9][0-9]{0,2}|999\+)$/.test(section.count) &&
    typeof section.memoId === 'string' && /^[A-Za-z0-9_-]{0,191}$/.test(section.memoId)
}

// The extension never needs a bearer token. Only the foreground application
// writes this cache; the launcher gets the smaller allowlist in cardData().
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

export function cardData(summary: DailySummary): CardData {
  const data = summary.day === dayKey() ? summary : emptySummary()
  return {
    today: data.day.slice(5).replace('-', '/'),
    picks: data.picks.count,
    pickId: data.picks.memoId,
    history: data.history.count,
    historyId: data.history.memoId
  }
}
