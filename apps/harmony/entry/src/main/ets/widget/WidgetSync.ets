import { common } from '@kit.AbilityKit'
import { formBindingData, formProvider } from '@kit.FormKit'
import { rcp } from '@kit.RemoteCommunicationKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { StoredSessionResult, isSessionSignedOut, readStoredSession, readStoredSessionSync } from '../core/Api'
import { memCache } from '../core/Cache'
import { featuredNotes } from '../discover/Featured'
import { BASE_URL, decode } from '../core/Protocol'
import { dayKey } from '../discover/Discovery'
import {
  DailySummary,
  WidgetNote,
  WidgetSection,
  cardData,
  cleanSnippet,
  emptySection,
  emptySummary,
  formatWidgetDate,
  isTodaySummary,
  isUsableSummary,
  readDimension,
  readSummary,
  rememberedFormIds,
  rememberDimension,
  summaryRevision,
  rotateWidgetEpoch,
  saveSummary,
  widgetEpoch
} from './WidgetData'

interface NoteReference {
  memoId: string
  content?: string
  createdAt?: number
  year?: number
}

interface Recommendations {
  dueCount?: number
  items: NoteReference[]
}

interface UserIdentity {
  uid?: string
}

interface InstalledCard {
  formId: string
  dimension: number
}

interface SectionResult {
  ok: boolean
  expired: boolean
  section: WidgetSection
}

let generation: number = 0
let activeOwner: string = ''
let activeDay: string = ''
let activeRefresh: Promise<void> | undefined
let publication: Promise<void> = Promise.resolve()
let lastSyncedUid: string = ''
let lastSyncedDay: string = ''
let lastSyncedAt: number = 0

interface ExtensionBatch {
  day: string
  epoch: string
  auth: StoredSessionResult
  revision: string
  requested: Map<string, number>
  job: Promise<void>
}

let activeExtension: ExtensionBatch | undefined
let lastExtEpoch: string = ''
let lastExtUid: string = ''
let lastExtDay: string = ''
let lastExtAt: number = 0

function resetExtensionSync(): void {
  lastExtEpoch = ''
  lastExtUid = ''
  lastExtDay = ''
  lastExtAt = 0
}

function toSection(response: Recommendations, isHistory: boolean): WidgetSection {
  const items = Array.isArray(response?.items) ? response.items : []
  const valid = items.filter(item => item && typeof item.memoId === 'string' &&
    /^[A-Za-z0-9_-]{1,191}$/.test(item.memoId))
  const notes: WidgetNote[] = valid.slice(0, 4).map((item: NoteReference): WidgetNote => ({
    id: item.memoId,
    kind: isHistory ? 'history' : 'pick',
    badge: isHistory ? '往年今日' : '每日推荐',
    date: formatWidgetDate(item.createdAt, isHistory, item.year),
    text: cleanSnippet(item.content)
  }))
  return {
    dueCount: isHistory ? response.dueCount : undefined,
    count: valid.length > 999 ? '999+' : String(valid.length),
    memoId: valid[0]?.memoId || '',
    notes: notes
  }
}

async function installedCards(context: common.Context): Promise<InstalledCard[]> {
  try {
    const forms = await formProvider.getPublishedRunningFormInfos()
    const cards: InstalledCard[] = []
    for (const form of forms) {
      if (!form.formId || form.moduleName !== 'entry' || form.formName !== 'AimoDaily') continue
      // Cards already on the launcher at upgrade do not receive another onAddForm.
      const dim = form.dimension || readDimension(context, form.formId) || 3
      rememberDimension(context, form.formId, dim)
      cards.push({ formId: form.formId, dimension: dim })
    }
    return cards
  } catch (_) {
    return []
  }
}

async function section(isHistory: boolean, fallback: WidgetSection, force: boolean): Promise<SectionResult> {
  try {
    const response: Recommendations = { items: await featuredNotes(isHistory, force) }
    if (isHistory) response.dueCount = memCache.get<number>('highlights.due.' + dayKey())
    return { ok: true, expired: false, section: toSection(response, isHistory) }
  } catch (_) {
    return { ok: false, expired: false, section: fallback }
  }
}

async function extensionGet<T>(session: rcp.Session, token: string, path: string, onExpired: () => void): Promise<T> {
  const headers: rcp.RequestHeaders = {
    'accept': 'application/json',
    'authorization': 'Bearer ' + token
  }
  const request = new rcp.Request(BASE_URL + path, 'GET', headers)
  request.configuration = {
    transfer: { autoRedirect: false, timeout: { connectMs: 4000, transferMs: 6000 } }
  }
  let response: rcp.Response
  try {
    response = await session.fetch(request)
  } catch (_) {
    throw new Error('卡片数据暂不可用')
  }
  return decode<T>(response.statusCode, response.toString() || '', onExpired)
}

async function extensionSection(
  session: rcp.Session,
  token: string,
  path: string,
  isHistory: boolean,
  fallback: WidgetSection
): Promise<SectionResult> {
  let expired = false
  try {
    const response = await extensionGet<Recommendations>(session, token, path, () => { expired = true })
    return { ok: true, expired: false, section: toSection(response, isHistory) }
  } catch (_) {
    return { ok: false, expired: expired, section: fallback }
  }
}

