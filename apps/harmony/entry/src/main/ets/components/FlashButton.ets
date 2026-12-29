import { common } from '@kit.AbilityKit'
import { audioPlayer } from '../core/AudioPlayer'
import { offline } from '../core/Offline'
import { memCache } from '../core/Cache'
import { FlashCapture, FLASH_SECONDS } from '../editor/FlashCapture'
import { MemoFilter } from '../core/Models'
import { DraftFile, EditorValues, flashTags } from '../editor/EditorData'
import { discardRecording } from '../editor/EditorMedia'

@Component
export struct FlashButton {
  @Prop uid: string = ''
  onTap: () => void = () => {}
  onQueued: () => void = () => {}
  @StorageProp('appInBackground') @Watch('backgroundChanged') private inBackground: boolean = false
  @State private phase: string = ''
  @State private seconds: number = 0
  @State private cancel: boolean = false
  private live: boolean = true
  private holding: boolean = false
  private consumed: boolean = false
  private timer: number = -1
  private clock: number = -1
  private capture?: FlashCapture
  private text: string = ''
  private owner: string = ''
  private session: number = -1

  private current(): boolean {
    return this.live && this.uid === this.owner && this.session === memCache.epoch()
  }

  private toast(message: string): void {
    try {
      if (this.current()) this.getUIContext().getPromptAction().showToast({ message: message })
    } catch (_) {}
  }

  private async start(): Promise<void> {
    if (!this.holding || !this.live || this.phase || this.inBackground) return
    this.consumed = true
    this.owner = this.uid
    this.session = memCache.epoch()
    this.phase = '准备中'
    this.text = ''
    audioPlayer.pause()
    const capture = new FlashCapture()
    this.capture = capture
    try {
      await capture.start(this.getUIContext().getHostContext() as common.UIAbilityContext,
        () => this.holding && this.current() && !this.inBackground, () => this.release(false))
      if (!this.holding || !this.current() || this.inBackground) throw new Error('请重新按住录音')
      this.phase = '录音'
      this.seconds = 0
      this.clock = setInterval(() => {
        this.seconds++
        if (this.seconds >= FLASH_SECONDS) this.release(!this.cancel)
      }, 1000)
    } catch (err) {
      await capture.finish(false)
      this.capture = undefined
      this.phase = ''
      this.toast((err as Error).message || '录音未能启动')
    }
  }

  private async release(keep: boolean): Promise<void> {
    clearTimeout(this.timer)
    this.holding = false
    if (!this.capture || this.phase !== '录音') return
    clearInterval(this.clock)
    this.phase = '保存中'
    try {
      this.text = await this.capture.finish(keep)
    } catch (err) {
      this.toast((err as Error).message)
      keep = false
    }
    if (keep && this.current()) {
      await this.save()
    } else {
      this.capture = undefined
      this.phase = ''
    }
  }

  private async save(): Promise<void> {
    if (!this.capture || !this.current()) return
    this.phase = '保存中'
    let clip: DraftFile | undefined
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      clip = await this.capture.write(context.filesDir)
      const values: EditorValues = {
        content: this.text, files: [clip], isPublic: false, source: '', categoryId: '', relations: [],
        tags: flashTags(this.text, offline.list(new MemoFilter()))
      }
      await offline.save(this.owner, values, undefined, () => this.current())
    } catch (_) {
      this.phase = '重试保存'
      this.toast('闪记未保存，请留在此页，检查空间和待同步队列后重试')
      return
    } finally {
      if (clip) await discardRecording(clip)
    }
    this.capture = undefined
    this.phase = ''
    if (this.current()) {
      this.toast(this.text ? '闪记已存本机' : '未识别出文字，已保留原录音')
      this.onQueued()
    }
  }

  private backgroundChanged(): void {
    if (this.inBackground) this.release(false)
  }

  aboutToDisappear(): void {
    this.live = false
    this.release(false)
    clearInterval(this.clock)
  }

  private touch(event: TouchEvent): void {
    if (event.type === TouchType.Down && !this.phase && !this.holding) {
      this.cancel = false
      this.consumed = false
      this.holding = true
      this.timer = setTimeout(() => this.start(), 300)
    } else if (event.type === TouchType.Move && this.holding && event.touches.length) {
      this.cancel = event.touches[0].y < -40
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.release(event.type === TouchType.Up && !this.cancel)
    }
  }

  build() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.mic')).fontSize(19)
          .fontColor([this.phase ? Color.White : $r('app.color.ink_secondary')])
        Text(this.phase === '录音' ? (this.cancel ? '松开取消' : this.seconds + ' 秒') : this.phase || '按住闪记')
          .fontSize(12).fontWeight(FontWeight.Medium).maxLines(1)
          .fontColor(this.phase ? Color.White : $r('app.color.ink_secondary'))
      }
    }
    .height(40)
    .padding({ left: 6, right: 6 })
    .backgroundColor(this.phase ? $r('app.color.accent') : Color.Transparent)
    .accessibilityText('轻点录音，按住闪记，松开私密保存，上滑取消')
    .onTouch((event: TouchEvent) => this.touch(event))
    .onClick(() => {
      if (this.phase === '重试保存') this.save()
      else if (!this.phase && !this.consumed) this.onTap()
    })
  }
}
