import { fileIo as fs } from '@kit.CoreFileKit'
import { readLocalData, encodeJournal, encodeRecent } from './OfflineIO'
import { util, taskpool } from '@kit.ArkTS'
import { api, Unreachable } from './Api'
import type { Memo, MemoFilter, User, Attachment, MediaProperties, Tag } from './Models'
import { validMemoId, MissingResource, WriteConflict } from './Protocol'
import { midnight } from '../discover/Discovery'
import { DraftFile, checkDraft, memoWrite, fileRequestId } from '../editor/EditorData'
import type { EditorValues } from '../editor/EditorData'
import { cloneLocation } from '../editor/LocationData'

interface StoredQueue {
  uid: string
  notes: PendingNote[]
  receipts: string[]
}

export interface PendingNote {
  key: string
  created: number
  values: EditorValues
  original?: Memo
  bytes: number
  state: string
  hint: string
}

interface UploadResult { attachment: Attachment }
interface SavedNote { memo: Memo }

const MAX_ITEMS = 50
const MAX_BYTES = 256 * 1024 * 1024
const UNCERTAIN = '请求可能已送达，请先核对云端。不会自动重发。'

// Only replace the last known good file after a complete, durable write.
// A cancelled write must reject so the editor retains its local draft.
async function writeAtomicAsync(path: string, bytes: ArrayBuffer, assertCurrent: () => void): Promise<void> {
  assertCurrent()
  const temp = path + '.' + util.generateRandomUUID() + '.tmp'
  let renamed = false
  try {
    const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      if (await fs.write(file.fd, bytes) !== bytes.byteLength) throw new Error('写入不完整')
      await fs.fsync(file.fd)
    } finally {
      await fs.close(file)
    }
    assertCurrent()
    await fs.rename(temp, path)
    renamed = true
  } catch (_) {
    assertCurrent()
    throw new Error('无法安全保存到本机，请检查存储空间')
  } finally {
    if (!renamed) {
      try { await fs.unlink(temp) } catch (_) {}
    }
  }
}

function matches(note: Memo, filter: MemoFilter): boolean {
  if (filter.categoryId === '__uncategorized__' ? !!note.categoryId :
    !!filter.categoryId && note.categoryId !== filter.categoryId) return false
  if (filter.startDate && note.createdAt < midnight(filter.startDate).getTime()) return false
  if (filter.endDate && note.createdAt >= midnight(filter.endDate, 1).getTime()) return false
  return filter.tagIds.every((id: string) => note.tags?.some((t: Tag) => t.tagId === id) || false)
}

function cloneAttachment(a: Attachment): Attachment {
  const copy: Attachment = {
    attachmentId: a.attachmentId,
    filename: a.filename,
    url: a.url,
    type: a.type,
    size: a.size,
    createdAt: a.createdAt
  }
  if (a.coverUrl !== undefined) copy.coverUrl = a.coverUrl
  if (a.properties !== undefined) {
    const props: MediaProperties = {}
    if (a.properties.duration !== undefined) props.duration = a.properties.duration
    if (a.properties.width !== undefined) props.width = a.properties.width
    if (a.properties.height !== undefined) props.height = a.properties.height
    if (a.properties.coverUrl !== undefined) props.coverUrl = a.properties.coverUrl
    copy.properties = props
  }
  return copy
}

function cloneTag(t: Tag): Tag {
  const copy: Tag = { tagId: t.tagId, name: t.name }
  if (t.uid !== undefined) copy.uid = t.uid
  if (t.createdAt !== undefined) copy.createdAt = t.createdAt
  if (t.updatedAt !== undefined) copy.updatedAt = t.updatedAt
  return copy
}

function cloneMemo(m: Memo, includeRelations: boolean = true): Memo {
  const copy: Memo = {
    memoId: m.memoId,
    uid: m.uid,
    content: m.content,
    type: m.type,
    createdAt: m.createdAt,
    updatedAt: m.updatedAt
  }
  if (m.pending !== undefined) copy.pending = m.pending
  if (m.categoryId !== undefined) copy.categoryId = m.categoryId
  if (m.isPublic !== undefined) copy.isPublic = m.isPublic
  if (m.source !== undefined) copy.source = m.source
  const loc = cloneLocation(m.location)
  if (loc !== undefined) copy.location = loc
  if (m.relevanceScore !== undefined) copy.relevanceScore = m.relevanceScore
  if (m.similarity !== undefined) copy.similarity = m.similarity
  if (m.attachments !== undefined) copy.attachments = m.attachments.map((a: Attachment): Attachment => cloneAttachment(a))
  if (m.tags !== undefined) copy.tags = m.tags.map((t: Tag): Tag => cloneTag(t))
  if (includeRelations && m.relations !== undefined) {
    copy.relations = m.relations.map((r: Memo): Memo => cloneMemo(r, false))
  }
  return copy
}

