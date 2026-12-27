import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import type { Attachment, Memo } from '../core/Models';
import { offline } from '../core/Offline';
import { DraftFile } from './EditorData';
import type { EditorValues } from './EditorData';
import { disposeImport, isManaged } from './ImportFiles';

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
    let recent: string | undefined = undefined;
    let latest = -1;
    for (const name of fs.listFileSync(dir)) {
      if (!name.startsWith('m-') || !name.endsWith('.json')) continue;
      try {
        const entry = JSON.parse(fs.readTextSync(dir + '/' + name)) as Snapshot;
        if (entry.uid === uid && name === 'm-' + encodeURIComponent(entry.memoId) + '.json' &&
          !handedOff(entry, dir + '/' + name, filesDir) && entry.updatedAt > latest) {
          recent = entry.memoId;
          latest = entry.updatedAt;
        }
      } catch {}
    }
    return recent;
  } catch {
    return undefined;
  }
}

// One atomically replaced file per account and target. An empty memo ID is the new-note slot.
export class DraftStore {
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
      content: entry.content, source: entry.source, isPublic: asNew ? false : entry.isPublic, categoryId: entry.categoryId,
      tags: entry.tags, relations: entry.relations, files: files
    };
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
    return {
      draftId: this.draftId, uid: this.uid, memoId: this.memoId, baseTime: this.baseTime, updatedAt: Date.now(),
      content: values.content, source: values.source, isPublic: values.isPublic,
      categoryId: values.categoryId, tags: values.tags.slice(), relations: relations, files: files
    };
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

  write(values: EditorValues): void {
    this.cleared = false;
    this.writeSeq++;
    const entry = this.buildSnapshot(values);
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
      fs.renameSync(temp, this.path);
    } catch (error) {
      remove(temp);
      throw new Error('草稿写入失败，请检查本机存储空间');
    }
    const prior = this.collectPriorFiles();
    for (const old of prior) {
      if (!values.files.some((file: DraftFile) => file.uri === old.uri)) disposeImport(old);
    }
    this.previous = values.files.slice();
  }

  writeAsync(values: EditorValues): Promise<void> {
    this.cleared = false;
    const seq = ++this.writeSeq;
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
          fs.renameSync(temp, this.path);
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
          const prior = this.previous.concat(this.coalescedFiles);
          this.coalescedFiles = [];
          for (const old of prior) {
            if (!job.files.some((file: DraftFile) => file.uri === old.uri)) disposeImport(old);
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
    } catch {
      throw new Error('无法移除旧草稿');
    }
    for (const file of prior.concat(files)) disposeImport(file);
    this.previous = [];
  }
}
