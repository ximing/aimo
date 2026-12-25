import type { Attachment, Memo } from '../core/Models';
import { mediaUrl } from '../core/Protocol';

export const MAX_FILES = 9;

// Files from the picker are read-only. Only temporary microphone files belong to this editor.
export class DraftFile {
  readonly key: string;
  uri: string;
  name: string;
  mime: string;
  id: string;
  owned: boolean;
  taskId: string = '';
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
}

export interface MemoWrite {
  content: string;
  source?: string;
  isPublic: boolean;
  type?: string;
  categoryId?: string | null;
  tags?: string[];
  relationIds?: string[];
  attachments?: string[];
}

export function appendRecognized(content: string, text: string): string {
  const addition = text.trim();
  if (!addition) {
    throw new Error('未识别出文字，可重试或手动输入');
  }
  return (content && !content.endsWith('\n') ? content + '\n' : content) + addition;
}

export function checkDraft(draft: EditorValues): void {
  if (!draft.content.trim()) {
    throw new Error('请输入笔记内容');
  }
  const url = draft.source.trim();
  if (url.length > 500 || (url && !/^https?:\/\/[^\s/?#]+([/?#][^\s]*)?$/i.test(url))) {
    throw new Error('来源应为有效的 http 或 https 链接，最长 500 字符');
  }
  if (draft.files.length > MAX_FILES) {
    throw new Error('一篇笔记最多可添加 9 个附件');
  }
}

function sameList(left: string[], right: string[]): boolean {
  return left.length === right.length && left.every((value: string, i: number) => value === right[i]);
}

export function memoWrite(draft: EditorValues, original?: Memo): MemoWrite {
  checkDraft(draft);
  const body: MemoWrite = { content: draft.content.trim(), isPublic: draft.isPublic };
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
  return body;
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