// Serialize only the short cache + launcher commit. A process-local promise
// cannot order FormExtensionAbility against UIAbility. Use a stable lock file
// shared by both; the OS releases the descriptor if the extension is killed.
async function withPublicationLock(context: common.Context, action: (locked: boolean) => Promise<void>): Promise<void> {
  let file: fs.File | undefined
  let locked = false
  try {
    file = await fs.open(context.filesDir + '/aimo-widget.lock', fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE)
    await file.lock(true)
    locked = true
  } catch (_) {}
  try {
    await action(locked)
  } finally {
    if (file) {
      if (locked) {
        try { file.unlock() } catch (_) {}
      }
      try { await fs.close(file) } catch (_) {}
    }
  }
}

function publish(context: common.Context, cards: InstalledCard[], summary: DailySummary, epoch: string | undefined,
  current: () => boolean, persist: boolean = true): Promise<boolean> {
  let committed = false
  publication = publication.then(() => withPublicationLock(context, async (locked: boolean) => {
    if (!current() || (epoch !== undefined && epoch !== widgetEpoch(context))) return
    // On a lock failure allow clearing only. Never race another process with a preview.
    if (!locked && summary.owner) return
    if (persist) saveSummary(context, summary, epoch || '')
    const targets = cards.slice()
    if (!summary.owner) {
      for (const id of rememberedFormIds(context)) {
        if (!targets.some((card: InstalledCard) => card.formId === id)) {
          targets.push({ formId: id, dimension: readDimension(context, id) })
        }
      }
    }
    await Promise.all(targets.map(async (card: InstalledCard) => {
      try {
        const binding = formBindingData.createFormBindingData(cardData(summary, card.dimension))
        await formProvider.updateForm(card.formId, binding)
      } catch (_) {
        // A card may have been removed after enumeration.
      }
    }))
    committed = true
  })).catch(() => {})
  return publication.then(() => committed)
}

async function sync(context: common.UIAbilityContext, uid: string, version: number, force: boolean): Promise<void> {
  const today = dayKey()
  const epoch = widgetEpoch(context)
  const session = memCache.epoch()
  const current = (): boolean => generation === version && session === memCache.epoch() &&
    dayKey() === today && !isSessionSignedOut(context.filesDir)
  let summary = readSummary(context)
  const changed = summary.owner !== uid
  if (changed) summary = emptySummary()
  const cards = await installedCards(context)
  if (!current()) return
  if (changed && cards.length) await publish(context, cards, summary, epoch, current)
  if (!current()) return
  if (!cards.length && isTodaySummary(summary)) return
  const sameDay = summary.day === today
  const results = await Promise.all([
    section(false, sameDay ? summary.picks : emptySection(), force),
    section(true, sameDay ? summary.history : emptySection(), force)
  ])
  if (!current()) return
  if (!results[0].ok && !results[1].ok) {
    if (cards.length && isUsableSummary(summary)) {
      await publish(context, cards, summary, epoch, current, false)
    }
    return
  }
  const next: DailySummary = { day: today, owner: uid, picks: results[0].section, history: results[1].section }
  const committed = await publish(context, cards, next, epoch, current)
  if (committed && current() && results[0].ok && results[1].ok) {
    lastSyncedUid = uid
    lastSyncedDay = today
    lastSyncedAt = Date.now()
  }
}

function sameAuth(left: StoredSessionResult, right: StoredSessionResult): boolean {
  return left.state === right.state && left.session?.token === right.session?.token &&
    left.session?.uid === right.session?.uid
}

async function publishExtension(context: common.Context, batch: ExtensionBatch, summary: DailySummary,
  persist: boolean = true, finalUpdate: boolean = true): Promise<boolean> {
  const cards = await installedCards(context)
  // Include all coalesced callback IDs even if the launcher hasn't listed a
  // newly added card yet. Stop accepting new targets once this snapshot is taken.
  if (finalUpdate && activeExtension === batch) activeExtension = undefined
  const targets = new Map<string, number>()
  for (const card of cards) targets.set(card.formId, card.dimension)
  batch.requested.forEach((dim: number, id: string) => {
    if (dim >= 2 || !targets.has(id)) targets.set(id, dim >= 2 ? dim : 3)
  })
  const unique: InstalledCard[] = []
  targets.forEach((dim: number, id: string) => {
    rememberDimension(context, id, dim)
    unique.push({ formId: id, dimension: dim })
  })
  const current = (): boolean => {
    if (batch.day !== dayKey()) return false
    // A newer app publication wins over this older response or offline fallback.
    if ((summary.owner || !persist) && batch.revision !== summaryRevision(context)) return false
    // Re-read after enumeration AND lock acquisition. Old success, fallback and
    // HTTP 401 responses have no authority over a different login.
    const auth = readStoredSessionSync(context.filesDir)
    return sameAuth(batch.auth, auth) && (!summary.owner || !auth.session?.uid || auth.session.uid === summary.owner)
  }
  return publish(context, unique, summary, batch.epoch, current, persist)
}

