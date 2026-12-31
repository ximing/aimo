import { common } from '@kit.AbilityKit'
import { Memo, Attachment, Tag } from '../core/Models'
import { stamp } from '../core/Feed'
import { AttachmentView } from './AttachmentView'
import { ARadius, AType, extractHost, relativeStamp } from '../design/Tokens'
import { formatLocationLabel, validCoordinate } from '../editor/LocationData'
import { openLocationOnMap } from '../editor/LocationService'

@Reusable
@Component
export struct MemoCard {
  @Prop memo: Memo
  @Prop selected: boolean = false
  @Prop category: string = ''
  onOpen: (id: string) => void = () => {}
  onAction?: (name: string, memo: Memo) => void
  onMedia?: (items: Attachment[], index: number) => void
  @State expanded: boolean = false

  aboutToReuse(): void {
    this.expanded = false
  }

  private action(name: string): void {
    if (this.onAction) this.onAction(name, this.memo)
  }

  private media(files: Attachment[], index: number): void {
    if (this.onMedia) this.onMedia(files, index)
    else this.onOpen(this.memo.memoId)
  }

  private async openSource(): Promise<void> {
    const url = (this.memo.source || '').trim()
    try {
      if (!/^https?:\/\//i.test(url)) throw new Error()
      await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(url)
    } catch (_) {
      try {
        this.getUIContext().getPromptAction().showToast({ message: '无法打开来源链接' })
      } catch (_) {}
    }
  }

  private async openLocation(): Promise<void> {
    const loc = this.memo.location
    if (!loc || !validCoordinate(loc.latitude, loc.longitude)) {
      this.onOpen(this.memo.memoId)
      return
    }
    try {
      await openLocationOnMap(this.getUIContext().getHostContext() as common.UIAbilityContext, loc)
    } catch (err) {
      try {
        this.getUIContext().getPromptAction().showToast({
          message: (err as Error).message || '无法在地图中打开位置'
        })
      } catch (_) {}
    }
  }

  private isLong(): boolean {
    return !!this.memo.content && (this.memo.content.length > 130 || this.memo.content.split('\n').length > 6)
  }

  @Builder
  private timeHeader() {
    Column({ space: 2 }) {
      Text('创建于 ' + stamp(this.memo.createdAt))
        .fontSize(11.5)
        .fontColor($r('app.color.muted'))
      if (this.memo.updatedAt && this.memo.updatedAt !== this.memo.createdAt) {
        Text('编辑于 ' + stamp(this.memo.updatedAt))
          .fontSize(11.5)
          .fontColor($r('app.color.muted'))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 12, right: 12, top: 8, bottom: 6 })
  }

  @Builder
  actions() {
    Menu() {
      MenuItemGroup({ header: this.timeHeader() }) {
        MenuItem({ content: '编辑' }).onClick(() => this.action('edit'))
        MenuItem({ content: '引用' }).onClick(() => this.action('quote'))
        MenuItem({ content: '复制正文' }).onClick(() => this.action('copy'))
        MenuItem({ content: '修改分类' }).onClick(() => this.action('category'))
      }
      MenuItemGroup() {
        MenuItem({ content: '删除' }).contentFontColor($r('app.color.danger')).onClick(() => this.action('delete'))
      }
    }
  }

  build() {
    Column({ space: 10 }) {
      Column() {
        Row({ space: 8 }) {
          Text(relativeStamp(this.memo.createdAt))
            .fontSize(AType.caption)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
          if (this.memo.isPublic) {
            Text('公开')
              .fontSize(10.5)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.link'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .backgroundColor($r('app.color.tint'))
              .borderRadius(ARadius.pill)
          }
          Blank()
          if (this.onAction) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.more'))
                .fontSize(18)
                .fontColor([$r('app.color.muted')])
            }
            .width(32)
            .height(32)
            // Let the 32 vp tap target extend beyond the 20 vp date row.
            .margin({ top: -6, bottom: -6 })
            .padding(0)
            .backgroundColor(Color.Transparent)
            .stateStyles({
              pressed: {
                .backgroundColor($r('app.color.pressed'))
              }
            })
            .accessibilityText('笔记操作')
            .bindMenu(this.actions)
          }
        }.width('100%').alignItems(VerticalAlign.Center)

        Text(this.memo.content || '附件笔记')
          .fontSize(AType.body)
          .lineHeight(24.5)
          .fontColor($r('app.color.ink'))
          .maxLines(this.expanded ? 10000 : 6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)

      if (this.isLong()) {
        Text(this.expanded ? '收起' : '展开全文')
          .fontSize(AType.control)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.link'))
          .padding({ top: 1, bottom: 2 })
          .onClick(() => {
            this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
              this.expanded = !this.expanded
            })
          })
      }

