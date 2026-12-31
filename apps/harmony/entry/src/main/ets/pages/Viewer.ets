import { common } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import type { media } from '@kit.MediaKit'
import { picker, fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { Attachment } from '../core/Models'
import { mediaUrl } from '../core/Protocol'
import { briefSize } from '../core/Feed'
import { api, DownloadHandle, RequestCanceled } from '../core/Api'
import { audioPlayer, createAudioPlayer } from '../core/AudioPlayer'
import { paintChrome, resourceColor } from '../design/Chrome'
import { ARadius, ASize, formatClock } from '../design/Tokens'

@Component
struct Recording {
  url: string = ''
  filename: string = ''
  onErrorRefresh: () => void = () => {}
  private player?: media.AVPlayer
  private disposed: boolean = false
  private wantsPlayback: boolean = true
  @State private state: string = 'idle'
  @State private time: number = 0
  @State private length: number = 0
  @StorageProp('appBackground') @Watch('onAppBackground') private backgroundAt: number = 0
  @StorageProp('appInBackground') private inBackground: boolean = false

  aboutToAppear(): void {
    this.wantsPlayback = !this.inBackground
    this.prepare()
  }

  aboutToDisappear(): void {
    this.disposed = true
    this.wantsPlayback = false
    this.player?.release().catch(() => {})
    this.player = undefined
  }

  private onAppBackground(): void {
    this.wantsPlayback = false
    if (this.state === 'playing' || this.player?.state === 'playing') {
      this.player?.pause().catch(() => {})
    }
  }

  private async prepare(): Promise<void> {
    try {
      const player = await createAudioPlayer()
      if (!player) {
        if (!this.disposed) this.state = 'error'
        return
      }
      if (this.disposed) {
        await player.release()
        return
      }
      this.player = player
      player.on('error', () => {
        if (this.disposed || this.player !== player) return
        this.state = 'error'
        if (this.wantsPlayback && !this.inBackground) this.onErrorRefresh()
      })
      player.on('timeUpdate', (value: number) => {
        if (!this.disposed && this.player === player) this.time = Math.max(0, value)
      })
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (this.disposed || this.player !== player) return
        this.state = state
        if (state === 'initialized') player.prepare().catch(() => {
          if (!this.disposed && this.player === player) this.state = 'error'
        })
        if (state === 'prepared') {
          this.length = player.duration
          if (this.wantsPlayback && !this.inBackground) player.play().catch(() => {
            if (!this.disposed && this.player === player) this.state = 'error'
          })
        } else if (state === 'playing' && (!this.wantsPlayback || this.inBackground)) {
          // The native play operation may complete after the background notification.
          player.pause().catch(() => {})
        }
      })
      player.url = this.url
    } catch (_) {
      if (!this.disposed) this.state = 'error'
    }
  }

  private toggle(): void {
    const player = this.player
    if (!player || this.disposed || this.inBackground) return
    if (this.state === 'playing') {
      this.wantsPlayback = false
      player.pause().catch(() => {})
    } else if (this.state === 'prepared' || this.state === 'paused' || this.state === 'completed') {
      this.wantsPlayback = true
      player.play().catch(() => {})
    }
  }

  build() {
    Column({ space: 18 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.mic')).fontSize(28).fontColor([Color.White])
      }
      .width(68)
      .height(68)
      .borderRadius(34)
      .backgroundColor('#24FFFFFF')

      if (this.filename) {
        Text(this.filename)
          .fontSize(14)
          .fontColor('#CCFFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (this.state === 'error') {
        Text('无法播放，请重新打开或保存文件').fontSize(14).fontColor('#FCA5A5')
      } else {
        Column({ space: 6 }) {
          Slider({ value: this.time, min: 0, max: Math.max(this.length, 1) })
            .trackColor('#38FFFFFF')
            .selectedColor($r('app.color.accent'))
            .blockColor(Color.White)
            .onChange((value: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.player?.seek(value)
            })
          Row() {
            Text(formatClock(this.time)).fontSize(12).fontColor('#B3FFFFFF')
            Blank()
            Text(formatClock(this.length)).fontSize(12).fontColor('#B3FFFFFF')
          }.width('100%').padding({ left: 4, right: 4 })
        }.width('100%')

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(this.state === 'playing' ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
            .fontSize(20)
            .fontColor([Color.White])
        }
        .width(56)
        .height(56)
        .padding(0)
        .backgroundColor($r('app.color.accent'))
        .accessibilityText(this.state === 'playing' ? '暂停' : '播放')
        .onClick(() => this.toggle())
      }
    }
    .padding(24)
    .width('88%')
    .constraintSize({ maxWidth: 420 })
    .backgroundColor('#1A2024')
    .borderRadius(ARadius.xl)
    .border({ width: 0.8, color: '#24FFFFFF' })
  }
}

