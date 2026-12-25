import { common } from '@kit.AbilityKit'
import { media } from '@kit.MediaKit'
import { rcp } from '@kit.RemoteCommunicationKit'
import { picker, fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { Attachment } from '../core/Models'
import { mediaUrl } from '../core/Protocol'
import { briefSize } from '../core/Feed'
import { api } from '../core/Api'

@Component
struct Recording {
  url: string = ''
  private player?: media.AVPlayer
  private disposed: boolean = false
  @State private state: string = 'idle'
  @State private time: number = 0
  @State private length: number = 0

  aboutToAppear(): void { this.prepare() }

  aboutToDisappear(): void {
    this.disposed = true
    this.player?.release().catch(() => {})
  }

  private async prepare(): Promise<void> {
    try {
      const player = await media.createAVPlayer()
      if (this.disposed) {
        await player.release()
        return
      }
      this.player = player
      player.on('error', () => { this.state = 'error' })
      player.on('timeUpdate', (value: number) => { this.time = Math.max(0, value) })
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (this.disposed) return
        this.state = state
        if (state === 'initialized') player.prepare().catch(() => { this.state = 'error' })
        if (state === 'prepared') {
          this.length = player.duration
          player.play().catch(() => { this.state = 'error' })
        }
      })
      player.url = this.url
    } catch (_) {
      this.state = 'error'
    }
  }

  private toggle(): void {
    const player = this.player
    if (!player) return
    if (this.state === 'playing') player.pause().catch(() => {})
    else if (this.state === 'paused' || this.state === 'completed') player.play().catch(() => {})
  }

  build() {
    Column({ space: 18 }) {
      Image($r('app.media.ic_mic')).width(58).height(58)
      if (this.state === 'error') {
        Text('无法播放，请重新打开或保存文件').fontColor(Color.White)
      } else {
        Text(Math.floor(this.time / 1000) + ' 秒 / ' + Math.max(0, Math.round(this.length / 1000)) + ' 秒')
          .fontColor(Color.White)
        Slider({ value: this.time, min: 0, max: Math.max(this.length, 1) })
          .onChange((value: number, mode: SliderChangeMode) => {
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.player?.seek(value)
          }).selectedColor($r('app.color.accent'))
        Button(this.state === 'playing' ? '暂停' : '播放').backgroundColor($r('app.color.accent'))
          .onClick(() => this.toggle())
      }
    }.padding(24).width('100%').constraintSize({ maxWidth: 472 })
  }
}

@Component
struct Photo {
  url: string = ''
  @State private zoom: number = 1
  @State private x: number = 0
  @State private y: number = 0
  private startZoom: number = 1
  private lastX: number = 0
  private lastY: number = 0
  private areaWidth: number = 0
  private areaHeight: number = 0
  @State private failed: boolean = false

  private clamp(value: number, size: number): number {
    const limit = (this.zoom - 1) * size / 2
    return Math.max(-limit, Math.min(limit, value))
  }

  build() {
    Stack() {
      if (this.failed) {
        Text('无法显示原图，请重新打开或保存文件').fontColor(Color.White)
      } else {
        Image(this.url).width('100%').height('100%').objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom }).translate({ x: this.x, y: this.y })
          .onError(() => this.failed = true)
      }
    }.width('100%').height('100%').clip(true)
    .onAreaChange((before: Area, now: Area) => {
      this.areaWidth = Number(now.width)
      this.areaHeight = Number(now.height)
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      TapGesture({ count: 2 }).onAction(() => {
        this.zoom = this.zoom === 1 ? 2 : 1
        this.x = this.y = 0
      }),
      PinchGesture().onActionStart(() => { this.startZoom = this.zoom })
        .onActionUpdate((event: GestureEvent) => {
          this.zoom = Math.min(5, Math.max(1, this.startZoom * event.scale))
          this.x = this.clamp(this.x, this.areaWidth)
          this.y = this.clamp(this.y, this.areaHeight)
        }),
      PanGesture().onActionStart(() => {
        this.lastX = this.x
        this.lastY = this.y
      }).onActionUpdate((event: GestureEvent) => {
        this.x = this.clamp(this.lastX + event.offsetX, this.areaWidth)
        this.y = this.clamp(this.lastY + event.offsetY, this.areaHeight)
      })
    ))
  }
}

export class ViewerController {
  back: () => void = () => {}
}

