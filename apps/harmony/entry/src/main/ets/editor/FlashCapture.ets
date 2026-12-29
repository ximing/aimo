import { common } from '@kit.AbilityKit'
import type { audio } from '@kit.AudioKit'
import { fileIo } from '@kit.CoreFileKit'
import { speechRecognizer } from '@kit.CoreSpeechKit'
import { DraftFile } from './EditorData'
import { requestMicrophone } from './EditorMedia'
import { storagePath } from './ImportFiles'

const FRAME = 640 // 20 ms of mono 16-bit PCM at 16 kHz
const RATE = 32000
export const FLASH_SECONDS = 60

// Keep one bounded copy of the original recording, including when ASR is unavailable.
export class VoiceBuffer {
  private data: Uint8Array = new Uint8Array(RATE * FLASH_SECONDS + 44)
  size: number = 0

  append(chunk: ArrayBuffer): void {
    const count = Math.min(chunk.byteLength, this.data.length - 44 - this.size)
    this.data.set(new Uint8Array(chunk, 0, count), 44 + this.size)
    this.size += count
  }

  frame(offset: number): Uint8Array {
    return this.data.slice(44 + offset, 44 + offset + FRAME)
  }

  wave(): ArrayBuffer {
    const header = new DataView(this.data.buffer)
    header.setUint32(0, 0x52494646) // RIFF
    header.setUint32(4, 36 + this.size, true)
    header.setUint32(8, 0x57415645) // WAVE
    header.setUint32(12, 0x666d7420) // fmt
    header.setUint32(16, 16, true)
    header.setUint16(20, 1, true)
    header.setUint16(22, 1, true)
    header.setUint32(24, RATE / 2, true)
    header.setUint32(28, RATE, true)
    header.setUint16(32, 2, true)
    header.setUint16(34, 16, true)
    header.setUint32(36, 0x64617461) // data
    header.setUint32(40, this.size, true)
    return this.data.buffer.slice(0, this.size + 44)
  }
}

export class FlashCapture {
  private samples: VoiceBuffer = new VoiceBuffer()
  private mic?: audio.AudioCapturer
  private engine?: speechRecognizer.SpeechRecognitionEngine
  private id: string = 'flash_' + Date.now()
  private sent: number = 0
  private ready: boolean = false
  private ended: boolean = false
  private clauses: string[] = []
  private partial: string = ''
  private wake?: () => void

  private complete(): void {
    this.ready = false
    this.ended = true
    this.wake?.()
  }

  private async recognize(): Promise<void> {
    if (!canIUse('SystemCapability.AI.SpeechRecognizer')) return
    try {
      const engine = await speechRecognizer.createEngine({
        language: 'zh-CN', online: 1, extraParams: { 'recognizerMode': 'long' }
      })
      if (this.ended) {
        engine.shutdown()
        return
      }
      this.engine = engine
      const listener: speechRecognizer.RecognitionListener = {
        onStart: (id: string) => {
          if (id === this.id && !this.ended) this.ready = true
        },
        onEvent: (_id: string, _code: number, _message: string) => {},
        onResult: (id: string, result: speechRecognizer.SpeechRecognitionResult) => {
          if (id !== this.id || this.ended) return
          this.partial = result.result.trim()
          if (result.isFinal || result.isLast) {
            if (this.partial) this.clauses.push(this.partial)
            this.partial = ''
          }
        },
        onComplete: (id: string) => { if (id === this.id) this.complete() },
        onError: (id: string) => { if (id === this.id) this.complete() }
      }
      engine.setListener(listener)
      engine.startListening({
        sessionId: this.id,
        audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 },
        extraParams: { 'recognitionMode': 1 }
      })
    } catch (_) {
      this.complete()
    }
  }

  private feed(): void {
    if (!this.ready || !this.engine) return
    try {
      while (this.sent + FRAME <= this.samples.size) {
        this.engine.writeAudio(this.id, this.samples.frame(this.sent))
        this.sent += FRAME
      }
    } catch (_) {
      this.complete()
    }
  }

  async start(context: common.UIAbilityContext, active: () => boolean, interrupted: () => void): Promise<void> {
    if (!canIUse('SystemCapability.Multimedia.Audio.Capturer')) throw new Error('当前设备不支持闪记')
    await requestMicrophone(context)
    if (!active()) throw new Error('请重新按住录音')
    // An absent language model must not prevent recording.
    this.recognize()
    try {
      const kit = await import('@ohos.multimedia.audio')
      const options: audio.AudioCapturerOptions = {
        streamInfo: { samplingRate: kit.default.AudioSamplingRate.SAMPLE_RATE_16000, channels: kit.default.AudioChannel.CHANNEL_1,
          sampleFormat: kit.default.AudioSampleFormat.SAMPLE_FORMAT_S16LE, encodingType: kit.default.AudioEncodingType.ENCODING_TYPE_RAW },
        capturerInfo: { source: kit.default.SourceType.SOURCE_TYPE_MIC, capturerFlags: 0 }
      }
      const mic = await kit.default.createAudioCapturer(options)
      this.mic = mic
      if (!active()) throw new Error('已取消录音')
      mic.on('audioInterrupt', () => { if (this.mic === mic) interrupted() })
      mic.on('readData', (pcm: ArrayBuffer) => {
        if (this.mic !== mic) return
        this.samples.append(pcm)
        this.feed()
      })
      await mic.start()
    } catch (_) {
      throw new Error('无法开始录音，请重新按住闪记')
    }
  }

  async finish(keep: boolean): Promise<string> {
    const mic = this.mic
    this.mic = undefined
    if (mic) {
      await mic.stop().catch(() => {})
      await mic.release().catch(() => {})
    }
    const engine = this.engine
    try {
      if (keep && this.ready && engine) {
        this.feed()
        await new Promise<void>((resolve) => {
          const timeout = setTimeout(() => resolve(), 1300)
          this.wake = () => { clearTimeout(timeout); resolve() }
          engine.finish(this.id)
        })
      }
    } catch (_) {
      // Retain the audio even if the on-device engine stopped early.
    } finally {
      this.complete()
      this.wake = undefined
      try { engine?.shutdown() } catch (_) {}
    }
    if (!keep) return ''
    if (this.samples.size < RATE / 4) throw new Error('录音太短，请按住说话')
    if (this.partial) this.clauses.push(this.partial)
    return this.clauses.join('\n')
  }

  async write(dir: string): Promise<DraftFile> {
    const name = '闪记-' + Date.now() + '.wav'
    const path = storagePath(dir, name)
    const data = this.samples.wave()
    try {
      const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY)
      try {
        if (await fileIo.write(file.fd, data) !== data.byteLength) throw new Error('录音写入不完整')
      } finally {
        await fileIo.close(file)
      }
    } catch (err) {
      await fileIo.unlink(path).catch(() => {})
      throw err as Error
    }
    return new DraftFile(path, name, 'audio/wav', '', true)
  }
}