export function cloneNote(note: PendingNote): PendingNote {
  const files: DraftFile[] = note.values.files.map((f: DraftFile): DraftFile => {
    const copy = new DraftFile(f.uri, f.name, f.mime, f.id, Boolean(f.owned))
    copy.taskId = f.taskId || ''
    copy.requestId = fileRequestId(f)
    return copy
  })
  const values: EditorValues = {
    content: note.values.content,
    source: note.values.source,
    isPublic: note.values.isPublic,
    categoryId: note.values.categoryId,
    tags: note.values.tags.slice(),
    relations: note.values.relations.map((r: Memo): Memo => cloneMemo(r, false)),
    files: files
  }
  const loc = cloneLocation(note.values.location)
  if (loc !== undefined) values.location = loc
  const copy: PendingNote = {
    key: note.key,
    created: note.created,
    values: values,
    bytes: note.bytes,
    state: note.state,
    hint: note.hint
  }
  if (note.original !== undefined) copy.original = cloneMemo(note.original, true)
  return copy
}

function removeFile(path: string): void {
  try { fs.unlinkSync(path) } catch (_) {}
}

class OfflineStore {
  private uid: string = ''
  private dir: string = ''
  private epoch: number = 0
  private cache: Memo[] = []
  private sizes: Map<Memo, number> = new Map()
  private cleaning: Map<string, Promise<void>> = new Map()
  private queue: PendingNote[] = []
  private receipts: string[] = []
  private busy: Set<string> = new Set()
  private preparing: Set<string> = new Set()
  private problem: string = ''
  private writeQueue: Promise<void> = Promise.resolve()

  private journal: Promise<void> = Promise.resolve()
  private cacheRevision: number = 0
  private syncing: boolean = false
  private uploads: Map<string, Promise<string>> = new Map()

  close(): void {
    this.epoch++
    this.uid = ''
    this.dir = ''
    this.queue = []
    this.cache = []
    this.sizes.clear()
    this.receipts = []
    this.busy = new Set()
    this.uploads.clear()
    this.syncing = false
    this.problem = ''
  }

  async open(root: string, uid: string): Promise<void> {
    this.close()
    if (!validMemoId(uid) || !root) {
      this.problem = '无法初始化离线存储'
      return
    }
    const epoch = this.epoch
    const dir = root + '/memos-' + uid
    // A rename already submitted at logout can still finish. Wait before rereading.
    await Promise.all([this.journal, this.writeQueue])
    if (epoch !== this.epoch) return
    try {
      if (!await fs.access(dir)) await fs.mkdir(dir)
      const journal = taskpool.execute(readLocalData, dir + '/queue.json')
      const recent = taskpool.execute(readLocalData, dir + '/recent.json').catch(() => undefined)
      const results = await Promise.all([journal, recent])
      if (epoch !== this.epoch) return
      const data = results[0] as StoredQueue | undefined
      if (data !== undefined) {
        if (!data || data.uid !== uid || !Array.isArray(data.notes) || data.notes.length > MAX_ITEMS) throw new Error()
        const keys = new Set<string>()
        for (const entry of data.notes) {
          if (!validMemoId(entry.key) || keys.has(entry.key) || !Array.isArray(entry.values.files) ||
            !Number.isFinite(entry.bytes) || entry.bytes < 0 ||
            !['waiting', 'unknown', 'conflict', 'blocked'].includes(entry.state) ||
            (entry.original && (entry.original.uid !== uid || !validMemoId(entry.original.memoId)))) throw new Error()
          const draft = entry.values
          if (typeof draft.content !== 'string' || typeof draft.source !== 'string' ||
            typeof draft.categoryId !== 'string' || typeof draft.isPublic !== 'boolean' ||
            !Array.isArray(draft.tags) || !draft.tags.every((tag: string) => typeof tag === 'string') ||
            !Array.isArray(draft.relations) ||
            !draft.relations.every((m: Memo) => !!m && validMemoId(m.memoId)) ||
            !Number.isFinite(entry.created) || typeof entry.hint !== 'string') throw new Error()
          // Validate the nested structure used by the sender before admitting any new writes.
          entry.values.isPublic = entry.original?.isPublic === true
          cloneNote(entry)
          keys.add(entry.key)
          entry.values.files.forEach((file: DraftFile, i: number) => {
            if (typeof file.name !== 'string' || typeof file.mime !== 'string' ||
              typeof file.uri !== 'string' || (file.id && !validMemoId(file.id))) throw new Error()
            if (!file.id && file.uri !== dir + '/file-' + entry.key + '-' + i) throw new Error()
          })
        }
        this.queue = data.notes
        if (Array.isArray(data.receipts)) this.receipts = data.receipts.slice(-100)
      }
      const rows = results[1] as Memo[] | undefined
      if (Array.isArray(rows)) {
        this.cache = rows.filter((row: Memo) => !!row && row.uid === uid && validMemoId(row.memoId)).slice(0, 100)
      }
      this.uid = uid
      this.dir = dir
      this.reclaim(dir, epoch).catch(() => {})
    } catch (_) {
      // Never let a failed load lead to replacing a corrupt journal with an empty queue.
      if (epoch === this.epoch) this.problem = '无法读取待同步记录，原文件已保留。请检查存储后重新登录。'
    }
  }