@Component
struct VideoSlide {
  @Prop url: string = ''
  @Prop @Watch('onActiveChange') active: boolean = true
  @StorageProp('appBackground') @Watch('onAppBackground') private backgroundAt: number = 0
  onErrorRefresh: () => void = () => {}
  onFullscreenChange: (full: boolean, exit: () => void) => void = () => {}
  private readonly controller: VideoController = new VideoController()
  private full: boolean = false
  private readonly exitAction: () => void = () => {
    this.controller.exitFullscreen()
  }

  aboutToDisappear(): void {
    if (this.full) {
      this.controller.exitFullscreen()
      this.full = false
      this.onFullscreenChange(false, this.exitAction)
    }
    this.controller.pause()
  }

  private onActiveChange(): void {
    if (!this.active) {
      if (this.full) {
        this.controller.exitFullscreen()
        this.full = false
        this.onFullscreenChange(false, this.exitAction)
      }
      this.controller.pause()
    } else {
      this.controller.start()
    }
  }

  private onAppBackground(): void {
    if (this.full) {
      this.controller.exitFullscreen()
      this.full = false
      this.onFullscreenChange(false, this.exitAction)
    }
    this.controller.pause()
  }

  build() {
    Video({ src: this.url, controller: this.controller })
      .autoPlay(this.active)
      .controls(true)
      .width('100%')
      .height('100%')
      .objectFit(ImageFit.Contain)
      .onFullscreenChange((event) => {
        this.full = event.fullscreen
        this.onFullscreenChange(event.fullscreen, this.exitAction)
      })
      .onError(() => { this.onErrorRefresh() })
  }
}

@Component
struct Photo {
  @Prop url: string = ''
  @Prop @Watch('onActiveChange') active: boolean = true
  onSwipeLock: (locked: boolean) => void = () => {}
  onErrorRefresh: () => void = () => {}
  @State private zoom: number = 1
  @State private x: number = 0
  @State private y: number = 0
  private startZoom: number = 1
  private lastX: number = 0
  private lastY: number = 0
  private areaWidth: number = 0
  private areaHeight: number = 0
  private imgWidth: number = 0
  private imgHeight: number = 0

  aboutToDisappear(): void {
    this.onSwipeLock(false)
  }

  private onActiveChange(): void {
    if (!this.active && (this.zoom !== 1 || this.x !== 0 || this.y !== 0)) {
      this.zoom = 1
      this.x = 0
      this.y = 0
    }
  }

  private fittedWidth(): number {
    if (this.areaWidth <= 0 || this.areaHeight <= 0) return 0
    if (this.imgWidth <= 0 || this.imgHeight <= 0) return this.areaWidth
    const imgRatio = this.imgWidth / this.imgHeight
    const areaRatio = this.areaWidth / this.areaHeight
    return imgRatio >= areaRatio ? this.areaWidth : this.areaHeight * imgRatio
  }

  private fittedHeight(): number {
    if (this.areaWidth <= 0 || this.areaHeight <= 0) return 0
    if (this.imgWidth <= 0 || this.imgHeight <= 0) return this.areaHeight
    const imgRatio = this.imgWidth / this.imgHeight
    const areaRatio = this.areaWidth / this.areaHeight
    return imgRatio >= areaRatio ? this.areaWidth / imgRatio : this.areaHeight
  }

  private maxOffset(areaSize: number, fittedSize: number): number {
    return Math.max(0, (fittedSize * this.zoom - areaSize) / 2)
  }

  private clamp(value: number, fittedSize: number, areaSize: number): number {
    const limit = this.maxOffset(areaSize, fittedSize)
    return Math.max(-limit, Math.min(limit, value))
  }

