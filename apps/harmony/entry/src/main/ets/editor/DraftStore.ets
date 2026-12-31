import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import type { Attachment, Memo, MemoLocation } from '../core/Models';
import { offline } from '../core/Offline';
import { DraftFile } from './EditorData';
import type { EditorValues } from './EditorData';
import { disposeImport, isManaged } from './ImportFiles';
import { normalizeLocation } from './LocationData';

interface StoredFile {
  uri: string;
  id: string;
  name: string;
  mime: string;
  taskId: string;
  owned: boolean;
}

interface Snapshot {
  draftId: string;
  uid: string;
  memoId: string;
  updatedAt: number;
  baseTime: number;
  content: string;
  source: string;
  isPublic: boolean;
  categoryId: string;
  tags: string[];
  relations: Memo[];
  files: StoredFile[];
  location?: MemoLocation;
}

export interface Recovery {
  values: EditorValues;
  missing: number;
  conflict: boolean;
}

interface PendingAsyncWrite {
  seq: number;
  serialized: string;
  files: DraftFile[];
  resolves: Array<() => void>;
  rejects: Array<(err: Error) => void>;
}

function folder(filesDir: string, uid: string): string {
  if (!filesDir || !uid) throw new Error('未登录，无法保存草稿');
  return filesDir + '/aimo-drafts-' + encodeURIComponent(uid);
}

function remove(path: string): void {
  try { fs.unlinkSync(path); } catch {}
}

// One small, rebuildable hint per account. Repeated autosaves of the current
// target need no extra I/O. Never let a failed hint write fail the real draft.
let indexedPath = '';

function indexDraft(dir: string, memoId: string, path: string): void {
  const temp = dir + '/latest.tmp';
  try {
    const file = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      const bytes = new util.TextEncoder().encodeInto(JSON.stringify(memoId));
      if (fs.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) throw new Error('草稿索引写入不完整');
    } finally {
      fs.closeSync(file);
    }
    fs.renameSync(temp, dir + '/latest');
    indexedPath = path;
  } catch {
    remove(temp);
  }
}

function commitDraft(temp: string, dir: string, memoId: string, path: string): void {
  // Invalidate before switching targets. A kill in either rename gap forces a rescan.
  if (indexedPath !== path) {
    indexedPath = '';
    remove(dir + '/latest');
  }
  try { fs.renameSync(temp, path); } catch { throw new Error('草稿替换失败'); }
  if (indexedPath !== path) indexDraft(dir, memoId, path);
}

function ownsFile(filesDir: string, item: StoredFile): boolean {
  return item.owned && item.uri.startsWith(filesDir + '/aimo-asset-') &&
    item.uri.substring(filesDir.length + 1).indexOf('/') < 0 && isManaged(item.uri);
}

// The process can die after the queue commits and before onQueued removes the old draft.
// The queue owns independent copies, so the old local attachments can also be released.
function handedOff(entry: Snapshot, path: string, filesDir: string): boolean {
  if (!entry.draftId || !offline.accepted(entry.draftId)) return false;
  try {
    fs.unlinkSync(path);
    for (const item of entry.files) {
      if (ownsFile(filesDir, item)) remove(item.uri);
    }
  } catch {}
  return true;
}

export function latestDraft(filesDir: string, uid: string): string | undefined {
  try {
    const dir = folder(filesDir, uid);
    if (!fs.accessSync(dir)) return undefined;
    const hint = dir + '/latest';
    try {
      const id = JSON.parse(fs.readTextSync(hint)) as string;
      if (typeof id === 'string') {
        const path = dir + '/m-' + encodeURIComponent(id) + '.json';
        const entry = JSON.parse(fs.readTextSync(path)) as Snapshot;
        if (entry.uid === uid && entry.memoId === id && typeof entry.content === 'string' &&
          !handedOff(entry, path, filesDir)) {
          indexedPath = path;
          return id;
        }
      }
    } catch {}
    indexedPath = '';
    remove(hint);
    let recent: string | undefined = undefined;
    let latest = -1;
    for (const name of fs.listFileSync(dir)) {
      if (!name.startsWith('m-') || !name.endsWith('.json')) continue;
      try {
        const entry = JSON.parse(fs.readTextSync(dir + '/' + name)) as Snapshot;
        if (entry.uid === uid && typeof entry.content === 'string' && typeof entry.memoId === 'string' &&
          name === 'm-' + encodeURIComponent(entry.memoId) + '.json' &&
          !handedOff(entry, dir + '/' + name, filesDir) && entry.updatedAt > latest) {
          recent = entry.memoId;
          latest = entry.updatedAt;
        }
      } catch {}
    }
    if (recent !== undefined) indexDraft(dir, recent, dir + '/m-' + encodeURIComponent(recent) + '.json');
    return recent;
  } catch {
    return undefined;
  }
}

