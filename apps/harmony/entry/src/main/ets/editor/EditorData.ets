import type { Attachment, Memo, MemoLocation } from '../core/Models';
import { mediaUrl } from '../core/Protocol';
import { LOCATION_ADDRESS_MAX, LOCATION_NAME_MAX, normalizeLocation, sameLocation, validCoordinate } from './LocationData';

// Per selection only. Existing notes and repeated picks may exceed this number.
export const PICK_BATCH = 9;

// Only files copied or recorded by the editor may be deleted from local storage.
export class DraftFile {
  readonly key: string;
  uri: string;
  name: string;
  mime: string;
  id: string;
  owned: boolean;
  taskId: string = '';
  requestId?: string;
  uploading?: Promise<string>;
  submitting?: Promise<string>;

  constructor(uri: string, name: string, mime: string, id: string = '', owned: boolean = false) {
    this.key = id || uri;
    this.uri = uri;
    this.name = name;
    this.mime = mime;
    this.id = id;
    this.owned = owned;
  }

  static existing(file: Attachment): DraftFile {
    return new DraftFile(mediaUrl(file.url), file.filename, file.type, file.attachmentId);
  }
}

// The editor and durable queue may both finish an upload after OCR is cancelled.
// Only expose an opaque ID. The UI key can contain a private file path.
export function fileRequestId(file: DraftFile): string | undefined {
  let id = file.requestId;
  if (!id && file.owned) {
    const match = /\/aimo-asset-([a-fA-F0-9-]{36})(\.[a-zA-Z0-9]{1,10})?$/.exec(file.uri);
    if (match) id = match[1];
  }
  if (id && /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id)) return id;
  return undefined;
}

const mimeTypes: Record<string, string> = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp',
  'gif': 'image/gif', 'bmp': 'image/bmp', 'heif': 'image/heif', 'heic': 'image/heic',
  'avif': 'image/avif', 'mp4': 'video/mp4', 'mov': 'video/quicktime', 'mkv': 'video/x-matroska',
  'webm': 'video/webm', 'm4v': 'video/mp4', '3gp': 'video/3gpp', 'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4', 'aac': 'audio/aac', 'wav': 'audio/wav', 'ogg': 'audio/ogg',
  'flac': 'audio/flac', 'pdf': 'application/pdf', 'txt': 'text/plain', 'md': 'text/markdown',
  'csv': 'text/csv', 'zip': 'application/zip'
};

