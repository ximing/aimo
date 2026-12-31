import { common } from '@kit.AbilityKit'
import { pasteboard } from '@kit.BasicServicesKit'
import { api, Unreachable } from '../core/Api'
import { offline } from '../core/Offline'
import { Memo, MemoPage, Category, Attachment, Tag } from '../core/Models'
import { errorText } from '../core/Protocol'
import { appendPage, canLoad, stamp } from '../core/Feed'
import { AttachmentView } from '../components/AttachmentView'
import { DetailSkeleton, SkeletonBar } from '../design/Skeleton'
import { EmptyState, IconBtn } from '../design/UiKit'
import { ARadius, ASize, AType, extractHost } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'
import { formatLocationLabel, formatLocationSubtitle, validCoordinate } from '../editor/LocationData'
import { openLocationOnMap } from '../editor/LocationService'

class LinksController {
  loadMore: () => void = () => {}
}

@Component
struct Links {
  memoId: string = ''
  kind: string = 'related'
  controller: LinksController = new LinksController()
  onOpen: (id: string) => void = () => {}
  @State private rows: Memo[] = []
  @State private failed: boolean = false
  @State private loading: boolean = false
  @State private more: boolean = true
  private page: number = 0
  private closed: boolean = false

  aboutToAppear(): void {
    this.controller.loadMore = () => {
      if (this.more && !this.loading && !this.failed) {
        this.load()
      }
    }
    this.load()
  }
  aboutToDisappear(): void {
    this.closed = true
    this.controller.loadMore = () => {}
  }

  private async load(): Promise<void> {
    if (this.loading) return
    this.loading = true
    this.failed = false
    try {
      const page = await api.get<MemoPage>('/memos/' + encodeURIComponent(this.memoId) + '/' +
        this.kind + '?limit=10&page=' + (this.page + 1))
      if (this.closed) return
      this.rows = appendPage(this.rows, page)
      this.page++
      this.more = canLoad(page, this.page)
    } catch (_) {
      if (!this.closed) this.failed = true
    } finally {
      if (!this.closed) this.loading = false
    }
  }