// One atomically replaced file per account and target. An empty memo ID is the new-note slot.
export class DraftStore {
  // Only retain recorders while their final file is being closed.
  private static finalizers: Map<string, DraftStore> = new Map();
  private receiveClip?: (clip: DraftFile) => boolean;

  draftId: string = util.generateRandomUUID();
  private filesDir: string;
  private uid: string;
  private memoId: string;
  private dir: string;
  private path: string;
  private baseTime: number;
  private previous: DraftFile[] = [];
  private writeSeq: number = 0;
  private cleared: boolean = false;
  private pendingWrite?: PendingAsyncWrite = undefined;
  private draining: boolean = false;
  private activeFiles: DraftFile[] = [];
  private coalescedFiles: DraftFile[] = [];

  constructor(filesDir: string, uid: string, original?: Memo, recoverId: string = '') {
    this.filesDir = filesDir;
    this.uid = uid;
    this.memoId = original ? original.memoId : recoverId;
    this.baseTime = original?.updatedAt || 0;
    this.dir = folder(filesDir, uid);
    this.path = this.dir + '/m-' + encodeURIComponent(this.memoId) + '.json';
  }

  deferRecording(): void {
    DraftStore.finalizers.set(this.path, this);
  }

  claimRecording(receive: (clip: DraftFile) => boolean): void {
    const prior = DraftStore.finalizers.get(this.path);
    if (!prior || prior === this) return;
    // A new editor owns this slot, even if it has since been discarded.
    prior.receiveClip = this.draftId === prior.draftId ? receive : () => false;
  }

  finishRecording(clip: DraftFile | undefined, closing: EditorValues): boolean {
    if (DraftStore.finalizers.get(this.path) !== this) return false;
    DraftStore.finalizers.delete(this.path);
    if (!clip) return false;
    if (this.receiveClip) return this.receiveClip(clip);
    closing.files = closing.files.concat([clip]);
    this.write(closing);
    return true;
  }

  read(original?: Memo): Recovery | undefined {
    let entry: Snapshot;
    try {
      if (!fs.accessSync(this.path)) return undefined;
      entry = JSON.parse(fs.readTextSync(this.path)) as Snapshot;
    } catch {
      throw new Error('无法读取该笔记的草稿');
    }
    if (entry.uid !== this.uid || entry.memoId !== this.memoId || typeof entry.content !== 'string' ||
      !Array.isArray(entry.tags) || !Array.isArray(entry.relations) || !Array.isArray(entry.files)) {
      throw new Error('无法读取该笔记的草稿');
    }
    if (handedOff(entry, this.path, this.filesDir)) return undefined;
    const files: DraftFile[] = [];
    let missing = 0;
    for (const item of entry.files) {
      const local = ownsFile(this.filesDir, item);
      const remote = original?.attachments?.find((file: Attachment) => file.attachmentId === item.id);
      let restored: DraftFile;
      let readable = false;
      try { readable = local && fs.accessSync(item.uri); } catch {}
      if (readable) {
        restored = new DraftFile(item.uri, item.name, item.mime, item.id, true);
      } else if (remote) {
        restored = DraftFile.existing(remote);
      } else if (item.id) {
        // A completed upload remains attachable by ID even if its local preview is gone.
        restored = new DraftFile('', item.name, item.mime, item.id);
      } else {
        missing++;
        continue;
      }
      restored.taskId = item.taskId || '';
      files.push(restored);
    }
    if (entry.draftId && /^[a-f0-9-]{36}$/i.test(entry.draftId)) this.draftId = entry.draftId;
    this.previous = files.slice();
    const asNew = !original && !!this.memoId;
    const conflict = !asNew && entry.baseTime !== this.baseTime;
    this.baseTime = entry.baseTime;
    const values: EditorValues = {
      content: entry.content, source: entry.source, isPublic: original?.isPublic === true, categoryId: entry.categoryId,
      tags: entry.tags, relations: entry.relations, files: files
    };
    const loc = normalizeLocation(entry.location);
    if (loc) values.location = loc;
    return { values: values, missing: missing, conflict: conflict };
  }

