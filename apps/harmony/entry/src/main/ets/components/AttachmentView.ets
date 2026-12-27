import { Attachment } from '../core/Models'
import { briefSize } from '../core/Feed'
import { mediaUrl } from '../core/Protocol'
import { audioPlayer } from '../core/AudioPlayer'
import { ARadius, fileBadge } from '../design/Tokens'

@Component
struct AudioRow {
  @Prop file: Attachment
  @Prop compact: boolean = true
  onOpen: () => void = () => {}
  @StorageProp('audio.activeId') private activeAudioId: string = ''
  @StorageProp('audio.state') private audioState: string = 'idle'

  private isCurrentAudio(): boolean {
    return this.activeAudioId === this.file.attachmentId
  }

  private isAudioState(state: string): boolean {
    return this.activeAudioId === this.file.attachmentId && this.audioState === state
  }

  private formatDuration(seconds?: number): string {
    if (seconds === undefined || !Number.isFinite(seconds) || seconds <= 0) return ''
    const totalSec = Math.max(1, Math.round(seconds))
    const min = Math.floor(totalSec / 60)
    const sec = totalSec % 60
    return min + ':' + (sec < 10 ? '0' + sec : String(sec))
  }

  private audioLabel(): string {
    if (this.isAudioState('error')) return '播放失败'
    const dur = this.formatDuration(this.file.properties?.duration)
    if (dur) return dur
    if (this.file.size > 0) return briefSize(this.file.size)
    return '语音'
  }

  private audioBarWidth(): number {
    const minWidth = 156
    const maxWidth = this.compact ? 260 : 340
    const duration = this.file.properties?.duration
    let ratio = 0.35
    if (duration !== undefined && duration > 0 && Number.isFinite(duration)) {
      ratio = Math.min(1, Math.sqrt(duration / 60))
    } else if (this.file.size > 0) {
      ratio = Math.min(1, Math.sqrt(this.file.size / 524288))
    }
    return Math.round(minWidth + (maxWidth - minWidth) * ratio)
  }