@Component
export struct Viewer {
  files: Attachment[] = []
  initial: number = 0
  onClose: () => void = () => {}
  controller: ViewerController = new ViewerController()
  @State private index: number = 0
  @State private url: string = ''
  @State private failed: boolean = false
  @State private saving: boolean = false
  private readonly video: VideoController = new VideoController()
  private full: boolean = false
  private version: number = 0
  private active: boolean = true

  aboutToAppear(): void {
    this.controller.back = () => {
      if (this.full) this.video.exitFullscreen()
      else this.onClose()
    }
    this.open(this.initial)
  }

  aboutToDisappear(): void {
    this.active = false
    this.version++
    this.controller.back = () => {}
  }

  private async open(index: number): Promise<void> {
    const version = ++this.version
    this.index = index
    this.url = ''
    this.failed = false
    const file = this.files[index]
    // Signed media URLs in old list rows can expire while reading another note.
    let url = file.url
    try {
      const current = await api.get<Attachment>('/attachments/' + encodeURIComponent(file.attachmentId))
      if (current?.url) url = current.url
    } catch (_) {}
    if (version !== this.version) return
    this.url = mediaUrl(url)
    this.failed = !this.url
  }

  private async save(): Promise<void> {
    if (this.saving || !this.url) return
    this.saving = true
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const cache = context.cacheDir + '/aimo-view-' + util.generateRandomUUID()
    const file = this.files[this.index]
    let session: rcp.Session | undefined = undefined
    try {
      session = rcp.createSession()
      const dest: rcp.DownloadToFile = { kind: 'file', file: cache }
      const response = await session.get(this.url, dest)
      if (!this.active) return
      if (response.statusCode !== 200) throw new Error()
      const uris = await new picker.DocumentViewPicker(context).save({
        newFileNames: [file.filename.replace(/[\\/]/g, '_')]
      })
      if (!uris.length || !this.active) return
      const output = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
      try {
        await fs.copyFile(cache, output.fd)
      } finally {
        await fs.close(output)
      }
      this.getUIContext().getPromptAction().showToast({ message: '已保存' })
    } catch (_) {
      try {
        if (this.active) this.getUIContext().getPromptAction().showToast({ message: '未能保存附件' })
      } catch (_) {}
    } finally {
      this.saving = false
      session?.close()
      try { await fs.unlink(cache) } catch (_) {}
    }
  }

  @Builder
  displayFile(item: Attachment) {
    if (this.failed) {
      Button('重新加载').onClick(() => this.open(this.index))
    } else if (!this.url) {
      LoadingProgress().color(Color.White).width(34).height(34)
    } else if (item.type.startsWith('image/')) {
      Photo({ url: this.url })
    } else if (item.type.startsWith('video/')) {
      Video({ src: this.url, controller: this.video }).autoPlay(true).controls(true)
        .width('100%').height('100%').objectFit(ImageFit.Contain)
        .onFullscreenChange((event) => { this.full = event.fullscreen })
        .onError(() => { this.failed = true })
    } else if (item.type.startsWith('audio/')) {
      Recording({ url: this.url })
    } else {
      Text(item.filename + '\n' + briefSize(item.size)).textAlign(TextAlign.Center).padding(18).fontColor(Color.White)
    }
  }

  build() {
    Column() {
      Row() {
        Button('关闭').fontColor(Color.White).backgroundColor(Color.Transparent).onClick(this.onClose)
        Text((this.index + 1) + ' / ' + this.files.length).fontColor(Color.White).layoutWeight(1).textAlign(TextAlign.Center)
        Button(this.saving ? '保存中' : '保存').fontColor(Color.White).backgroundColor(Color.Transparent)
          .enabled(this.url.length > 0 && !this.saving).onClick(() => this.save())
      }.width('100%').height(54)
      Stack() {
        this.displayFile(this.files[this.index])
      }.width('100%').layoutWeight(1)
      Row() {
        Button('上一项').backgroundColor('#30423D').enabled(this.index > 0 && !this.saving)
          .onClick(() => this.open(this.index - 1))
        Blank()
        Button('下一项').backgroundColor('#30423D').enabled(this.index < this.files.length - 1 && !this.saving)
          .onClick(() => this.open(this.index + 1))
      }.padding(14).width('100%').visibility(this.files.length > 1 ? Visibility.Visible : Visibility.None)
    }.width('100%').height('100%').backgroundColor('#0B1110')
  }
}