async function refreshExtension(context: common.Context, batch: ExtensionBatch): Promise<void> {
  const auth = batch.auth
  if (auth.state !== 'authenticated' || !auth.session) {
    // When the credential store is temporarily unavailable, preserve the cache
    // for a later verified session but do not display unverified data.
    resetExtensionSync()
    await publishExtension(context, batch, emptySummary(), auth.state === 'signed_out')
    return
  }
  if (!batch.epoch) return
  let uid = auth.session.uid
  const token = auth.session.token
  const today = batch.day
  let summary = readSummary(context)
  if (summary.owner && summary.owner !== uid) {
    // Remove old links before a slow request. A legacy token without a verified
    // UID may reuse the cache only after the profile lookup confirms ownership.
    summary = emptySummary()
    if (!await publishExtension(context, batch, summary, !!uid, false)) return
    if (uid) batch.revision = ''
  }

  if (uid && uid === lastExtUid && batch.epoch === lastExtEpoch && today === lastExtDay &&
    Date.now() - lastExtAt < 10000 && isTodaySummary(summary)) {
    await publishExtension(context, batch, summary, false)
    return
  }

  let session: rcp.Session | undefined
  try {
    session = rcp.createSession()
  } catch (_) {
    await publishExtension(context, batch, summary, false)
    return
  }

  try {
    if (!uid) {
      let expired = false
      try {
        const profile = await extensionGet<UserIdentity>(session, token, '/user/info', () => { expired = true })
        uid = profile?.uid || ''
      } catch (_) {}
      if (!uid) {
        await publishExtension(context, batch, emptySummary(), expired)
        return
      }
      if (batch.epoch !== widgetEpoch(context) || today !== dayKey() ||
        !sameAuth(auth, readStoredSessionSync(context.filesDir))) return
      const cached = readSummary(context)
      if (cached.owner === uid) summary = cached
    }
    const sameDay = summary.day === today
    const results = await Promise.all([
      extensionSection(session, token, '/insights/daily-recommendations', false, sameDay ? summary.picks : emptySection()),
      extensionSection(session, token, '/insights/on-this-day', true, sameDay ? summary.history : emptySection())
    ])
    if (results[0].expired || results[1].expired) {
      resetExtensionSync()
      await publishExtension(context, batch, emptySummary())
      return
    }
    if (!results[0].ok && !results[1].ok) {
      await publishExtension(context, batch, summary, false)
      return
    }
    const next: DailySummary = { day: today, owner: uid, picks: results[0].section, history: results[1].section }
    const committed = await publishExtension(context, batch, next)
    if (committed && results[0].ok && results[1].ok) {
      lastExtUid = uid
      lastExtEpoch = batch.epoch
      lastExtDay = today
      lastExtAt = Date.now()
    }
  } finally {
    try { session.close() } catch (_) {}
  }
}

export async function syncWidgetFromExtension(
  context: common.Context,
  formId: string,
  dim: number = 0
): Promise<void> {
  const epoch = widgetEpoch(context)
  const day = dayKey()
  const revision = summaryRevision(context)
  const auth = await readStoredSession(context.filesDir)
  if (epoch !== widgetEpoch(context) || day !== dayKey()) return
  const pending = activeExtension
  if (pending && pending.epoch === epoch && pending.day === day && sameAuth(pending.auth, auth)) {
    if (formId) pending.requested.set(formId, dim)
    return pending.job
  }
  const batch: ExtensionBatch = {
    day: day, epoch: epoch, auth: auth, revision: revision, requested: new Map<string, number>(), job: Promise.resolve()
  }
  if (formId) batch.requested.set(formId, dim)
  activeExtension = batch
  batch.job = refreshExtension(context, batch).finally(() => {
    if (activeExtension === batch) activeExtension = undefined
  })
  return batch.job
}

export function refreshWidgets(context: common.UIAbilityContext, uid: string, force: boolean = false): Promise<void> {
  if (!uid) return clearWidgets(context)
  if (!memCache.isOwner(uid)) return Promise.resolve()
  if (activeOwner && activeOwner !== uid) rotateWidgetEpoch(context)
  if (uid !== lastSyncedUid) {
    lastSyncedUid = ''
    lastSyncedDay = ''
    lastSyncedAt = 0
  }
  const day = dayKey()
  if (!force) {
    if (activeOwner === uid && activeDay === day && activeRefresh) return activeRefresh
    if (uid === lastSyncedUid && day === lastSyncedDay && Date.now() - lastSyncedAt < 60000) {
      return Promise.resolve()
    }
  }
  activeDay = day
  activeOwner = uid
  const version = ++generation
  activeRefresh = sync(context, uid, version, force).catch(() => {}).finally(() => {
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
  resetExtensionSync()
  rotateWidgetEpoch(context)
  // Main-process logout must clear live cards even if a transient GSKV error
  // prevents reading the marker. A newer login supersedes this local version.
  await publish(context, await installedCards(context), emptySummary(), undefined, () => generation === version)
}