  build() {
    if (this.rows.length || this.loading || this.failed) {
      Column({ space: 10 }) {
        Divider().color($r('app.color.line')).margin({ top: 6, bottom: 4 })
        Row({ space: 6 }) {
          Text(this.kind === 'backlinks' ? '引用这条笔记' : '语义相关')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          if (this.rows.length > 0) {
            Text(String(this.rows.length))
              .fontSize(11.5)
              .fontColor($r('app.color.muted'))
              .padding({ left: 6, right: 6, top: 1.5, bottom: 1.5 })
              .backgroundColor($r('app.color.surface_muted'))
              .borderRadius(ARadius.pill)
          }
        }.width('100%').alignItems(VerticalAlign.Center)

        if (this.loading && !this.rows.length) {
          Column({ space: 8 }) {
            Column({ space: 8 }) {
              SkeletonBar({ barWidth: '88%', barHeight: 13, radius: 6 })
              SkeletonBar({ barWidth: '52%', barHeight: 11, radius: 5 })
            }
            .width('100%').padding(14).borderRadius(ARadius.md)
            .backgroundColor($r('app.color.surface_muted')).alignItems(HorizontalAlign.Start)
          }.width('100%')
        }

        ForEach(this.rows, (item: Memo) => {
          Column({ space: 7 }) {
            Text(item.content)
              .fontSize(14.5)
              .lineHeight(22)
              .fontColor($r('app.color.ink'))
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Row({ space: 8 }) {
              Text(stamp(item.createdAt)).fontSize(11.5).fontColor($r('app.color.muted'))
              Blank()
              if (item.relevanceScore !== undefined) {
                Text('相关度 ' + Math.round(item.relevanceScore * 100) + '%')
                  .fontColor($r('app.color.link'))
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .backgroundColor($r('app.color.tint'))
                  .borderRadius(ARadius.pill)
              }
            }.width('100%').alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(14)
          .borderRadius(ARadius.md)
          .backgroundColor($r('app.color.paper'))
          .border({ width: 0.8, color: $r('app.color.line') })
          .stateStyles({
            pressed: {
              .backgroundColor($r('app.color.surface_muted'))
            }
          })
          .onClick(() => this.onOpen(item.memoId))
        }, (item: Memo) => item.memoId)

        if (this.more && !(!this.rows.length && this.loading)) {
          if (this.loading) {
            Row({ space: 8 }) {
              LoadingProgress().width(16).height(16).color($r('app.color.accent'))
              Text('加载更多…').fontSize(12.5).fontColor($r('app.color.muted'))
            }.padding({ top: 4, bottom: 4 })
          } else {
            Button(this.failed ? '加载失败，点此重试' : '查看更多', { type: ButtonType.Capsule })
              .fontSize(13)
              .height(32)
              .padding({ left: 14, right: 14 })
              .fontColor(this.failed ? $r('app.color.danger') : $r('app.color.link'))
              .backgroundColor(this.failed ? $r('app.color.danger_bg') : $r('app.color.tint'))
              .onClick(() => this.load())
          }
        }
      }.width('100%').alignItems(HorizontalAlign.Start).margin({ top: 8 })
    }
  }
}

@Component
export struct Detail {
  memoId: string = ''
  @Prop categories: Category[] = []
  onBack: () => void = () => {}
  onOpen: (id: string) => void = () => {}
  onAction: (name: string, memo: Memo) => void = () => {}
  onMedia: (items: Attachment[], index: number) => void = () => {}
  @State private memo?: Memo = undefined
  @State private local: boolean = false
  @State private error: string = ''
  private closed: boolean = false
  private readonly relatedLinks: LinksController = new LinksController()
  private readonly scroller: Scroller = new Scroller()
  private viewportHeight: number = 0

  aboutToAppear(): void {
    const cached = offline.cached(this.memoId)
    if (cached) this.memo = cached
    this.load()
  }
  aboutToDisappear(): void { this.closed = true }

  private async load(): Promise<void> {
    this.error = ''
    try {
      const memo = await api.get<Memo>('/memos/' + encodeURIComponent(this.memoId))
      if (this.closed) return
      this.memo = memo
      this.local = false
      offline.remember([memo])
    } catch (err) {
      if (this.closed) return
      if (err instanceof Unreachable) {
        this.memo = this.memo || offline.cached(this.memoId)
        this.local = !!this.memo
        this.error = '本机没有这条笔记的缓存，请联网后重试'
      } else if (!this.memo) {
        this.error = errorText(err as Error)
      }
    }
  }

  private category(id: string): string {
    return this.categories.find((c: Category) => c.categoryId === id)?.name || '查看分类'
  }