  build() {
    Stack() {
      Image(this.url)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .scale({ x: this.zoom, y: this.zoom })
        .translate({ x: this.x, y: this.y })
        .onComplete((event) => {
          if (event && event.width > 0 && event.height > 0) {
            this.imgWidth = event.width
            this.imgHeight = event.height
          }
        })
        .onError(() => { this.onErrorRefresh() })
    }.width('100%').height('100%').clip(true)
    .onAreaChange((before: Area, now: Area) => {
      this.areaWidth = Number(now.width)
      this.areaHeight = Number(now.height)
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      TapGesture({ count: 2 }).onAction(() => {
        const nextZoom = this.zoom > 1 ? 1 : 2
        this.onSwipeLock(nextZoom > 1)
        this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
          this.zoom = nextZoom
          this.x = 0
          this.y = 0
        })
      }),
      PinchGesture({ fingers: 2, distance: 1 })
        .onActionStart(() => { this.startZoom = this.zoom })
        .onActionUpdate((event: GestureEvent) => {
          this.zoom = Math.min(5, Math.max(1, this.startZoom * event.scale))
          this.x = this.clamp(this.x, this.fittedWidth(), this.areaWidth)
          this.y = this.clamp(this.y, this.fittedHeight(), this.areaHeight)
          this.onSwipeLock(this.zoom > 1)
        })
        .onActionEnd(() => {
          if (this.zoom <= 1.02) {
            this.zoom = 1
            this.x = 0
            this.y = 0
          }
          this.onSwipeLock(this.zoom > 1)
        }),
      PanGesture({ fingers: 1, distance: this.zoom > 1 ? 3 : 50 })
        .onActionStart(() => {
          if (this.zoom <= 1) return
          this.lastX = this.x
          this.lastY = this.y
        })
        .onActionUpdate((event: GestureEvent) => {
          if (this.zoom <= 1) return
          const fittedWidth = this.fittedWidth()
          const rawX = this.lastX + event.offsetX
          const limitX = this.maxOffset(this.areaWidth, fittedWidth)
          this.x = this.clamp(rawX, fittedWidth, this.areaWidth)
          this.y = this.clamp(this.lastY + event.offsetY, this.fittedHeight(), this.areaHeight)
          if (Math.abs(rawX) > limitX + 12) {
            this.onSwipeLock(false)
          } else {
            this.onSwipeLock(true)
          }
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
  @State private urls: string[] = []
  @State private failed: boolean[] = []
  @State private loading: boolean[] = []
  @State private swipeDisabled: boolean = false
  @State private saving: boolean = false
  private readonly swiper: SwiperController = new SwiperController()
  private refreshed: Set<number> = new Set()
  private refreshing: Set<number> = new Set()
  private full: boolean = false
  private exitVideoFullscreen?: () => void = undefined
  private active: boolean = true
  private picking: boolean = false
  private activeDownload?: DownloadHandle = undefined
  private saveCanceled: boolean = false

  aboutToAppear(): void {
    AppStorage.setOrCreate('chrome.viewer', true)
    this.paintBars('#FF0A0D0E', '#FFF2F4F5')
    audioPlayer.pause()
    this.index = Math.max(0, Math.min(this.initial, Math.max(0, this.files.length - 1)))
    this.urls = this.files.map((f: Attachment) => mediaUrl(f.url))
    this.failed = this.urls.map((u: string) => !u)
    this.loading = this.files.map(() => false)
    this.controller.back = () => {
      if (this.full && this.exitVideoFullscreen) this.exitVideoFullscreen()
      else this.onClose()
    }
    if (this.files.length > 0 && !this.urls[this.index]) {
      this.refreshUrl(this.index)
    }
  }

  aboutToDisappear(): void {
    this.active = false
    this.cancelSave()
    this.exitVideoFullscreen = undefined
    this.controller.back = () => {}
    AppStorage.setOrCreate('chrome.viewer', false)
    this.restoreBars()
  }

  private paintBars(background: string, content: string): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
      window.getLastWindow(ctx).then((win: window.Window) => {
        const viewer = AppStorage.get<boolean>('chrome.viewer') === true
        if ((background === '#FF0A0D0E') !== viewer) return
        paintChrome(win, background, content)
      }).catch(() => {})
    } catch (_) {}
  }

  private restoreBars(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
      const manager = ctx.resourceManager
      this.paintBars(resourceColor(manager.getColorByNameSync('paper')), resourceColor(manager.getColorByNameSync('ink')))
    } catch (_) {}
  }

  private cancelSave(): void {
    this.saveCanceled = true
    this.activeDownload?.cancel()
  }

  private currentUrl(): string {
    return this.urls[this.index] || ''
  }