  build() {
    Row({ space: 6 }) {
      Row({ space: 8 }) {
        Stack() {
          if (this.isAudioState('loading')) {
            LoadingProgress()
              .width(14)
              .height(14)
              .color(Color.White)
          } else {
            SymbolGlyph(this.isAudioState('playing') ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
              .fontSize(11)
              .fontColor([Color.White])
          }
        }
        .width(26)
        .height(26)
        .borderRadius(13)
        .backgroundColor($r('app.color.accent'))

        Row({ space: 2.5 }) {
          ForEach([8, 14, 10, 18, 12, 16, 9], (h: number, idx: number) => {
            Row()
              .width(2.5)
              .height(h)
              .borderRadius(2)
              .backgroundColor(this.isAudioState('playing') ? $r('app.color.accent') : $r('app.color.link'))
              .opacity(this.isAudioState('playing') ? 0.95 : 0.6)
          }, (h: number, idx: number) => String(idx))
        }.alignItems(VerticalAlign.Center)

        Blank()

        Text(this.audioLabel())
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isAudioState('error') ? $r('app.color.danger') : $r('app.color.ink'))
          .maxLines(1)
      }
      .width(this.audioBarWidth())
      .flexShrink(1)
      .padding({ left: 8, right: 12, top: 7, bottom: 7 })
      .backgroundColor($r('app.color.tint'))
      .borderRadius(ARadius.md)
      .border({
        width: this.isCurrentAudio() && this.audioState !== 'idle' ? 1 : 0.5,
        color: this.isAudioState('error')
          ? $r('app.color.danger')
          : (this.isCurrentAudio() && this.audioState !== 'idle' ? $r('app.color.accent') : Color.Transparent)
      })
      .alignItems(VerticalAlign.Center)
      .accessibilityText(this.isAudioState('playing') ? '暂停语音' : '播放语音')
      .onClick(() => {
        audioPlayer.toggle(this.file.attachmentId, mediaUrl(this.file.url) || this.file.url).catch(() => {})
      })

      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.arrow_up_right'))
          .fontSize(13)
          .fontColor([$r('app.color.muted')])
      }
      .width(28)
      .height(28)
      .padding(0)
      .backgroundColor($r('app.color.surface_muted'))
      .accessibilityText('在查看器中打开语音')
      .onClick(() => this.onOpen())
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct AttachmentView {
  @Prop @Watch('partition') files: Attachment[] = []
  @Prop compact: boolean = true
  onSelect: (files: Attachment[], index: number) => void = () => {}
  @State private audioList: Attachment[] = []
  @State private visualList: Attachment[] = []
  @State private docList: Attachment[] = []

  aboutToAppear(): void {
    this.partition()
  }

  private partition(): void {
    const audios: Attachment[] = []
    const visuals: Attachment[] = []
    const docs: Attachment[] = []
    for (const item of this.files) {
      if (item.type?.startsWith('audio/')) {
        audios.push(item)
      } else if (item.type?.startsWith('image/') || item.type?.startsWith('video/') || !!item.coverUrl) {
        visuals.push(item)
      } else {
        docs.push(item)
      }
    }
    this.audioList = audios
    this.visualList = visuals
    this.docList = docs
  }

  private indexOf(file: Attachment): number {
    return this.files.findIndex((item: Attachment) => item.attachmentId === file.attachmentId)
  }

  @Builder
  private visualTile(file: Attachment, tileHeight: number, overflowCount: number) {
    Stack({ alignContent: Alignment.Center }) {
      if (file.type?.startsWith('image/') || file.coverUrl) {
        Image(mediaUrl(file.coverUrl || file.url))
          .width('100%')
          .height(tileHeight)
          .objectFit(ImageFit.Cover)
          .autoResize(true)
          .alt({ placeholder: $r('app.media.img_placeholder'), error: $r('app.media.img_placeholder') })
          .backgroundColor($r('app.color.surface_muted'))
          .accessibilityText(file.filename)
      } else {
        Column({ space: 4 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.play_fill')).fontSize(15).fontColor([Color.White])
          }
          .width(36).height(36).borderRadius(18).backgroundColor('#80000000')
          Text('视频').fontSize(11).fontColor($r('app.color.muted'))
        }
        .width('100%').height(tileHeight).justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.surface_muted'))
      }

      if (file.type?.startsWith('video/') && file.coverUrl) {
        Stack() {
          SymbolGlyph($r('sys.symbol.play_fill')).fontSize(14).fontColor([Color.White])
        }
        .width(34).height(34).borderRadius(17).backgroundColor('#88000000')
      }

      if (overflowCount > 0) {
        Stack() {
          Text('+' + overflowCount)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
        }
        .width('100%')
        .height(tileHeight)
        .backgroundColor('#7A000000')
      }
    }
    .width('100%')
    .height(tileHeight)
    .borderRadius(ARadius.md)
    .clip(true)
    .border({ width: 0.5, color: $r('app.color.line') })
    .onClick(() => this.onSelect(this.files, this.indexOf(file)))
  }

  @Builder
  private docRow(file: Attachment) {
    Row({ space: 10 }) {
      Text(fileBadge(file.type || '', file.filename || ''))
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.link'))
        .padding({ left: 7, right: 7, top: 4, bottom: 4 })
        .backgroundColor($r('app.color.tint'))
        .borderRadius(ARadius.xs)
      Column({ space: 2 }) {
        Text(file.filename || '附件')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (file.size > 0) {
          Text(briefSize(file.size)).fontSize(11).fontColor($r('app.color.muted'))
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.muted')])
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 9, bottom: 9 })
    .backgroundColor($r('app.color.surface_muted'))
    .borderRadius(ARadius.md)
    .onClick(() => this.onSelect(this.files, this.indexOf(file)))
  }

  build() {
    Column({ space: 8 }) {
      if (this.audioList.length > 0) {
        Column({ space: 6 }) {
          ForEach(this.audioList, (file: Attachment) => {
            AudioRow({
              file: file,
              compact: this.compact,
              onOpen: () => this.onSelect(this.files, this.indexOf(file))
            })
          }, (file: Attachment) => file.attachmentId)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }

      if (this.visualList.length === 1) {
        ForEach([this.visualList[0]], (file: Attachment) => {
          if (this.compact) {
            this.visualTile(file, 176, 0)
          } else if (file.type?.startsWith('image/')) {
            Image(mediaUrl(file.url))
              .width('100%')
              .constraintSize({ minHeight: 140, maxHeight: 380 })
              .objectFit(ImageFit.Contain)
              .autoResize(true)
              .alt({ placeholder: $r('app.media.img_placeholder'), error: $r('app.media.img_placeholder') })
              .backgroundColor($r('app.color.surface_muted'))
              .borderRadius(ARadius.md)
              .border({ width: 0.5, color: $r('app.color.line') })
              .accessibilityText(file.filename)
              .onClick(() => this.onSelect(this.files, this.indexOf(file)))
          } else {
            this.visualTile(file, 220, 0)
          }
        }, (file: Attachment) => file.attachmentId)
      } else if (this.visualList.length === 2) {
        Row({ space: 6 }) {
          ForEach(this.visualList, (file: Attachment) => {
            Column() {
              this.visualTile(file, this.compact ? 116 : 164, 0)
            }.layoutWeight(1)
          }, (file: Attachment) => file.attachmentId)
        }.width('100%')
      } else if (this.visualList.length > 2) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          ForEach(this.visualList.slice(0, this.compact ? 6 : 9), (file: Attachment, idx: number) => {
            Column() {
              this.visualTile(
                file,
                this.compact ? 94 : 124,
                idx === (this.compact ? 5 : 8) && this.visualList.length > (this.compact ? 6 : 9)
                  ? this.visualList.length - (this.compact ? 6 : 9) : 0
              )
            }
            .width('32%')
            .margin({ right: idx % 3 === 2 ? 0 : '2%', bottom: 6 })
          }, (file: Attachment) => file.attachmentId)
        }.width('100%')
      }

      if (this.docList.length > 0) {
        Column({ space: 6 }) {
          ForEach(this.docList, (file: Attachment) => {
            this.docRow(file)
          }, (file: Attachment) => file.attachmentId)
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