  private toast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message }) } catch (_) {}
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async source(url: string): Promise<void> {
    try {
      if (!/^https?:\/\//i.test(url)) throw new Error()
      await this.context().openLink(url)
    } catch (_) {
      this.toast('无法打开来源链接')
    }
  }

  private async openLocation(): Promise<void> {
    if (!this.memo?.location) return
    if (!validCoordinate(this.memo.location.latitude, this.memo.location.longitude)) {
      await this.copyLocation()
      return
    }
    try {
      await openLocationOnMap(this.context(), this.memo.location)
    } catch (err) {
      this.toast((err as Error).message || '无法在地图中打开位置')
    }
  }

  private async copyLocation(): Promise<void> {
    const loc = this.memo?.location
    if (!loc) return
    const text = [loc.name, loc.address].filter((v?: string) => !!(v && v.trim())).join(' ') ||
      formatLocationLabel(loc)
    if (!text) return
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text)
      await pasteboard.getSystemPasteboard().setData(data)
      this.toast('位置已复制')
    } catch (_) {
      this.toast('复制失败')
    }
  }

  private action(name: string): void {
    if (this.memo) this.onAction(name, this.memo)
  }

  @Builder
  menu() {
    Menu() {
      MenuItem({ content: '引用' }).onClick(() => this.action('quote'))
      MenuItem({ content: '复制正文' }).onClick(() => this.action('copy'))
      MenuItem({ content: '修改分类' }).onClick(() => this.action('category'))
      MenuItem({ content: '删除' }).contentFontColor($r('app.color.danger')).onClick(() => this.action('delete'))
    }
  }

  @Builder
  body(note: Memo) {
    Scroll(this.scroller) {
      Column({ space: 16 }) {
        Row({ space: 8 }) {
          Text(stamp(note.createdAt))
            .fontColor($r('app.color.muted'))
            .fontSize(AType.control)
          Blank()
          Text(note.isPublic ? '公开' : '私有')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(note.isPublic ? $r('app.color.link') : $r('app.color.muted'))
            .padding({ left: 8, right: 8, top: 2.5, bottom: 2.5 })
            .backgroundColor(note.isPublic ? $r('app.color.tint') : $r('app.color.surface_muted'))
            .borderRadius(ARadius.pill)
        }.width('100%').alignItems(VerticalAlign.Center)

        if (note.tags?.length || note.categoryId) {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            if (note.categoryId) {
              Text(this.category(note.categoryId))
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.category_fg'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .backgroundColor($r('app.color.category_bg'))
                .borderRadius(ARadius.sm)
                .margin({ right: 8, bottom: 6 })
                .onClick(() => this.action('category'))
            }
            ForEach(note.tags || [], (tag: Tag) => {
              Text('#' + tag.name)
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.link'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .backgroundColor($r('app.color.tint'))
                .borderRadius(ARadius.sm)
                .margin({ right: 8, bottom: 6 })
            }, (tag: Tag) => tag.tagId)
          }.width('100%')
        }

        Text(note.content || '附件笔记')
          .fontSize(16.5)
          .lineHeight(28.5)
          .fontColor($r('app.color.ink'))
          .copyOption(CopyOptions.LocalDevice)
          .enableDataDetector(true)
          .width('100%')

        if (note.attachments?.length) {
          AttachmentView({
            files: note.attachments,
            compact: false,
            onSelect: (items: Attachment[], index: number) => this.onMedia(items, index)
          })
        }

        if (formatLocationLabel(note.location)) {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.local'))
              .fontSize(17)
              .fontColor([$r('app.color.accent')])
            Column({ space: 2 }) {
              Text(formatLocationLabel(note.location))
                .fontSize(13.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (formatLocationSubtitle(note.location)) {
                Text(formatLocationSubtitle(note.location))
                  .fontSize(11.5)
                  .fontColor($r('app.color.muted'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (validCoordinate(note.location?.latitude, note.location?.longitude)) {
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.muted')])
            }
          }
          .width('100%')
          .padding({ left: 13, right: 13, top: 10, bottom: 10 })
          .backgroundColor($r('app.color.paper'))
          .borderRadius(ARadius.md)
          .border({ width: 0.8, color: $r('app.color.line') })
          .alignItems(VerticalAlign.Center)
          .onClick(() => this.openLocation())
        }

        if (note.source) {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(extractHost(note.source))
                .fontSize(13.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.link'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(note.source.trim())
                .fontSize(11.5)
                .fontColor($r('app.color.muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            SymbolGlyph($r('sys.symbol.arrow_up_right')).fontSize(15).fontColor([$r('app.color.link')])
          }
          .width('100%')
          .padding({ left: 13, right: 13, top: 10, bottom: 10 })
          .backgroundColor($r('app.color.paper'))
          .borderRadius(ARadius.md)
          .border({ width: 0.8, color: $r('app.color.line') })
          .onClick(() => this.source(note.source!.trim()))
        }

        if (note.updatedAt !== note.createdAt) {
          Text('最后编辑于 ' + stamp(note.updatedAt))
            .fontSize(12)
            .fontColor($r('app.color.muted'))
        }

        if (note.relations?.length) {
          Column({ space: 8 }) {
            Text('引用笔记')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.muted'))
            ForEach(note.relations, (linked: Memo) => {
              Row({ space: 10 }) {
                Row()
                  .width(3)
                  .height(34)
                  .borderRadius(2)
                  .backgroundColor($r('app.color.accent'))
                Text(linked.content || '附件笔记')
                  .fontSize(14.5)
                  .lineHeight(22)
                  .fontColor($r('app.color.ink'))
                  .layoutWeight(1)
                  .maxLines(4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ left: 12, right: 14, top: 11, bottom: 11 })
              .borderRadius(ARadius.md)
              .backgroundColor($r('app.color.tint'))
              .onClick(() => this.onOpen(linked.memoId))
            }, (linked: Memo) => linked.memoId)
          }.width('100%').alignItems(HorizontalAlign.Start)
        }

        if (!this.local) {
          Links({ memoId: this.memoId, kind: 'backlinks', onOpen: this.onOpen })
          Links({ memoId: this.memoId, kind: 'related', controller: this.relatedLinks, onOpen: this.onOpen })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .constraintSize({ maxWidth: 720 })
      .padding({ left: 20, right: 20, top: 14, bottom: 52 })
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .edgeEffect(AScroll.edge, AScroll.page)
    .onAreaChange((_oldArea: Area, area: Area) => {
      this.viewportHeight = Number(area.height)
    })
    .onScrollEdge((edge: Edge) => {
      if (edge === Edge.Bottom) {
        let overflow = false
        try {
          const offset = this.scroller.offset()?.yOffset ?? 0
          const contentH = this.scroller.contentSize().height
          overflow = offset > 20 && contentH > this.viewportHeight + 10
        } catch (_) {}
        if (overflow) this.relatedLinks.loadMore()
      }
    })
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        IconBtn({
          glyph: $r('sys.symbol.chevron_left'),
          label: '返回',
          tint: $r('app.color.ink'),
          tap: () => this.onBack()
        })
        Text('笔记详情')
          .fontColor($r('app.color.ink'))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
        Blank()
        if (this.memo) {
          Button('编辑', { type: ButtonType.Capsule })
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.link'))
            .backgroundColor($r('app.color.tint'))
            .height(32)
            .padding({ left: 14, right: 14 })
            .onClick(() => this.action('edit'))
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.more'))
              .fontSize(ASize.icon)
              .fontColor([$r('app.color.ink_secondary')])
          }
          .width(40)
          .height(40)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .stateStyles({
            pressed: {
              .backgroundColor($r('app.color.pressed'))
            }
          })
          .accessibilityText('更多操作')
          .bindMenu(this.menu)
        }
      }
      .width('100%')
      .padding({ left: 6, right: 8 })
      .height(ASize.header)
      .alignItems(VerticalAlign.Center)

      Divider().color($r('app.color.line'))

      if (this.memo) {
        if (this.local) {
          Row({ space: 6 }) {
            Row().width(6).height(6).borderRadius(3).backgroundColor($r('app.color.amber_fg'))
            Text('离线缓存 · 附件原图与关联笔记需联网查看')
              .fontSize(12)
              .fontColor($r('app.color.amber_fg'))
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.amber_bg'))
        }
        this.body(this.memo)
      } else if (this.error) {
        Column() {
          Blank()
          EmptyState({
            glyph: $r('sys.symbol.doc_text'),
            title: '无法打开笔记',
            subtitle: this.error,
            actionLabel: '重新加载',
            danger: true,
            onAction: () => this.load()
          })
          Blank()
        }.width('100%').layoutWeight(1)
      } else {
        Scroll() {
          DetailSkeleton()
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel'))
  }
}
