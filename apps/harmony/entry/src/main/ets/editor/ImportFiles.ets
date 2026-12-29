import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { compressPhoto } from '../core/ImageUtil';
import { DraftFile, fileFromPicker } from './EditorData';

// An incoming Want can contain arbitrary strings. Never interpret plain paths or
// file:///<sandbox> as delegated files, even if our process can read them.
export function externalFile(uri: string): boolean {
  if (typeof uri !== 'string' || uri.length > 8192) return false;
  const match = /^file:\/\/([A-Za-z0-9_.-]+)(\/[^?#]*)/.exec(uri);
  if (!match || /[\x00-\x1f\\]/.test(uri)) return false;
  try {
    const authority = match[1].toLowerCase();
    const path = decodeURIComponent(match[2]);
    if (path.startsWith('//') || /[\x00-\x1f\\]|%[a-fA-F0-9]{2}|(^|\/)\.{1,2}(\/|$)/.test(path)) return false;
    if (authority === 'docs') return path.startsWith('/storage/Users/');
    if (authority === 'media') return /^\/(Photo|Audio|Video|File|image|video|audio|file)\//.test(path);
    // Other providers are reached only by opening their own URI with the OS grant.
    // Do not reduce an authority-bearing URI to its sandbox-relative path.
    return /^[a-z0-9_]+(\.[a-z0-9_]+)+$/.test(authority) && authority !== 'plus.aimo.notes' &&
      !/^\/(data|system|proc|dev|storage|sys|etc)(\/|$)/i.test(path);
  } catch {
    return false;
  }
}

export function storagePath(filesDir: string, name: string): string {
  const suffix = /\.[a-zA-Z0-9]{1,10}$/.exec(name);
  return filesDir + '/aimo-asset-' + util.generateRandomUUID() + (suffix ? suffix[0] : '');
}

export function isManaged(path: string): boolean {
  return /^\/.*\/aimo-asset-[a-fA-F0-9-]{36}(\.[a-zA-Z0-9]{1,10})?$/.test(path);
}

export function disposeImport(file: DraftFile): void {
  if (!file.owned || !isManaged(file.uri)) return;
  const uri = file.uri;
  if (file.uploading) {
    // A cancelled recognition can still be reading this file after queue handoff.
    file.uploading.then(() => unlinkImport(uri), () => unlinkImport(uri));
    return;
  }
  unlinkImport(uri);
}

function unlinkImport(uri: string): void {
  try {
    fs.unlinkSync(uri);
  } catch {
    // The user may already have cleared local data.
  }
}

export function thumbnail(file: DraftFile): string {
  return file.owned && isManaged(file.uri) ? fileUri.getUriFromPath(file.uri) : file.uri;
}

export async function importFile(filesDir: string, uri: string, name: string = '', mime: string = ''): Promise<DraftFile> {
  if (!externalFile(uri)) throw new Error('不支持此文件来源，请从系统文件选择器添加');
  return copySelection(filesDir, uri, name, mime);
}

// Pass picker results only. Native camera pickers can also return private capture URIs.
export async function copySelection(filesDir: string, uri: string, name: string, mime: string): Promise<DraftFile> {
  if (!name) {
    try {
      name = new fileUri.FileUri(uri).name;
    } catch {
      name = '';
    }
  }
  const file = fileFromPicker(uri, name, '附件');
  if (file.mime === 'application/octet-stream' && /^[\w.+-]+\/[\w.+-]+$/.test(mime)) file.mime = mime;
  file.uri = storagePath(filesDir, file.name);
  file.owned = true;
  // Open before the first await, while the temporary drag or share grant is valid.
  try {
    const source = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      if (!fs.statSync(source.fd).isFile()) throw new Error('请选择普通文件');
      await fs.copyFile(source.fd, file.uri);
    } finally {
      fs.closeSync(source);
    }
    if (file.mime.startsWith('image/') && typeof compressPhoto === 'function') {
      try {
        const result = await compressPhoto(file.uri, file.name, file.mime, filesDir);
        if (result.changed) {
          if (result.path !== file.uri) {
            try { fs.unlinkSync(file.uri); } catch {}
          }
          return new DraftFile(result.path, result.name, result.mime, '', true);
        }
      } catch {
        // Fall back to the uncompressed local copy if compression fails.
      }
    }
    return new DraftFile(file.uri, file.name, file.mime, '', true);
  } catch {
    disposeImport(file);
    throw new Error('附件复制失败，请确认读取授权和手机剩余空间');
  }
}