  private async reclaim(dir: string, epoch: number): Promise<void> {
    let files: string[]
    try { files = await fs.listFile(dir) } catch (_) { return }
    if (epoch !== this.epoch) return
    const keep = new Set<string>()
    this.queue.forEach((note: PendingNote) => note.values.files.forEach((file: DraftFile) => keep.add(file.uri)))
    for (const name of files) {
      const match = /^file-([a-f0-9-]{36})-[0-9]+$/i.exec(name)
      if (match && !keep.has(dir + '/' + name) && !this.preparing.has(match[1])) {
        this.retire(dir + '/' + name)
      }
    }
  }

  // A recovered draft can reuse the exact filename of an interrupted copy.
  // Keep the deletion barrier across account switches without delaying unrelated saves.
  private retire(path: string): void {
    if (this.cleaning.has(path)) return
    const done = fs.unlink(path).catch(() => {}).finally(() => {
      this.cleaning.delete(path)
    })
    this.cleaning.set(path, done)
  }

  warning(): string { return this.problem }
  pending(): PendingNote[] { return this.queue.slice() }

  private path(key: string, index: number): string {
    return this.dir + '/file-' + key + '-' + index
  }

  private ensure(epoch: number): void {
    if (epoch !== this.epoch || !this.uid) throw new Error('登录状态已变化')
  }

  cached(id: string): Memo | undefined {
    return this.cache.find((item: Memo) => item.memoId === id)
  }

  list(filter: MemoFilter): Memo[] {
    const direction = filter.sortOrder === 'asc' ? 1 : -1
    return this.cache.filter((item: Memo) => matches(item, filter)).sort((a: Memo, b: Memo) =>
      direction * (filter.sortBy === 'updatedAt' ? a.updatedAt - b.updatedAt : a.createdAt - b.createdAt))
  }

  remember(rows: Memo[]): void {
    if (!this.uid) return
    const epoch = this.epoch
    const seen = new Set<string>()
    const next: Memo[] = []
    const sizes = new Map<Memo, number>()
    let total = 2
    for (const item of rows.concat(this.cache)) {
      if (next.length >= 100) break
      if (item.uid !== this.uid || !validMemoId(item.memoId) || seen.has(item.memoId)) continue
      seen.add(item.memoId)
      // Enforce the bound before cloning across threads. Unchanged rows reuse their measured size.
      const size = this.sizes.get(item) ?? JSON.stringify(item).length
      if (total + size + 1 > 1500000) continue
      total += size + 1
      sizes.set(item, size)
      next.push(item)
    }
    this.sizes = sizes
    this.cache = next
    const revision = ++this.cacheRevision
    const path = this.dir + '/recent.json'
    // Only recent.json is disposable. Coalesce obsolete snapshots, never journal checkpoints.
    this.writeQueue = this.writeQueue.then(async () => {
      if (epoch !== this.epoch || revision !== this.cacheRevision) return
      const bytes = await taskpool.execute(encodeRecent, next) as ArrayBuffer
      if (revision !== this.cacheRevision) return
      await writeAtomicAsync(path, bytes, () => this.ensure(epoch))
    }).catch(() => {})
  }