  private async refreshUrl(idx: number, force: boolean = false): Promise<void> {
    if (idx < 0 || idx >= this.files.length) return
    if (idx === this.index) this.swipeDisabled = false
    if (!force && this.refreshed.has(idx)) {
      this.failed[idx] = true
      return
    }
    if (this.refreshing.has(idx)) return
    this.refreshed.add(idx)
    this.refreshing.add(idx)
    this.loading[idx] = true
    this.failed[idx] = false
    const previous = this.urls[idx] || ''
    try {
      const file = this.files[idx]
      const current = await api.get<Attachment>('/attachments/' + encodeURIComponent(file.attachmentId))
      if (!this.active) return
      const next = current?.url ? mediaUrl(current.url) : ''
      if (next && (force || next !== previous)) {
        this.urls[idx] = next
        this.failed[idx] = false
      } else if (force && previous) {
        this.failed[idx] = false
      } else {
        this.failed[idx] = true
      }
    } catch (_) {
      if (this.active) this.failed[idx] = true
    } finally {
      this.refreshing.delete(idx)
      if (this.active) this.loading[idx] = false
    }
  }

  private retry(idx: number): void {
    this.refreshed.delete(idx)
    this.refreshUrl(idx, true)
  }

  private async save(): Promise<void> {
    if (this.saving || this.picking) return
    const idx = this.index
    const url = this.urls[idx] || ''
    const file = this.files[idx]
    if (!url || !file) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.saving = true
    this.saveCanceled = false
    const cache = context.cacheDir + '/aimo-view-' + util.generateRandomUUID()
    try {
      const dl = api.download(url, cache, 180000)
      this.activeDownload = dl
      let statusCode = await dl.promise
      this.activeDownload = undefined
      if (!this.active || this.saveCanceled) return

      if (statusCode === 401 || statusCode === 403 || statusCode === 404) {
        try { await fs.unlink(cache) } catch (_) {}
        const current = await api.get<Attachment>('/attachments/' + encodeURIComponent(file.attachmentId))
        if (!this.active || this.saveCanceled) return
        const freshUrl = current?.url ? mediaUrl(current.url) : ''
        if (!freshUrl) throw new Error()
        this.urls[idx] = freshUrl
        this.failed[idx] = false
        const retryDl = api.download(freshUrl, cache, 180000)
        this.activeDownload = retryDl
        statusCode = await retryDl.promise
        this.activeDownload = undefined
        if (!this.active || this.saveCanceled) return
      }

      if (statusCode !== 200) throw new Error()

      this.picking = true
      let targetUri = ''
      try {
        const uris = await new picker.DocumentViewPicker(context).save({
          newFileNames: [file.filename.replace(/[\\/]/g, '_')]
        })
        if (!uris.length || !this.active || this.saveCanceled) return
        targetUri = uris[0]
      } catch (_) {
        return
      } finally {
        this.picking = false
      }

      const output = await fs.open(targetUri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC)
      try {
        await fs.copyFile(cache, output.fd)
      } finally {
        await fs.close(output)
      }
      if (this.active) {
        this.getUIContext().getPromptAction().showToast({ message: '已保存' })
      }
    } catch (err) {
      if (!(err instanceof RequestCanceled) && !this.saveCanceled) {
        try {
          if (this.active) this.getUIContext().getPromptAction().showToast({ message: '未能保存附件' })
        } catch (_) {}
      }
    } finally {
      this.activeDownload = undefined
      this.picking = false
      this.saving = false
      try { await fs.unlink(cache) } catch (_) {}
    }
  }

