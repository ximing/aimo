import { common } from '@kit.AbilityKit'
import { formBindingData, formProvider } from '@kit.FormKit'
import { api } from '../core/Api'
import { dayKey } from '../discover/Discovery'
import { DailySummary, WidgetSection, cardData, emptySummary, readSummary, saveSummary } from './WidgetData'

interface NoteReference {
  memoId: string
}

interface Recommendations {
  items: NoteReference[]
}

let generation: number = 0
let activeOwner: string = ''
let activeRefresh: Promise<void> | undefined
let publication: Promise<void> = Promise.resolve()

async function installedCards(): Promise<string[]> {
  try {
    const forms = await formProvider.getPublishedRunningFormInfos()
    return forms.filter(form => form.moduleName === 'entry' && form.formName === 'AimoDaily')
      .map(form => form.formId)
  } catch (_) {
    return []
  }
}

async function section(path: string, fallback: WidgetSection): Promise<WidgetSection> {
  try {
    const response = await api.get<Recommendations>(path)
    const ids = response.items.filter(item => item && typeof item.memoId === 'string' &&
      /^[A-Za-z0-9_-]{1,191}$/.test(item.memoId)).map(item => item.memoId)
    return { count: ids.length > 999 ? '999+' : String(ids.length), memoId: ids[0] || '' }
  } catch (_) {
    return fallback
  }
}

// Serialize only platform writes, never network requests. Logout can clear the
// launcher immediately even when one of the two insight requests is offline.
function publish(version: number, ids: string[], summary: DailySummary): Promise<void> {
  publication = publication.then(async () => {
    if (generation !== version) return
    const binding = formBindingData.createFormBindingData(cardData(summary))
    await Promise.all(ids.map(async (id: string) => {
      try {
        await formProvider.updateForm(id, binding)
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
    summary = emptySummary()
    saveSummary(context, summary)
  }
  const ids = await installedCards()
  if (generation !== version || !ids.length) return
  if (changed) await publish(version, ids, summary)
  if (generation !== version) return
  const results = await Promise.all([
    section('/insights/daily-recommendations', summary.picks),
    section('/insights/on-this-day', summary.history)
  ])
  if (generation !== version || summary.day !== dayKey()) return
  const next: DailySummary = { day: summary.day, owner: uid, picks: results[0], history: results[1] }
  saveSummary(context, next)
  await publish(version, ids, next)
}

export function refreshWidgets(context: common.UIAbilityContext, uid: string): Promise<void> {
  if (!uid) return clearWidgets(context)
  if (activeOwner === uid && activeRefresh) return activeRefresh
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
  const blank = emptySummary()
  saveSummary(context, blank)
  await publish(version, await installedCards(), blank)
}