  private buildSnapshot(values: EditorValues): Snapshot {
    const files: StoredFile[] = values.files.map((file: DraftFile): StoredFile => {
      return { uri: file.owned ? file.uri : '', id: file.id, name: file.name, mime: file.mime,
        taskId: file.taskId, owned: file.owned };
    });
    // Persist only reference labels. Never serialize upload promises or expiring server URLs.
    const relations = values.relations.map((memo: Memo): Memo => {
      return { memoId: memo.memoId, content: memo.content.slice(0, 180), uid: memo.uid, type: memo.type,
        createdAt: memo.createdAt, updatedAt: memo.updatedAt };
    });
    const snapshot: Snapshot = {
      draftId: this.draftId, uid: this.uid, memoId: this.memoId, baseTime: this.baseTime, updatedAt: Date.now(),
      content: values.content, source: values.source, isPublic: values.isPublic,
      categoryId: values.categoryId, tags: values.tags.slice(), relations: relations, files: files
    };
    const loc = normalizeLocation(values.location);
    if (loc) snapshot.location = loc;
    return snapshot;
  }

  private collectPriorFiles(): DraftFile[] {
    const prior = this.previous.concat(this.coalescedFiles).concat(this.activeFiles);
    this.coalescedFiles = [];
    this.activeFiles = [];
    if (this.pendingWrite) {
      const superseded = this.pendingWrite;
      this.pendingWrite = undefined;
      for (const file of superseded.files) prior.push(file);
      superseded.resolves.forEach((fn: () => void) => fn());
    }
    return prior;
  }

  private writeSnapshot(entry: Snapshot): void {
    const temp = this.dir + '/' + util.generateRandomUUID() + '.tmp';
    try {
      if (!fs.accessSync(this.dir)) fs.mkdirSync(this.dir, true);
      const file = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      try {
        const serialized = JSON.stringify(entry);
        const bytes = new util.TextEncoder().encodeInto(serialized);
        const count = fs.writeSync(file.fd, bytes.buffer);
        if (count !== bytes.byteLength) throw new Error('未能完整保存草稿');
        fs.fsyncSync(file.fd);
      } finally {
        fs.closeSync(file);
      }
      commitDraft(temp, this.dir, this.memoId, this.path);
    } catch (error) {
      remove(temp);
      throw new Error('草稿写入失败，请检查本机存储空间');
    }
  }

  appendToClosedDraft(clip: DraftFile): boolean {
    if (this.cleared || offline.accepted(this.draftId)) return false;
    try {
      const entry = JSON.parse(fs.readTextSync(this.path)) as Snapshot;
      if (!entry || entry.draftId !== this.draftId || entry.uid !== this.uid ||
        entry.memoId !== this.memoId || !Array.isArray(entry.files)) return false;
      entry.files.push({ uri: clip.uri, id: clip.id, name: clip.name, mime: clip.mime,
        taskId: clip.taskId, owned: clip.owned });
      entry.updatedAt = Date.now();
      this.writeSnapshot(entry);
      return true;
    } catch {
      return false;
    }
  }

  write(values: EditorValues): void {
    this.cleared = false;
    this.writeSeq++;
    this.writeSnapshot(this.buildSnapshot(values));
    const prior = this.collectPriorFiles();
    for (const old of prior) {
      if (!values.files.some((file: DraftFile) => file.uri === old.uri)) disposeImport(old);
    }
    this.previous = values.files.slice();
  }

