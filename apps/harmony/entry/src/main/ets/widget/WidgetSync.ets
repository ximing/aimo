import { common } from '@kit.AbilityKit'
import { formBindingData, formProvider } from '@kit.FormKit'
import { api } from '../core/Api'
import { dayKey } from '../discover/Discovery'
import { DailySummary, WidgetNote, WidgetSection, cardData, cleanSnippet, emptySummary, formatWidgetDate, readSummary, saveSummary } from './WidgetData'

interface NoteReference {
  memoId: string
  content?: string
  createdAt?: number
  year?: number
}

interface Recommendations {
  items: NoteReference[]
}

interface InstalledCard {
  formId: string
  dimension: number
}

let generation: number = 0
let activeOwner: string = ''
let activeRefresh: Promise<void> | undefined
let publication: Promise<void> = Promise.resolve()
let lastSyncedUid: string = ''
let lastSyncedDay: string = ''
let lastSyncedAt: number = 0

async function installedCards(): Promise<InstalledCard[]> {
  try {
    const forms = await formProvider.getPublishedRunningFormInfos()
    return forms.filter(form => form.moduleName === 'entry' && form.formName === 'AimoDaily')
      .map((form): InstalledCard => ({ formId: form.formId, dimension: form.dimension || 3 }))
  } catch (_) {
    return []
  }
}

async function section(path: string, isHistory: boolean, fallback: WidgetSection): Promise<WidgetSection> {
  try {
    const response = await api.get<Recommendations>(path)
    const valid = response.items.filter(item => item && typeof item.memoId === 'string' &&
      /^[A-Za-z0-9_-]{1,191}$/.test(item.memoId))
    const notes: WidgetNote[] = valid.slice(0, 4).map((item: NoteReference): WidgetNote => ({
      id: item.memoId,
      kind: isHistory ? 'history' : 'pick',
      badge: isHistory ? '往年今日' : '每日推荐',
      date: formatWidgetDate(item.createdAt, isHistory, item.year),
      text: cleanSnippet(item.content)
    }))
    return {
      count: valid.length > 999 ? '999+' : String(valid.length),
      memoId: valid[0]?.memoId || '',
      notes: notes
    }
  } catch (_) {
    return fallback
  }
}

// Serialize only platform writes, never network requests. Logout can clear the
// launcher immediately even when one of the two insight requests is offline.
function publish(version: number, cards: InstalledCard[], summary: DailySummary): Promise<void> {
  publication = publication.then(async () => {
    if (generation !== version) return
    await Promise.all(cards.map(async (card: InstalledCard) => {
      try {
        const binding = formBindingData.createFormBindingData(cardData(summary, card.dimension))
        await formProvider.updateForm(card.formId, binding)
      } catch (_) {
        // A card may have been removed after enumeration.
      }
    }))
  }).catch(() => {})
  return publication
}

async function sync(context: common.UIAbilityContext, uid: string, version: number): Promise<void> {
  let summary = readSummary(context)
  const changed = summary.owner !== uid
  if (changed) {
    lastSyncedUid = ''
    lastSyncedDay = ''
    lastSyncedAt = 0
    summary = emptySummary()
    saveSummary(context, summary)
  }
  const cards = await installedCards()
  if (generation !== version || !cards.length) return
  if (changed) await publish(version, cards, summary)
  if (generation !== version) return
  const results = await Promise.all([
    section('/insights/daily-recommendations', false, summary.picks),
    section('/insights/on-this-day', true, summary.history)
  ])
  if (generation !== version || summary.day !== dayKey()) return
  const next: DailySummary = { day: summary.day, owner: uid, picks: results[0], history: results[1] }
  saveSummary(context, next)
  await publish(version, cards, next)
  if (generation === version) {
    lastSyncedUid = uid
    lastSyncedDay = summary.day
    lastSyncedAt = Date.now()
  }
}

export function refreshWidgets(context: common.UIAbilityContext, uid: string, force: boolean = false): Promise<void> {
  if (!uid) return clearWidgets(context)
  if (uid !== lastSyncedUid) {
    lastSyncedUid = ''
    lastSyncedDay = ''
    lastSyncedAt = 0
  }
  if (!force) {
    if (activeOwner === uid && activeRefresh) return activeRefresh
    if (uid === lastSyncedUid && dayKey() === lastSyncedDay && Date.now() - lastSyncedAt < 60000) {
      return Promise.resolve()
    }
  }
  activeOwner = uid
  const version = ++generation
  activeRefresh = sync(context, uid, version).catch(() => {}).finally(() => {
    if (generation === version) activeRefresh = undefined
  })
  return activeRefresh
}

export async function clearWidgets(context: common.UIAbilityContext): Promise<void> {
  const version = ++generation
  activeRefresh = undefined
  activeOwner = ''
  lastSyncedUid = ''
  lastSyncedDay = ''
  lastSyncedAt = 0
  const blank = emptySummary()
  saveSummary(context, blank)
  await publish(version, await installedCards(), blank)
}
