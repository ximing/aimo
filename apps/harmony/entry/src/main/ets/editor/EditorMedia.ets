import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import type { media } from '@kit.MediaKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { storagePath } from './ImportFiles';
import { DraftFile, fileFromPicker } from './EditorData';

function selectedFile(uri: string, fallback: string): DraftFile {
  let name = '';
  try {
    name = new fileUri.FileUri(uri).name;
  } catch {
    // A picker may grant access to the URI but omit display metadata.
  }
  return fileFromPicker(uri, name, fallback);
}

export async function pickFiles(context: common.UIAbilityContext, mode: string, limit: number): Promise<DraftFile[]> {
  if (mode === 'camera' || mode === 'scan') {
    const types = [cameraPicker.PickerMediaType.PHOTO];
    if (mode === 'camera') {
      types.push(cameraPicker.PickerMediaType.VIDEO);
    }
    const capture = await cameraPicker.pick(context, types, {
      cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
    });
    if (capture.resultCode !== 0 || !capture.resultUri) {
      return [];
    }
    const ext = capture.mediaType === cameraPicker.PickerMediaType.VIDEO ? '.mp4' : '.jpg';
    return [selectedFile(capture.resultUri, 'camera-' + Date.now() + ext)];
  }
  if (mode === 'ocr-pdf') {
    const documents = await new picker.DocumentViewPicker(context).select({
      maxSelectNumber: 1,
      fileSuffixFilters: ['.pdf']
    });
    return documents.map((uri: string) => selectedFile(uri, 'document-' + Date.now() + '.pdf'));
  }
  if (mode === 'file') {
    const documents = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: limit });
    return documents.map((uri: string) => selectedFile(uri, 'file'));
  }
  const gallery = new photoAccessHelper.PhotoViewPicker();
  try {
    const result = await gallery.select({
      maxSelectNumber: mode === 'ocr' ? 1 : limit,
      MIMEType: mode === 'ocr' ? photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE :
        photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE
    });
    return result.photoUris.map((uri: string) => selectedFile(uri, 'photo-' + Date.now() + '.jpg'));
  } catch (error) {
    if (/cancel/i.test((error as Error).message || '')) {
      return [];
    }
    throw new Error('无法读取相册');
  }
}

export async function discardRecording(clip: DraftFile): Promise<void> {
  if (clip.owned) {
    try {
      await fileIo.unlink(clip.uri);
    } catch {
      // A previously evicted cache entry needs no further cleanup.
    }
  }
}

export async function requestMicrophone(context: common.UIAbilityContext): Promise<void> {
  let granted = false;
  try {
    const access = await abilityAccessCtrl.createAtManager()
      .requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
    granted = access.authResults[0] === 0;
  } catch {
    throw new Error('无法请求麦克风权限');
  }
  if (!granted) {
    throw new Error('未获得麦克风权限，请在系统设置中为 Aimo 开启');
  }
}

// One capture per instance. Teardown takes ownership before awaiting native calls,
// so backgrounding, interruption and user taps cannot close the same fd twice.
export class VoiceCapture {
  private recorder?: media.AVRecorder;
  private handle?: fileIo.File;
  private clip?: DraftFile;

  async start(context: common.UIAbilityContext, active: () => boolean, interrupted: () => void): Promise<void> {
    if (!canIUse('SystemCapability.Multimedia.Media.Core') ||
      !canIUse('SystemCapability.Multimedia.Media.AVRecorder')) {
      throw new Error('当前设备不支持录音');
    }
    await requestMicrophone(context);
    if (!active()) {
      throw new Error('已取消录音');
    }
    try {
      const kit = await import('@ohos.multimedia.media');
      if (!active()) {
        throw new Error('已取消录音');
      }
      const name = 'voice-' + Date.now() + '.m4a';
      const path = storagePath(context.filesDir, name);
      this.clip = new DraftFile(path, name, 'audio/mp4', '', true);
      this.handle = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
      const recorder = await kit.default.createAVRecorder();
      this.recorder = recorder;
      if (!active()) {
        throw new Error('已取消录音');
      }
      recorder.on('error', () => {
        if (this.recorder === recorder) {
          interrupted();
        }
      });
      recorder.on('stateChange', (state: media.AVRecorderState) => {
        if (this.recorder === recorder && (state === 'paused' || state === 'stopped' || state === 'error')) {
          interrupted();
        }
      });
      const config: media.AVRecorderConfig = {
        audioSourceType: kit.default.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: {
          audioBitrate: 64000,
          audioChannels: 1,
          audioCodec: kit.default.CodecMimeType.AUDIO_AAC,
          audioSampleRate: 44100,
          fileFormat: kit.default.ContainerFormatType.CFT_MPEG_4A
        },
        url: 'fd://' + this.handle.fd
      };
      // API 26 only marks the callback overload with the unambiguous microphone permission.
      await new Promise<void>((resolve, reject) => {
        recorder.prepare(config, (error) => {
          if (error) {
            reject(error);
          } else {
            resolve();
          }
        });
      });
      if (!active() || this.recorder !== recorder) {
        throw new Error('已取消录音');
      }
      await recorder.start();
    } catch {
      await this.finish(false);
      throw new Error(active() ? '录音未能启动，请检查麦克风和存储空间' : '已取消录音');
    }
  }

  async finish(keep: boolean): Promise<DraftFile | undefined> {
    const recorder = this.recorder;
    const handle = this.handle;
    const clip = this.clip;
    this.recorder = undefined;
    this.handle = undefined;
    this.clip = undefined;
    let completed = false;
    if (recorder) {
      try {
        if (recorder.state === 'started' || recorder.state === 'paused') {
          await recorder.stop();
          completed = true;
        } else if (recorder.state === 'stopped') {
          completed = true;
        }
      } catch {
        completed = false;
      } finally {
        await recorder.release().catch(() => {});
      }
    }
    if (handle) {
      await fileIo.close(handle).catch(() => {});
    }
    if (clip) {
      if (keep && completed) {
        return clip;
      }
      await discardRecording(clip);
    }
    return undefined;
  }
}