  forget(id: string): void {
    this.cache = this.cache.filter((item: Memo) => item.memoId !== id)
    this.remember([])
  }

  async readForEdit(id: string): Promise<Memo> {
    const epoch = this.epoch
    try {
      const memo = await api.get<Memo>('/memos/' + encodeURIComponent(id))
      this.ensure(epoch)
      this.remember([memo])
      return memo
    } catch (err) {
      const cached = this.cached(id)
      if (epoch === this.epoch && err instanceof Unreachable && cached) return cached
      throw err as Error
    }
  }

  accepted(draftId: string): boolean {
    return this.receipts.includes(draftId) || this.queue.some((item: PendingNote) => item.key === draftId)
  }

  // Serialize the complete read-modify-write operation, not just the rename.
  // A concurrent upload checkpoint must never drop a newly queued note.
  private change(update: (data: StoredQueue) => void, admitting: boolean = false): Promise<void> {
    const epoch = this.epoch
    const action = this.journal.then(async () => {
      this.ensure(epoch)
      const data: StoredQueue = { uid: this.uid, notes: this.queue.slice(), receipts: this.receipts.slice() }
      update(data)
      const path = this.dir + '/queue.json'
      const bytes = await taskpool.execute(encodeJournal, data, admitting) as ArrayBuffer
      await writeAtomicAsync(path, bytes, () => this.ensure(epoch))
      if (epoch === this.epoch) {
        this.queue = data.notes
        this.receipts = data.receipts
      }
    })
    this.journal = action.catch(() => {})
    return action
  }

  private async put(note: PendingNote, state: string, hint: string): Promise<void> {
    const epoch = this.epoch
    const record = cloneNote(note)
    record.state = state
    record.hint = hint
    await this.change((data: StoredQueue) => {
      const index = data.notes.findIndex((entry: PendingNote) => entry.key === record.key)
      if (index < 0) throw new Error('本机记录不存在')
      data.notes[index] = record
    })
    this.ensure(epoch)
    note.state = state
    note.hint = hint
  }

  private async remove(note: PendingNote): Promise<void> {
    const epoch = this.epoch
    const paths = note.values.files.map((_file: DraftFile, i: number) => this.path(note.key, i))
    await this.change((data: StoredQueue) => {
      data.notes = data.notes.filter((entry: PendingNote) => entry.key !== note.key)
      data.receipts = data.receipts.concat([note.key]).slice(-100)
    })
    this.ensure(epoch)
    for (const path of paths) {
      this.uploads.delete(path)
      this.retire(path)
    }
  }

  async discard(key: string): Promise<void> {
    if (this.busy.has(key)) throw new Error('正在同步，请稍后再试')
    const note = this.queue.find((item: PendingNote) => item.key === key)
    if (!note) return
    const busy = this.busy
    busy.add(key)
    try { await this.remove(note) } finally { busy.delete(key) }
  }

  private async copy(file: DraftFile, target: string, remaining: number): Promise<number> {
    try {
      const source = await fs.open(file.uri, fs.OpenMode.READ_ONLY)
      try {
        const size = typeof fs.stat === 'function' ? (await fs.stat(source.fd)).size : fs.statSync(source.fd).size
        if (size > remaining) throw new Error('待同步附件总量不能超过 256 MB')
        await fs.copyFile(source.fd, target)
        const copy = await fs.open(target, fs.OpenMode.READ_WRITE)
        try {
          const copiedSize = typeof fs.stat === 'function' ? (await fs.stat(copy.fd)).size : fs.statSync(copy.fd).size
          if (copiedSize !== size) throw new Error('附件复制不完整')
          if (typeof fs.fsync === 'function') await fs.fsync(copy.fd)
          else fs.fsyncSync(copy.fd)
        } finally {
          await fs.close(copy)
        }
        return size
      } finally {
        await fs.close(source)
      }
    } catch (err) {
      throw new Error((err as Error).message || '无法保存离线附件，请检查存储空间')
    }
  }

  private used(): number {
    return this.queue.reduce((n: number, item: PendingNote) => n + item.bytes, 0)
  }