      if (this.memo.attachments?.length) {
        AttachmentView({
          files: this.memo.attachments,
          compact: true,
          onSelect: (files: Attachment[], index: number) => this.media(files, index)
        })
      }

      if (this.memo.relations?.length) {
        Column({ space: 6 }) {
          ForEach(this.memo.relations.slice(0, 3), (rel: Memo) => {
            Row({ space: 8 }) {
              Row()
                .width(2.5)
                .height(16)
                .borderRadius(2)
                .backgroundColor($r('app.color.accent'))
                .opacity(0.65)
              Text(rel.content || '附件笔记')
                .fontSize(AType.control)
                .lineHeight(18)
                .fontColor($r('app.color.ink_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(ARadius.sm)
            .alignItems(VerticalAlign.Center)
            .onClick(() => this.onOpen(rel.memoId))
          }, (rel: Memo) => rel.memoId)
          if (this.memo.relations.length > 3) {
            Text('+' + (this.memo.relations.length - 3) + ' 条引用')
              .fontSize(AType.micro)
              .fontColor($r('app.color.muted'))
              .padding({ left: 4 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      if (this.category || this.memo.tags?.length || this.memo.source || formatLocationLabel(this.memo.location)) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          if (this.category) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(11)
                .fontColor([$r('app.color.category_fg')])
              Text(this.category)
                .fontSize(11.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.category_fg'))
            }
            .padding({ left: 7, right: 8, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.category_bg'))
            .borderRadius(ARadius.xs)
            .margin({ right: 6, top: 2, bottom: 2 })
          }
          ForEach((this.memo.tags || []).slice(0, 5), (tag: Tag) => {
            Text('#' + tag.name)
              .fontSize(11.5)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.link'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor($r('app.color.tint'))
              .borderRadius(ARadius.xs)
              .margin({ right: 6, top: 2, bottom: 2 })
          }, (tag: Tag) => tag.tagId)
          if ((this.memo.tags?.length || 0) > 5) {
            Text('+' + ((this.memo.tags?.length || 0) - 5))
              .fontSize(11)
              .fontColor($r('app.color.muted'))
              .margin({ right: 6, top: 2, bottom: 2 })
          }
          if (formatLocationLabel(this.memo.location)) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.local'))
                .fontSize(10.5)
                .fontColor([$r('app.color.muted')])
              Text(formatLocationLabel(this.memo.location))
                .fontSize(11)
                .fontColor($r('app.color.muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 160 })
            }
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(ARadius.xs)
            .margin({ right: 6, top: 2, bottom: 2 })
            .accessibilityText('查看位置')
            .onClick(() => this.openLocation())
          }
          if (this.memo.source) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.arrow_up_right'))
                .fontSize(10.5)
                .fontColor([$r('app.color.muted')])
              Text(extractHost(this.memo.source))
                .fontSize(11)
                .fontColor($r('app.color.muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 130 })
            }
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(ARadius.xs)
            .margin({ top: 2, bottom: 2 })
            .accessibilityText('打开来源链接')
            .onClick(() => this.openSource())
          }
        }.width('100%').padding({ top: 1 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 12, bottom: 14, left: 16, right: 14 })
    .backgroundColor(this.selected ? $r('app.color.tint') : $r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({
      width: this.selected ? 1.5 : 0.8,
      color: this.selected ? $r('app.color.accent') : $r('app.color.line')
    })
    .shadow({ radius: 6, color: $r('app.color.shadow'), offsetY: 1.5 })
    .stateStyles({
      pressed: {
        .scale({ x: 0.992, y: 0.992 })
      },
      normal: {
        .scale({ x: 1, y: 1 })
      }
    })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onClick(() => this.onOpen(this.memo.memoId))
  }
}