export function fileFromPicker(uri: string, name: string, fallback: string): DraftFile {
  const filename = (name || fallback).replace(/[\r\n"\\/]/g, '_');
  const index = filename.lastIndexOf('.');
  const suffix = index < 0 ? '' : filename.substring(index + 1).toLowerCase();
  return new DraftFile(uri, filename, typeof mimeTypes[suffix] === 'string' ? mimeTypes[suffix] : 'application/octet-stream');
}

export interface EditorValues {
  content: string;
  source: string;
  isPublic: boolean;
  categoryId: string;
  tags: string[];
  relations: Memo[];
  files: DraftFile[];
  location?: MemoLocation;
}

export interface MemoWrite {
  clientRequestId?: string;
  expectedUpdatedAt?: number;
  content: string;
  source?: string;
  isPublic?: boolean;
  type?: string;
  categoryId?: string | null;
  tags?: string[];
  relationIds?: string[];
  attachments?: string[];
  location?: MemoLocation | null;
}

export function appendRecognized(content: string, text: string): string {
  const addition = text.trim();
  if (!addition) {
    throw new Error('未识别出文字，可重试或手动输入');
  }
  return (content && !content.endsWith('\n') ? content + '\n' : content) + addition;
}

export function checkDraft(draft: EditorValues): void {
  if (!draft.content.trim() && draft.files.length === 0) {
    throw new Error('请输入笔记内容或添加附件');
  }
  const url = draft.source.trim();
  if (url.length > 500 || (url && !/^https?:\/\/[^\s/?#]+([/?#][^\s]*)?$/i.test(url))) {
    throw new Error('来源应为有效的 http 或 https 链接，最长 500 字符');
  }
  if (draft.location) {
    const loc = draft.location;
    if ((loc.name || '').trim().length > LOCATION_NAME_MAX) {
      throw new Error('位置名称最长 200 字符');
    }
    if ((loc.address || '').trim().length > LOCATION_ADDRESS_MAX) {
      throw new Error('详细地址最长 500 字符');
    }
    const hasLat = loc.latitude !== undefined;
    const hasLng = loc.longitude !== undefined;
    if ((hasLat || hasLng) && !validCoordinate(loc.latitude, loc.longitude)) {
      throw new Error('位置坐标无效，请重新定位或选点');
    }
  }
}

function sameList(left: string[], right: string[]): boolean {
  return left.length === right.length && left.every((value: string, i: number) => value === right[i]);
}

export function memoWrite(draft: EditorValues, original?: Memo): MemoWrite {
  checkDraft(draft);
  // Web owns visibility. Ignore legacy drafts and never overwrite it on an edit.
  const body: MemoWrite = { content: draft.content.trim() };
  if (!original) body.isPublic = false;
  const originalFiles = original?.attachments || [];
  const ids = draft.files.map((file: DraftFile) => file.id);
  if (ids.some((id: string) => !id)) {
    throw new Error('还有附件没有上传，请重试');
  }

  // Omit untouched optional fields on update. Explicit null / [] / '' clear selections.
  if (!original || !sameList(ids, originalFiles.map((file: Attachment) => file.attachmentId))) {
    body.attachments = ids;
    body.type = draft.files.some((file: DraftFile) => file.mime.startsWith('audio/')) ? 'audio' :
      draft.files.some((file: DraftFile) => file.mime.startsWith('video/')) ? 'video' : 'text';
  }
  if (draft.source.trim() !== (original?.source || '')) {
    body.source = draft.source.trim();
  }
  if (draft.categoryId !== (original?.categoryId || '')) {
    body.categoryId = draft.categoryId || null;
  }
  // The server prioritizes tagIds over names. Resolve both old and new names together.
  if (!original || !sameList(draft.tags, (original.tags || []).map(tag => tag.name))) {
    body.tags = draft.tags;
  }
  const related = draft.relations.map((item: Memo) => item.memoId);
  if (!original || !sameList(related, (original.relations || []).map((item: Memo) => item.memoId))) {
    body.relationIds = related;
  }
  const nextLocation = normalizeLocation(draft.location);
  const prevLocation = normalizeLocation(original?.location);
  if (!sameLocation(nextLocation, prevLocation)) {
    body.location = nextLocation ?? null;
  }
  return body;
}

// Match the account's existing vocabulary on device, even without connectivity.
export function flashTags(content: string, recent: Memo[]): string[] {
  const tags: string[] = ['语音闪记'];
  const text = content.toLowerCase();
  if (!text.trim()) return tags;
  for (const note of recent) {
    for (const tag of note.tags || []) {
      const name = tag.name.trim();
      if (name.length >= 2 && text.includes(name.toLowerCase()) && !tags.includes(name)) {
        tags.push(name);
        if (tags.length >= 4) return tags;
      }
    }
  }
  return tags;
}

export interface Transcript {
  text: string;
  content_duration_in_milliseconds?: number;
}

export interface Transcription {
  status: string;
  results?: VoiceResult[];
  errorMessage?: string;
}

interface VoiceResult {
  transcripts: Transcript[];
}

export interface VoiceText {
  text: string;
  seconds: number;
}

export function voiceText(result: Transcription): VoiceText {
  if (result.status !== 'SUCCEEDED') {
    throw new Error(result.errorMessage || '转写未完成，请稍后重试');
  }
  let text = '';
  let duration = 0;
  for (const item of result.results || []) {
    for (const transcript of item.transcripts || []) {
      text += transcript.text || '';
      duration += transcript.content_duration_in_milliseconds || 0;
    }
  }
  return { text: text, seconds: Math.round(duration / 1000) };
}
