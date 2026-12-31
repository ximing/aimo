import { api } from '../core/Api';
import { offline } from '../core/Offline';
import type { Attachment, Memo } from '../core/Models';
import { mediaUrl } from '../core/Protocol';
import { DraftFile, fileRequestId, memoWrite, voiceText } from './EditorData';
import type { EditorValues, Transcription } from './EditorData';
import { normalizeLocation } from './LocationData';

interface Upload {
  attachment: Attachment;
}

interface WriteResult {
  memo: Memo;
}

interface OcrResult {
  texts: string[];
}

interface OcrRequest {
  files: string[];
}

interface VoiceRequest {
  fileUrls: string[];
  languageHints: string[];
}

interface VoiceStatus {
  taskId: string;
  status: string;
  message?: string;
}

interface DurationUpdate {
  properties: Duration;
}

interface Duration {
  duration: number;
}

function ensureActive(active: () => boolean): void {
  if (!active()) {
    throw new Error('已取消');
  }
}

// Keep successful IDs on the draft when later uploads, recognition or the final write fail.
async function uploadFile(file: DraftFile): Promise<string> {
  const result = await api.upload<Upload>('/attachments/upload', file.uri, file.name, file.mime, 'file', fileRequestId(file));
  if (!result.attachment?.attachmentId) {
    throw new Error('附件未能上传，请重试');
  }
  return result.attachment.attachmentId;
}

async function ensureUploaded(file: DraftFile, active: () => boolean): Promise<void> {
  ensureActive(active);
  if (!file.id) {
    const pending: Promise<string> = file.uploading ?? uploadFile(file);
    file.uploading = pending;
    try {
      file.id = await pending;
    } finally {
      file.uploading = undefined;
    }
    ensureActive(active);
  }
}

export async function saveDraft(values: EditorValues, original: Memo | undefined, active: () => boolean,
  uid: string = '', onQueued?: () => void, draftId?: string): Promise<Memo> {
  if (uid) return offline.save(uid, values, original, active, onQueued, draftId);
  for (const file of values.files) {
    await ensureUploaded(file, active);
  }
  ensureActive(active);
  const body = memoWrite(values, original);
  const saved = original ?
    await api.put<WriteResult>('/memos/' + encodeURIComponent(original.memoId), body) :
    await api.post<WriteResult>('/memos', body);
  // PUT omits source in the response. POST may omit newly created relations.
  saved.memo.source = values.source.trim();
  const nextLocation = normalizeLocation(values.location);
  if (saved.memo.location === undefined && nextLocation) {
    saved.memo.location = nextLocation;
  }
  if (!original && values.relations.length > 0 && !saved.memo.relations) {
    saved.memo.relations = values.relations;
  }
  return saved.memo;
}

async function attachmentUrl(file: DraftFile, active: () => boolean): Promise<string> {
  await ensureUploaded(file, active);
  ensureActive(active);
  const detail = await api.get<Attachment>('/attachments/' + encodeURIComponent(file.id));
  ensureActive(active);
  const url = mediaUrl(detail.url);
  if (!url) {
    throw new Error('附件暂无访问链接，请稍后重试');
  }
  return url;
}

export async function recognizeImage(file: DraftFile, active: () => boolean): Promise<string> {
  const url = await attachmentUrl(file, active);
  ensureActive(active);
  const request: OcrRequest = { files: [url] };
  const result = await api.post<OcrResult>('/ocr/parse', request);
  return result.texts.join('\n');
}

async function submitVoice(url: string): Promise<string> {
  const request: VoiceRequest = { fileUrls: [url], languageHints: ['zh', 'en'] };
  const submitted = await api.post<VoiceStatus>('/asr/transcribe', request);
  if (!submitted.taskId || submitted.status === 'FAILED') {
    throw new Error(submitted.message || '转写任务提交失败');
  }
  return submitted.taskId;
}

export async function transcribe(file: DraftFile, active: () => boolean): Promise<string> {
  // Reuse a pending task after a cancellation, timeout or transient network error.
  if (!file.taskId) {
    const url = await attachmentUrl(file, active);
    ensureActive(active);
    if (!file.taskId) {
      const pending: Promise<string> = file.submitting ?? submitVoice(url);
      file.submitting = pending;
      try {
        file.taskId = await pending;
      } finally {
        file.submitting = undefined;
      }
    }
  }
  const task = encodeURIComponent(file.taskId);
  for (let attempt = 0; attempt < 30; attempt++) {
    ensureActive(active);
    const status = await api.get<VoiceStatus>('/asr/task/' + task);
    ensureActive(active);
    if (status.status === 'FAILED') {
      file.taskId = '';
      throw new Error(status.message || '转写失败，可点附件旁的转写按钮重试');
    }
    if (status.status === 'SUCCEEDED') {
      const result = await api.get<Transcription>('/asr/result/' + task);
      ensureActive(active);
      file.taskId = '';
      const voice = voiceText(result);
      if (voice.seconds > 0) {
        const change: DurationUpdate = { properties: { duration: voice.seconds } };
        // A missing duration should never hide a successful transcription.
        api.patch<Object>('/attachments/' + encodeURIComponent(file.id) + '/properties', change).catch(() => {});
      }
      return voice.text;
    }
    await new Promise<void>((resolve) => {
      setTimeout(() => resolve(), 2000);
    });
  }
  throw new Error('转写仍在进行，可稍后点转写继续查询，或直接保存录音');
}