  async save(uid: string, values: EditorValues, original: Memo | undefined, active: () => boolean,
    onQueued?: () => void, draftId?: string): Promise<Memo> {
    checkDraft(values)
    if (this.problem) throw new Error(this.problem)
    if (!uid || uid !== this.uid || (original && original.uid !== uid)) throw new Error('笔记所属账户不匹配')
    const epoch = this.epoch
    const key = draftId && /^[a-f0-9-]{36}$/i.test(draftId) ? draftId : util.generateRandomUUID()
    if (this.preparing.has(key) || this.accepted(key)) throw new Error('此草稿已保存，请先查看本机待同步或云端记录')
    const files: DraftFile[] = []
    const draft: EditorValues = {
      content: values.content, source: values.source, isPublic: original?.isPublic === true, categoryId: values.categoryId,
      tags: values.tags.slice(), relations: values.relations.slice(), files: files
    }
    const savedLoc = cloneLocation(values.location)
    if (savedLoc !== undefined) draft.location = savedLoc
    const note: PendingNote = {
      key: key, created: Date.now(), values: draft, original: original,
      bytes: 0, state: 'waiting', hint: '已存到本机，联网后可同步'
    }
    const copies: string[] = []
    this.preparing.add(key)
    try {
      for (const file of values.files) {
        const uploading = file.uploading
        this.ensure(epoch)
        if (!active()) throw new Error('已取消')
        let uri = ''
        if (!file.id) {
          uri = this.path(key, files.length)
          const retiring = this.cleaning.get(uri)
          if (retiring) {
            await retiring
            this.ensure(epoch)
          }
          copies.push(uri)
          note.bytes += await this.copy(file, uri, MAX_BYTES - this.used() - note.bytes)
        }
        this.ensure(epoch)
        const queuedFile = new DraftFile(uri, file.name, file.mime, file.id)
        queuedFile.requestId = fileRequestId(file)
        if (uri && uploading && !file.id) this.uploads.set(uri, uploading)
        files.push(queuedFile)
      }
      this.ensure(epoch)
      if (!active()) throw new Error('已取消')
      const queued = cloneNote(note)
      await this.change((data: StoredQueue) => {
        if (!active()) throw new Error('已取消')
        if (data.notes.length >= MAX_ITEMS || this.used() + note.bytes > MAX_BYTES) {
          throw new Error('待同步队列已满，请先同步已有笔记')
        }
        data.notes.push(queued)
      }, true)
    } catch (err) {
      copies.forEach((path: string) => {
        this.uploads.delete(path)
        removeFile(path)
      })
      throw err as Error
    } finally {
      this.preparing.delete(key)
    }
    // After this point only the queue owns retries. Workspace starts the sender
    // when the editor closes, and also on launch or foreground recovery.
    if (epoch === this.epoch) {
      try { onQueued?.() } catch (_) {}
    }
    const pendingMemo: Memo = {
      uid: uid, memoId: key, pending: true, content: draft.content,
      createdAt: note.created, updatedAt: note.created, type: 'text'
    }
    if (draft.location !== undefined) pendingMemo.location = cloneLocation(draft.location)
    return pendingMemo
  }

  async sync(): Promise<number> {
    const epoch = this.epoch
    if (this.syncing) return 0
    this.syncing = true
    let count = 0
    const attempted = new Set<string>()
    try {
      // Include edits queued while a previous note was in flight.
      while (this.epoch === epoch) {
        const note = this.queue.find((entry: PendingNote) => entry.state === 'waiting' &&
          !this.busy.has(entry.key) && !attempted.has(entry.key))
        if (!note) break
        attempted.add(note.key)
        if (await this.send(note.key)) count++
        else if (this.queue.some((item: PendingNote) => item.key === note.key && item.state === 'waiting')) break
      }
      return count
    } finally {
      if (this.epoch === epoch) this.syncing = false
    }
  }

  // The only way to repeat an ambiguous write or fork a conflicted edit is explicit confirmation.
  async confirm(key: string, expectedState: string): Promise<boolean> {
    const original = this.queue.find((item: PendingNote) => item.key === key)
    if (!original || original.state !== expectedState || this.busy.has(key)) return false
    const note = cloneNote(original)
    if (note.state === 'conflict') {
      note.original = undefined
      note.values.isPublic = false
    }
    const busy = this.busy
    busy.add(key)
    try { await this.put(note, 'waiting', '等待同步') } finally { busy.delete(key) }
    return !!(await this.send(key))
  }