  writeAsync(values: EditorValues): Promise<void> {
    this.cleared = false;
    // A later async snapshot replaces only the pending job. Commit the active
    // snapshot even on slow disks, unless a synchronous flush/clear supersedes it.
    const seq = this.writeSeq;
    const serialized = JSON.stringify(this.buildSnapshot(values));
    const files = values.files.slice();
    return new Promise<void>((resolve: () => void, reject: (err: Error) => void) => {
      if (this.pendingWrite) {
        for (const old of this.pendingWrite.files) {
          if (!this.coalescedFiles.some((f: DraftFile) => f.uri === old.uri)) this.coalescedFiles.push(old);
        }
        this.pendingWrite.seq = seq;
        this.pendingWrite.serialized = serialized;
        this.pendingWrite.files = files;
        this.pendingWrite.resolves.push(resolve);
        this.pendingWrite.rejects.push(reject);
      } else {
        this.pendingWrite = { seq: seq, serialized: serialized, files: files, resolves: [resolve], rejects: [reject] };
      }
      if (!this.draining) {
        this.draining = true;
        this.drainAsync();
      }
    });
  }

  private async drainAsync(): Promise<void> {
    try {
      while (this.pendingWrite) {
        const job = this.pendingWrite;
        this.pendingWrite = undefined;
        if (job.seq !== this.writeSeq || this.cleared) {
          if (this.pendingWrite) {
            for (const f of job.files) this.coalescedFiles.push(f);
          }
          job.resolves.forEach((fn: () => void) => fn());
          continue;
        }
        this.activeFiles = job.files;
        const temp = this.dir + '/' + util.generateRandomUUID() + '.tmp';
        let wrote = false;
        try {
          if (!fs.accessSync(this.dir)) fs.mkdirSync(this.dir, true);
          const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
          try {
            if (job.seq === this.writeSeq && !this.cleared) {
              const bytes = new util.TextEncoder().encodeInto(job.serialized);
              const count = await fs.write(file.fd, bytes.buffer);
              if (count !== bytes.byteLength) throw new Error('未能完整保存草稿');
              if (job.seq === this.writeSeq && !this.cleared) await fs.fsync(file.fd);
            }
          } finally {
            await fs.close(file);
          }
          if (job.seq !== this.writeSeq || this.cleared) {
            this.activeFiles = [];
            if (this.pendingWrite) {
              for (const f of job.files) this.coalescedFiles.push(f);
            }
            remove(temp);
            job.resolves.forEach((fn: () => void) => fn());
            continue;
          }
          commitDraft(temp, this.dir, this.memoId, this.path);
          wrote = true;
        } catch (error) {
          this.activeFiles = [];
          remove(temp);
          const failure = new Error('草稿写入失败，请检查本机存储空间');
          job.rejects.forEach((fn: (err: Error) => void) => fn(failure));
          continue;
        }
        this.activeFiles = [];
        if (wrote && job.seq === this.writeSeq && !this.cleared) {
          if (this.pendingWrite) {
            this.coalescedFiles = this.coalescedFiles.concat(this.previous);
          } else {
            const prior = this.previous.concat(this.coalescedFiles);
            this.coalescedFiles = [];
            for (const old of prior) {
              if (!job.files.some((file: DraftFile) => file.uri === old.uri)) disposeImport(old);
            }
          }
          this.previous = job.files.slice();
        }
        job.resolves.forEach((fn: () => void) => fn());
      }
    } finally {
      this.draining = false;
      if (this.pendingWrite) {
        this.draining = true;
        this.drainAsync();
      }
    }
  }

  clear(files: DraftFile[]): void {
    this.cleared = true;
    this.writeSeq++;
    const prior = this.collectPriorFiles();
    try {
      if (fs.accessSync(this.path)) fs.unlinkSync(this.path);
      if (indexedPath === this.path) {
        indexedPath = '';
        remove(this.dir + '/latest');
      }
    } catch {
      throw new Error('无法移除旧草稿');
    }
    for (const file of prior.concat(files)) disposeImport(file);
    this.previous = [];
  }
}
