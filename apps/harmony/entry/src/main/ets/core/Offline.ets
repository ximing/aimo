import { fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { api, Unreachable } from './Api'
import type { Memo, MemoFilter, User, Attachment, MediaProperties, Tag } from './Models'
import { validMemoId, MissingResource } from './Protocol'
import { midnight } from '../discover/Discovery'
import { DraftFile, checkDraft, memoWrite } from '../editor/EditorData'
import type { EditorValues } from '../editor/EditorData'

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

// Replace the journal atomically. Never remove the previous version when a write fails.
function commit(path: string, body: string): void {
  const temp = path + '.' + util.generateRandomUUID() + '.tmp'
  try {
    const file = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    try {
      const bytes = util.TextEncoder.create().encodeInto(body)
      if (fs.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) throw new Error('写入不完整')
      fs.fsyncSync(file.fd)
    } finally {
      fs.closeSync(file)
    }
    fs.renameSync(temp, path)
  } catch (_) {
    try { fs.unlinkSync(temp) } catch (_) {}
    throw new Error('无法安全保存到本机，请检查存储空间')
  }
}

async function writeAtomicAsync(path: string, body: string, isCurrent: () => boolean): Promise<void> {
  if (!isCurrent()) return
  const temp = path + '.' + util.generateRandomUUID() + '.tmp'
  let renamed = false
  try {
    const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
    let ok = false
    try {
      if (isCurrent()) {
        const bytes = util.TextEncoder.create().encodeInto(body)
        if (await fs.write(file.fd, bytes.buffer) !== bytes.byteLength) throw new Error('写入不完整')
        if (isCurrent()) {
          await fs.fsync(file.fd)
          ok = isCurrent()
        }
      }
    } finally {
      await fs.close(file)
    }
    if (!ok || !isCurrent()) return
    await fs.rename(temp, path)
    renamed = true
  } catch (_) {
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
  private queue: PendingNote[] = []
  private receipts: string[] = []
  private busy: Set<string> = new Set()
  private preparing: Set<string> = new Set()
  private problem: string = ''
  private writeQueue: Promise<void> = Promise.resolve()

  private commitAsync(path: string, body: string, epoch: number): Promise<void> {
    const next = this.writeQueue.then(() => {
      if (epoch !== this.epoch) return Promise.resolve()
      return writeAtomicAsync(path, body, () => epoch === this.epoch)
    })
    this.writeQueue = next.catch(() => {})
    return next
  }

  close(): void {
    this.epoch++
    this.uid = ''
    this.dir = ''
    this.queue = []
    this.cache = []
    this.receipts = []
    this.busy = new Set()
    this.problem = ''
  }

  open(root: string, uid: string): void {
    this.close()
    if (!validMemoId(uid) || !root) {
      this.problem = '无法初始化离线存储'
      return
    }
    this.uid = uid
    this.dir = root + '/memos-' + uid
    const path = this.dir + '/queue.json'
    try {
      if (!fs.accessSync(this.dir)) fs.mkdirSync(this.dir)
      if (fs.accessSync(path)) {
        const data = JSON.parse(fs.readTextSync(path)) as StoredQueue
        if (data.uid !== uid || !Array.isArray(data.notes)) throw new Error()
        for (const entry of data.notes) {
          if (!validMemoId(entry.key) || !Array.isArray(entry.values.files) || !Number.isFinite(entry.bytes) ||
            entry.bytes < 0 || !['waiting', 'unknown', 'conflict', 'blocked'].includes(entry.state) ||
            (entry.original && (entry.original.uid !== uid || !validMemoId(entry.original.memoId)))) throw new Error()
          entry.values.files.forEach((file: DraftFile, i: number) => {
            if (!file.id && file.uri !== this.path(entry.key, i)) throw new Error()
          })
        }
        this.queue = data.notes
        if (Array.isArray(data.receipts)) this.receipts = data.receipts.slice(-100)
      }
      // Reclaim only our own copies left by an interrupted import/confirmed deletion.
      try {
        const keep = new Set<string>()
        this.queue.forEach((note: PendingNote) => note.values.files.forEach((file: DraftFile) => keep.add(file.uri)))
        for (const name of fs.listFileSync(this.dir)) {
          if (/^file-[a-f0-9-]{36}-[0-9]+$/i.test(name) && !keep.has(this.dir + '/' + name)) {
            removeFile(this.dir + '/' + name)
          }
        }
      } catch (_) {}
    } catch (_) {
      // A corrupt/unreadable journal is never replaced with an empty queue.
      this.problem = '无法读取待同步记录，原文件已保留。请检查存储后重新登录。'
    }
    try {
      const rows = JSON.parse(fs.readTextSync(this.dir + '/recent.json')) as Memo[]
      this.cache = rows.filter((note: Memo) => note.uid === uid).slice(0, 100)
    } catch (_) {}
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
    const serialized: string[] = []
    let length = 0
    for (const item of rows.concat(this.cache)) {
      if (next.length >= 100) break
      if (item.uid !== this.uid || !validMemoId(item.memoId) || seen.has(item.memoId)) continue
      seen.add(item.memoId)
      const json = JSON.stringify(item)
      if (length + json.length > 1500000) continue
      length += json.length
      next.push(item)
      serialized.push(json)
    }
    this.cache = next
    const path = this.dir + '/recent.json'
    const body = '[' + serialized.join(',') + ']'
    if (typeof fs.write === 'function' && typeof fs.fsync === 'function' && typeof fs.rename === 'function') {
      this.commitAsync(path, body, epoch).catch(() => {})
    } else {
      try { commit(path, body) } catch (_) {}
    }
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

  private persist(notes: PendingNote[], receipts: string[] = this.receipts): void {
    const data: StoredQueue = { uid: this.uid, notes: notes, receipts: receipts }
    const body = JSON.stringify(data)
    if (body.length > 4000000) throw new Error('本机待同步内容过多，请先同步已有笔记')
    commit(this.dir + '/queue.json', body)
    this.queue = notes
    this.receipts = receipts
  }

  private put(note: PendingNote, state: string, hint: string): void {
    note.state = state
    note.hint = hint
    const record = cloneNote(note)
    const next = this.queue.map((item: PendingNote) => item.key === note.key ? record : item)
    this.persist(next)
  }

  private remove(note: PendingNote): void {
    this.persist(this.queue.filter((item: PendingNote) => item.key !== note.key), this.receipts.concat([note.key]).slice(-100))
    note.values.files.forEach((_file: DraftFile, i: number) => removeFile(this.path(note.key, i)))
  }

  discard(key: string): void {
    if (this.busy.has(key)) throw new Error('正在同步，请稍后再试')
    const note = this.queue.find((item: PendingNote) => item.key === key)
    if (note) this.remove(note)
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
      content: values.content, source: values.source, isPublic: values.isPublic, categoryId: values.categoryId,
      tags: values.tags.slice(), relations: values.relations.slice(), files: files
    }
    const note: PendingNote = {
      key: key, created: Date.now(), values: draft, original: original,
      bytes: 0, state: 'waiting', hint: '已存到本机，联网后可同步'
    }
    const copies: string[] = []
    this.preparing.add(key)
    try {
      for (const file of values.files) {
        if (file.uploading) {
          try { file.id = await file.uploading } catch (_) {}
        }
        this.ensure(epoch)
        if (!active()) throw new Error('已取消')
        let uri = ''
        if (!file.id) {
          uri = this.path(key, files.length)
          copies.push(uri)
          note.bytes += await this.copy(file, uri, MAX_BYTES - this.used() - note.bytes)
        }
        files.push(new DraftFile(uri, file.name, file.mime, file.id))
      }
      this.ensure(epoch)
      if (!active()) throw new Error('已取消')
      if (this.queue.length >= MAX_ITEMS || this.used() + note.bytes > MAX_BYTES) {
        throw new Error('待同步队列已满，请先同步已有笔记')
      }
      this.persist(this.queue.concat([cloneNote(note)]))
    } catch (err) {
      copies.forEach((path: string) => removeFile(path))
      throw err as Error
    } finally {
      this.preparing.delete(key)
    }
    // Ownership transfers at the durable write. Never expose a retryable editor error after this point.
    try { onQueued?.() } catch (_) {}
    let saved: Memo | undefined = undefined
    try {
      if (epoch === this.epoch) saved = await this.send(note.key)
    } catch (_) {}
    if (saved) return saved
    return {
      uid: uid, memoId: key, pending: true, content: draft.content,
      createdAt: note.created, updatedAt: note.created, type: 'text'
    }
  }

  async sync(): Promise<number> {
    const epoch = this.epoch
    let count = 0
    for (const note of this.queue.slice()) {
      if (epoch !== this.epoch) break
      if (note.state !== 'waiting' || this.busy.has(note.key)) continue
      if (await this.send(note.key)) count++
      else if (this.queue.some((item: PendingNote) => item.key === note.key && item.state === 'waiting')) break
    }
    return count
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
    this.put(note, 'waiting', '等待同步')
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
      for (const file of values.files) {
        if (file.id) continue
        this.put(note, 'unknown', '附件' + UNCERTAIN)
        const reply = await api.upload<UploadResult>('/attachments/upload', file.uri, file.name, file.mime)
        this.ensure(epoch)
        if (!reply.attachment?.attachmentId) throw new Error()
        file.id = reply.attachment.attachmentId
        this.put(note, 'waiting', '附件已上传，笔记待同步')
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
          this.put(note, 'conflict', '找不到云端原笔记，已保留你的修改，可另存为私密笔记')
          return undefined
        }
        this.ensure(epoch)
        if (latest.uid !== this.uid || latest.memoId !== original.memoId) throw new Error('云端笔记与原笔记不匹配')
        if (latest.updatedAt !== original.updatedAt || latest.content !== original.content) {
          this.put(note, 'conflict', '云端版本已变化，已保留你的修改，可另存为私密笔记')
          return undefined
        }
      }
      const body = memoWrite(values, original)
      // Write ahead before dispatch. A crash or lost reply must never cause an automatic duplicate POST.
      this.put(note, 'unknown', UNCERTAIN)
      const result = original ? await api.put<SavedNote>(path, body) : await api.post<SavedNote>(path, body)
      this.ensure(epoch)
      const saved = result.memo
      if (!saved?.memoId || (saved.uid && saved.uid !== this.uid)) throw new Error()
      saved.source = values.source.trim()
      if (!original && values.relations.length && !saved.relations) saved.relations = values.relations
      this.remove(note)
      this.remember([saved])
      return saved
    } catch (err) {
      if (epoch === this.epoch && note.state === 'waiting' && !(err instanceof Unreachable)) {
        try { this.put(note, 'blocked', (err as Error).message || '请核对原笔记或账户后重试') } catch (_) {}
      }
      return undefined
    } finally {
      if (this.epoch === epoch) this.busy.delete(key)
    }
  }
}

export const offline = new OfflineStore()