  private async send(key: string): Promise<Memo | undefined> {
    const queued = this.queue.find((item: PendingNote) => item.key === key)
    if (!queued || queued.state !== 'waiting' || this.busy.has(key)) return undefined
    const epoch = this.epoch
    const note = cloneNote(queued)
    this.busy.add(key)
    try {
      // A failed read is safe to retry. No upload or mutation has been sent yet.
      const user = await api.get<User>('/user/info')
      this.ensure(epoch)
      if (user.uid !== this.uid) throw new Error('请重新登录原账户')
      const values = note.values
      for (let index = 0; index < values.files.length; index++) {
        const file = values.files[index]
        if (file.id) continue
        await this.put(note, 'unknown', '附件' + UNCERTAIN)
        this.ensure(epoch)
        const uploading = this.uploads.get(file.uri)
        try {
          if (uploading) {
            this.uploads.delete(file.uri)
            file.id = await uploading
          } else {
            const requestId = fileRequestId(file) || note.key + '-' + index
            const reply = await api.upload<UploadResult>('/attachments/upload', file.uri, file.name, file.mime, 'file', requestId)
            file.id = reply.attachment?.attachmentId
          }
        } catch (err) {
          this.ensure(epoch)
          if (!(err instanceof WriteConflict)) throw err as Error
          await this.put(note, 'blocked', '附件与云端记录冲突，请核对后处理。本机副本已保留')
          return undefined
        }
        this.ensure(epoch)
        if (!file.id) throw new Error()
        await this.put(note, 'waiting', '附件已上传，笔记待同步')
        this.ensure(epoch)
      }
      const original = note.original
      const path = original ? '/memos/' + encodeURIComponent(original.memoId) : '/memos'
      if (original) {
        let latest: Memo
        try {
          latest = await api.get<Memo>(path)
        } catch (err) {
          this.ensure(epoch)
          if (!(err instanceof MissingResource)) throw err as Error
          await this.put(note, 'conflict', '找不到云端原笔记，已保留你的修改，可另存为私密笔记')
          return undefined
        }
        this.ensure(epoch)
        if (latest.uid !== this.uid || latest.memoId !== original.memoId) throw new Error('云端笔记与原笔记不匹配')
        if (latest.updatedAt !== original.updatedAt || latest.content !== original.content) {
          await this.put(note, 'conflict', '云端版本已变化，已保留你的修改，可另存为私密笔记')
          return undefined
        }
      }
      const body = memoWrite(values, original)
      if (original) body.expectedUpdatedAt = original.updatedAt
      else body.clientRequestId = note.key
      // Write ahead before dispatch. A crash or lost reply must never cause an automatic duplicate POST.
      await this.put(note, 'unknown', UNCERTAIN)
      this.ensure(epoch)
      let result: SavedNote
      try {
        result = original ? await api.put<SavedNote>(path, body) : await api.post<SavedNote>(path, body)
      } catch (err) {
        this.ensure(epoch)
        if (!(err instanceof WriteConflict)) throw err as Error
        if (original) await this.put(note, 'conflict', '云端版本已变化，已保留你的修改，可另存为私密笔记')
        else await this.put(note, 'blocked', '提交标识与已有记录冲突，请核对云端笔记')
        return undefined
      }
      this.ensure(epoch)
      const saved = result.memo
      if (!saved?.memoId || (saved.uid && saved.uid !== this.uid)) throw new Error()
      saved.source = values.source.trim()
      const syncedLoc = cloneLocation(values.location)
      if (saved.location === undefined && syncedLoc !== undefined) saved.location = syncedLoc
      if (!original && values.relations.length && !saved.relations) saved.relations = values.relations
      await this.remove(note)
      this.ensure(epoch)
      this.remember([saved])
      return saved
    } catch (err) {
      if (epoch === this.epoch && note.state === 'waiting' && !(err instanceof Unreachable)) {
        try { await this.put(note, 'blocked', (err as Error).message || '请核对原笔记或账户后重试') } catch (_) {}
      }
      return undefined
    } finally {
      if (this.epoch === epoch) this.busy.delete(key)
    }
  }
}

export const offline = new OfflineStore()
