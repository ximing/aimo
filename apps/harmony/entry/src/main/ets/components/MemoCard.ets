import { Memo, Attachment, Tag } from '../core/Models'
import { stamp } from '../core/Feed'
import { mediaUrl } from '../core/Protocol'

@Component
export struct MemoCard {
  @Prop memo: Memo
  @Prop selected: boolean = false
  @Prop category: string = ''
  onOpen: (id: string) => void = () => {}
  onAction?: (name: string, memo: Memo) => void
  onMedia?: (items: Attachment[], index: number) => void
  @State expanded: boolean = false

  private action(name: string): void {
    if (this.onAction) this.onAction(name, this.memo)
  }

  private media(index: number): void {
    if (this.onMedia) this.onMedia(this.memo.attachments || [], index)
    else this.onOpen(this.memo.memoId)
  }

  @Builder
  actions() {
    Menu() {
      MenuItem({ content: '编辑' }).onClick(() => this.action('edit'))
      MenuItem({ content: '引用' }).onClick(() => this.action('quote'))
      MenuItem({ content: '复制正文' }).onClick(() => this.action('copy'))
      MenuItem({ content: '修改分类' }).onClick(() => this.action('category'))
      MenuItem({ content: '删除' }).contentFontColor($r('app.color.danger')).onClick(() => this.action('delete'))
    }
  }

  @Builder
  attachment(file: Attachment, index: number) {
    if (file.type?.startsWith('image/') || file.coverUrl) {
      Image(mediaUrl(file.coverUrl || file.url)).width(62).height(62).borderRadius(9)
        .backgroundColor($r('app.color.paper')).objectFit(ImageFit.Cover).accessibilityText(file.filename)
        .onClick(() => this.media(index))
    } else {
      Text(file.type?.startsWith('audio/') ? '▷  录音' : file.type?.startsWith('video/') ? '▷  视频' : file.filename)
        .fontSize(12).fontColor($r('app.color.link')).padding(10).backgroundColor($r('app.color.tint'))
        .borderRadius(9).constraintSize({ maxWidth: 124 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .onClick(() => this.media(index))
    }
  }

  build() {
    Column({ space: 9 }) {
      Row({ space: 6 }) {
        Text(stamp(this.memo.createdAt)).fontSize(12).fontColor($r('app.color.muted')).maxLines(1)
        if (this.memo.isPublic) {
          Text('公开').fontColor($r('app.color.link')).fontSize(11)
        }
        Blank()
        if (this.onAction) {
          Image($r('app.media.ic_more')).width(36).height(32).padding(6).accessibilityText('笔记操作')
            .bindMenu(this.actions)
        }
      }.width('100%')
      Text(this.memo.content || '附件笔记').fontSize(16).lineHeight(25).fontColor($r('app.color.ink'))
        .maxLines(this.expanded ? 10000 : 6).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.memo.content && (this.memo.content.length > 110 || this.memo.content.split('\n').length > 6)) {
        Text(this.expanded ? '收起' : '展开正文').fontSize(13).fontColor($r('app.color.link'))
          .onClick(() => this.expanded = !this.expanded)
      }
      if (this.memo.attachments?.length) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.memo.attachments, (file: Attachment, index: number) => {
              this.attachment(file, index)
            }, (file: Attachment) => file.attachmentId)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).align(Alignment.Start).scrollBar(BarState.Off)
      }
      if (this.memo.relations?.length) {
        Text('↳ ' + this.memo.relations[0].content).fontSize(13).maxLines(2).fontColor($r('app.color.muted'))
          .textOverflow({ overflow: TextOverflow.Ellipsis }).onClick(() => this.onOpen(this.memo.relations![0].memoId))
      }
      if (this.category || this.memo.tags?.length) {
        Flex({ wrap: FlexWrap.Wrap }) {
          if (this.category) {
            Text(this.category).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted'))
              .margin({ right: 10, top: 3 })
          }
          ForEach(this.memo.tags || [], (tag: Tag) => {
            Text('#' + tag.name).fontSize(12).fontColor($r('app.color.link')).margin({ right: 10, top: 3 })
          }, (tag: Tag) => tag.tagId)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 10, bottom: 16, left: 16, right: 14 })
    .backgroundColor(this.selected ? $r('app.color.tint') : $r('app.color.panel')).borderRadius(16)
    .border({ width: 1, color: this.selected ? $r('app.color.accent') : $r('app.color.line') })
    .onClick(() => this.onOpen(this.memo.memoId))
  }
}