  @Builder
  displayFile(item: Attachment, idx: number) {
    if (this.failed[idx]) {
      Column({ space: 12 }) {
        Text('加载附件失败').fontSize(15).fontColor('#CCFFFFFF')
        Button('重新加载', { type: ButtonType.Capsule })
          .fontSize(13.5)
          .height(36)
          .padding({ left: 18, right: 18 })
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .onClick(() => this.retry(idx))
      }
    } else if (this.loading[idx] || !this.urls[idx]) {
      Column({ space: 10 }) {
        LoadingProgress().color(Color.White).width(30).height(30)
        Text('正在加载…').fontSize(12.5).fontColor('#99FFFFFF')
      }
    } else if (item.type.startsWith('image/')) {
      Photo({
        url: this.urls[idx],
        active: idx === this.index,
        onSwipeLock: (locked: boolean) => {
          if (idx === this.index) this.swipeDisabled = locked
        },
        onErrorRefresh: () => { this.refreshUrl(idx) }
      })
    } else if (item.type.startsWith('video/')) {
      VideoSlide({
        url: this.urls[idx],
        active: idx === this.index,
        onErrorRefresh: () => { this.refreshUrl(idx) },
        onFullscreenChange: (full: boolean, exit: () => void) => {
          if (idx === this.index) {
            this.full = full
            this.exitVideoFullscreen = full ? exit : undefined
          } else if (!full && this.exitVideoFullscreen === exit) {
            this.full = false
            this.exitVideoFullscreen = undefined
          }
        }
      })
    } else if (item.type.startsWith('audio/')) {
      if (idx === this.index) {
        Recording({
          url: this.urls[idx],
          filename: item.filename,
          onErrorRefresh: () => { this.refreshUrl(idx) }
        })
      } else {
        Column({ space: 12 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.mic')).fontSize(26).fontColor([Color.White])
          }
          .width(64)
          .height(64)
          .borderRadius(32)
          .backgroundColor('#24FFFFFF')
          Text(item.filename)
            .fontSize(14)
            .fontColor('#CCFFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.padding(24)
      }
    } else {
      Column({ space: 8 }) {
        Text(item.filename)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .textAlign(TextAlign.Center)
        Text(briefSize(item.size))
          .fontSize(13)
          .fontColor('#99FFFFFF')
      }
      .padding(24)
      .width('82%')
      .constraintSize({ maxWidth: 360 })
      .backgroundColor('#1A2024')
      .borderRadius(ARadius.xl)
    }
  }

  build() {
    Column() {
      Row() {
        Button('关闭', { type: ButtonType.Capsule })
          .fontSize(14)
          .height(34)
          .padding({ left: 14, right: 14 })
          .fontColor(Color.White)
          .backgroundColor('#22FFFFFF')
          .onClick(this.onClose)
        Blank()
        Text((this.index + 1) + ' / ' + this.files.length)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E6FFFFFF')
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .backgroundColor('#1EFFFFFF')
          .borderRadius(ARadius.pill)
        Blank()
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 5 }) {
            if (this.saving) {
              LoadingProgress().width(14).height(14).color(Color.White)
            }
            Text(this.saving ? '取消' : '保存')
              .fontSize(14)
              .fontColor(Color.White)
          }
        }
        .height(34)
        .padding({ left: 14, right: 14 })
        .backgroundColor('#22FFFFFF')
        .enabled(this.saving || (this.currentUrl().length > 0 && !this.failed[this.index]))
        .onClick(() => {
          if (this.saving) {
            this.cancelSave()
          } else {
            this.save()
          }
        })
      }
      .width('100%')
      .height(ASize.header)
      .padding({ left: 14, right: 14 })
      .alignItems(VerticalAlign.Center)

      Swiper(this.swiper) {
        ForEach(this.files, (item: Attachment, idx: number) => {
          Stack() {
            this.displayFile(item, idx)
          }.width('100%').height('100%')
        }, (item: Attachment, idx: number) => (item.attachmentId || String(idx)) + '-' + idx)
      }
      .index(this.index)
      .loop(false)
      .indicator(false)
      .cachedCount(1)
      .disableSwipe(this.swipeDisabled || this.saving)
      .width('100%')
      .layoutWeight(1)
      .onChange((idx: number) => {
        this.index = idx
        this.full = false
        this.exitVideoFullscreen = undefined
        this.swipeDisabled = false
        if (!this.urls[idx] && !this.failed[idx] && !this.loading[idx]) {
          this.refreshUrl(idx)
        }
      })

      Row() {
        Button('‹  上一项', { type: ButtonType.Capsule })
          .fontSize(13.5)
          .height(38)
          .padding({ left: 16, right: 16 })
          .fontColor(Color.White)
          .backgroundColor('#24FFFFFF')
          .enabled(this.index > 0 && !this.saving)
          .onClick(() => {
            this.swipeDisabled = false
            this.swiper.showPrevious()
          })
        Blank()
        Button('下一项  ›', { type: ButtonType.Capsule })
          .fontSize(13.5)
          .height(38)
          .padding({ left: 16, right: 16 })
          .fontColor(Color.White)
          .backgroundColor('#24FFFFFF')
          .enabled(this.index < this.files.length - 1 && !this.saving)
          .onClick(() => {
            this.swipeDisabled = false
            this.swiper.showNext()
          })
      }
      .padding({ left: 16, right: 16, top: 10, bottom: 16 })
      .width('100%')
      .visibility(this.files.length > 1 ? Visibility.Visible : Visibility.None)
    }.width('100%').height('100%').backgroundColor('#0A0D0E')
  }
}
