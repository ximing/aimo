import { common } from '@kit.AbilityKit'
import { systemShare } from '@kit.ShareKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { api, Unreachable } from '../core/Api'
import { offline } from '../core/Offline'
import { Memo, MemoPage, Category, Attachment, Tag } from '../core/Models'
import { errorText, mediaUrl } from '../core/Protocol'
import { appendPage, briefSize, canLoad, stamp } from '../core/Feed'

@Component
struct Links {
  memoId: string = ''
  kind: string = 'related'
  onOpen: (id: string) => void = () => {}
  @State private rows: Memo[] = []
  @State private failed: boolean = false
  @State private loading: boolean = false
  @State private more: boolean = true
  private page: number = 0
  private closed: boolean = false

  aboutToAppear(): void { this.load() }
  aboutToDisappear(): void { this.closed = true }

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
      this.failed = true
    } finally {
      this.loading = false
    }
  }

  build() {
    if (this.rows.length || this.loading || this.failed) {
      Column({ space: 10 }) {
        Divider().color($r('app.color.line')).margin({ bottom: 10 })
        Text(this.kind === 'backlinks' ? '引用这条笔记' : '相关笔记')
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        ForEach(this.rows, (item: Memo) => {
          Column({ space: 6 }) {
            Text(item.content).fontSize(15).lineHeight(23).fontColor($r('app.color.ink')).maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 10 }) {
              Text(stamp(item.createdAt)).fontSize(12).fontColor($r('app.color.muted'))
              if (item.relevanceScore !== undefined) {
                Text('相关度 ' + Math.round(item.relevanceScore * 100) + '%')
                  .fontColor($r('app.color.link')).fontSize(12)
              }
            }
          }.alignItems(HorizontalAlign.Start).width('100%').padding(14).borderRadius(12)
          .backgroundColor($r('app.color.paper')).onClick(() => this.onOpen(item.memoId))
        }, (item: Memo) => item.memoId)
        if (this.more) {
          Button(this.loading ? '加载中…' : this.failed ? '加载失败，重试' : '查看更多')
            .fontSize(14).fontColor($r('app.color.link')).backgroundColor($r('app.color.tint'))
            .enabled(!this.loading).onClick(() => this.load())
        }
      }.width('100%').alignItems(HorizontalAlign.Start).margin({ top: 12 })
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

  aboutToAppear(): void { this.load() }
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
        this.memo = offline.cached(this.memoId)
        this.local = !!this.memo
        this.error = '本机没有这条笔记的缓存，请联网后重试'
      } else {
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

  private async share(): Promise<void> {
    if (!this.memo) return
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT, content: this.memo.content
      })
      await new systemShare.ShareController(data).show(this.context(), {})
    } catch (_) {
      this.toast('无法打开分享，请尝试复制正文')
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
  attachment(file: Attachment, index: number) {
    if (file.type.startsWith('image/')) {
      Image(mediaUrl(file.url)).objectFit(ImageFit.Contain).width('100%').autoResize(true)
        .constraintSize({ minHeight: 120, maxHeight: 360 }).backgroundColor($r('app.color.paper'))
        .borderRadius(12).accessibilityText(file.filename).onClick(() => this.onMedia(this.memo?.attachments || [], index))
    } else {
      Row({ space: 12 }) {
        Text(file.type.startsWith('audio/') ? '▷ 录音' : file.type.startsWith('video/') ? '▷ 视频' : '附件')
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.link'))
        Column({ space: 5 }) {
          Text(file.filename).maxLines(1).fontSize(14).fontColor($r('app.color.ink'))
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(briefSize(file.size)).fontSize(12).fontColor($r('app.color.muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.padding(14).width('100%').backgroundColor($r('app.color.tint')).borderRadius(12)
      .onClick(() => this.onMedia(this.memo?.attachments || [], index))
    }
  }

  @Builder
  body(note: Memo) {
    Scroll() {
      Column({ space: 16 }) {
        Row({ space: 8 }) {
          Text(stamp(note.createdAt)).fontColor($r('app.color.muted')).fontSize(13)
          Blank()
          Text(note.isPublic ? '公开' : '私有').fontSize(12).fontColor($r('app.color.muted'))
        }.width('100%')
        if (note.tags?.length || note.categoryId) {
          Flex({ wrap: FlexWrap.Wrap }) {
            if (note.categoryId) {
              Text(this.category(note.categoryId)).fontSize(13).fontColor($r('app.color.ink'))
                .margin({ right: 10, bottom: 4 }).onClick(() => this.action('category'))
            }
            ForEach(note.tags || [], (tag: Tag) => {
              Text('#' + tag.name).fontSize(13).fontColor($r('app.color.link')).margin({ right: 10, bottom: 4 })
            }, (tag: Tag) => tag.tagId)
          }
        }
        Text(note.content).fontSize(18).lineHeight(31).fontColor($r('app.color.ink'))
          .copyOption(CopyOptions.LocalDevice).enableDataDetector(true)
        ForEach(note.attachments || [], (file: Attachment, index: number) => {
          this.attachment(file, index)
        }, (file: Attachment) => file.attachmentId)
        if (note.source) {
          Text('来源  ↗   ' + note.source).fontColor($r('app.color.link')).fontSize(14)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).onClick(() => this.source(note.source!.trim()))
        }
        if (note.updatedAt !== note.createdAt) {
          Text('编辑于 ' + stamp(note.updatedAt)).fontSize(12).fontColor($r('app.color.muted'))
        }
        ForEach(note.relations || [], (linked: Memo) => {
          Text('↳  ' + linked.content).fontSize(15).lineHeight(23).fontColor($r('app.color.ink')).width('100%')
            .padding(14).borderRadius(12).backgroundColor($r('app.color.tint'))
            .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis }).onClick(() => this.onOpen(linked.memoId))
        }, (linked: Memo) => linked.memoId)
        if (!this.local) {
          Links({ memoId: this.memoId, kind: 'backlinks', onOpen: this.onOpen })
          Links({ memoId: this.memoId, kind: 'related', onOpen: this.onOpen })
        }
      }.alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: 730 })
      .padding({ left: 22, right: 22, top: 10, bottom: 48 })
    }.width('100%').layoutWeight(1).align(Alignment.Top)
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        Image($r('app.media.ic_back')).width(44).height(44).padding(10).accessibilityText('返回').onClick(this.onBack)
        Text('笔记').fontColor($r('app.color.ink')).fontSize(18).fontWeight(FontWeight.Bold)
        Blank()
        if (this.memo) {
          Image($r('app.media.ic_share')).width(42).height(44).padding(11).accessibilityText('分享正文')
            .onClick(() => this.share())
          Button('编辑').fontSize(14).fontColor($r('app.color.link')).backgroundColor($r('app.color.tint'))
            .height(34).onClick(() => this.action('edit'))
          Image($r('app.media.ic_more')).width(44).height(44).padding(10).accessibilityText('更多操作')
            .bindMenu(this.menu)
        }
      }.width('100%').padding({ left: 6, right: 6 }).height(58)
      if (this.memo) {
        if (this.local) {
          Text('离线缓存 · 附件预览和更多关联笔记需联网').fontSize(13).fontColor($r('app.color.muted')).padding(8)
        }
        this.body(this.memo)
      } else {
        Blank()
        if (this.error) {
          Text(this.error).fontSize(15).fontColor($r('app.color.muted')).padding(18)
          Button('重新加载').backgroundColor($r('app.color.accent')).onClick(() => this.load())
        } else {
          LoadingProgress().width(32).height(32).color($r('app.color.accent'))
        }
        Blank()
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel'))
  }
}
