import { api } from '../core/Api'
import { appendPage, canLoad, filterLabel, memoListPath, currentTagNames } from '../core/Feed'
import { Memo, MemoFilter, MemoPage, Category, Attachment, Tag } from '../core/Models'
import { errorText } from '../core/Protocol'
import { MemoCard } from '../components/MemoCard'
import { Highlights } from '../discover/Highlights'

interface ListTags {
  tags: Tag[]
}

@Component
export struct Timeline {
  @Prop selected: string = ''
  @Prop categories: Category[] = []
  @Prop filter: MemoFilter = new MemoFilter()
  @Prop @Watch('changed') revision: number = 0
  @Prop rail: boolean = false
  onOpen: (id: string) => void = () => {}
  onRoute: (mode: string) => void = () => {}
  onCreate: (mode: string) => void = () => {}
  onAction: (name: string, item: Memo) => void = () => {}
  onMedia: (files: Attachment[], index: number) => void = () => {}
  @State private items: Memo[] = []
  @State private total: number = 0
  @State private loading: boolean = false
  @State private refreshing: boolean = false
  @State private more: boolean = true
  @State private error: string = ''
  @State private top: boolean = false
  @State private highlightId: number = 0
  private page: number = 0
  private generation: number = 0
  private scroll: Scroller = new Scroller()
  private current: string = ''
  private names: string[] = []

  aboutToAppear(): void { this.changed() }
  aboutToDisappear(): void { this.generation++ }

  private changed(): void {
    const current = memoListPath(this.filter, 1)
    if (current !== this.current) {
      this.items = []
      this.total = 0
      this.current = current
      if (this.page > 0) this.scroll.scrollEdge(Edge.Top)
    }
    this.load(true)
  }

  private async load(reset: boolean): Promise<void> {
    if (!reset && (this.loading || !this.more)) return
    const generation = ++this.generation
    if (reset) {
      this.page = 0
      this.more = true
    }
    const next = this.page + 1
    this.loading = true
    this.error = ''
    try {
      if (reset) {
        // A listing resolves unknown names by creating tags. Never send a stale persisted name.
        const all = this.filter.tagIds.length ? (await api.get<ListTags>('/tags')).tags : []
        if (generation !== this.generation) return
        this.names = currentTagNames(this.filter.tagIds, all)
        if (this.names.length !== this.filter.tagIds.length) throw new Error('标签已删除，请清除筛选或重新选择')
      }
      const result = await api.get<MemoPage>(memoListPath(this.filter, next, this.names))
      if (generation !== this.generation) return
      this.items = appendPage(reset ? [] : this.items, result)
      this.page = next
      this.total = result.pagination?.total ?? result.total ?? this.items.length
      this.more = canLoad(result, next)
      if (reset && this.refreshing) this.highlightId++
    } catch (err) {
      if (generation === this.generation) this.error = errorText(err as Error)
    } finally {
      if (generation === this.generation) {
        this.loading = false
        this.refreshing = false
      }
    }
  }

  private category(id: string): string {
    return this.categories.find((item: Category) => item.categoryId === id)?.name || ''
  }

  @Builder
  navigation() {
    Menu() {
      MenuItem({ content: '复习卡片', startIcon: $r('app.media.ic_review') }).onClick(() => this.onRoute('reviews'))
      MenuItem({ content: '记录与回顾', startIcon: $r('app.media.ic_chart') }).onClick(() => this.onRoute('insights'))
      MenuItem({ content: '账户与设置', startIcon: $r('app.media.ic_person') }).onClick(() => this.onRoute('settings'))
    }
  }

  @Builder
  header() {
    Row() {
      if (!this.rail) {
        Image($r('app.media.logo')).width(35).height(35).borderRadius(11).margin({ right: 8 })
          .accessibilityText('复习、回顾与设置').bindMenu(this.navigation)
      }
      Text('笔记').fontSize(23).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        .onClick(() => this.scroll.scrollEdge(Edge.Top))
      if (this.total > 0) {
        Text(this.total.toString()).fontColor($r('app.color.muted')).fontSize(12).margin({ left: 6 })
      }
      Blank()
      Image($r('app.media.ic_search')).width(42).height(44).padding(10).accessibilityText('搜索')
        .onClick(() => this.onRoute('search'))
      Image($r('app.media.ic_filter')).width(42).height(44).padding(10).accessibilityText('筛选与排序')
        .onClick(() => this.onRoute('filter'))
      if (!this.rail) {
        Image($r('app.media.ic_more')).width(38).height(44).padding(9).accessibilityText('更多功能')
          .bindMenu(this.navigation)
      }
    }.width('100%').height(60).padding({ left: 16, right: 7 })
    if (filterLabel(this.filter)) {
      Row() {
        Text(filterLabel(this.filter)).fontSize(13).fontColor($r('app.color.link')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).onClick(() => this.onRoute('filter'))
        Text('清除').fontSize(13).fontColor($r('app.color.muted')).padding(9).onClick(() => this.onRoute('reset'))
      }.width('100%').padding({ left: 18, right: 8, bottom: 6 })
    }
  }

  @Builder
  tool(icon: Resource, name: string, mode: string) {
    Image(icon).width(44).height(46).padding(11).accessibilityText(name).focusable(true)
      .onClick(() => this.onCreate(mode))
  }

  @Builder
  composer() {
    Row() {
      this.tool($r('app.media.ic_picture'), '插入图片或视频', 'image')
      this.tool($r('app.media.ic_scan'), '识别图片文字', 'ocr')
      this.tool($r('app.media.ic_mic'), '语音笔记', 'voice')
      Blank()
      Button({ type: ButtonType.Capsule }) {
        Row({ space: 5 }) {
          Image($r('app.media.ic_pen')).width(18).height(18)
          Text('写笔记').fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
        }
      }.height(44).padding({ left: 13, right: 13 }).backgroundColor($r('app.color.accent'))
        .onClick(() => this.onCreate('text'))
    }.width('100%').backgroundColor($r('app.color.panel')).borderRadius(28)
      .padding({ left: 7, right: 6, top: 4, bottom: 4 }).border({ width: 1, color: $r('app.color.line') })
  }

  @Builder
  footer() {
    Column({ space: 10 }) {
      if (this.loading) {
        LoadingProgress().color($r('app.color.accent')).width(30).height(30)
      } else if (this.error) {
        Text(this.error).fontColor($r('app.color.danger')).fontSize(14)
        Button('重试').backgroundColor($r('app.color.tint')).fontColor($r('app.color.link'))
          .onClick(() => this.load(!this.items.length || this.page === 0))
      } else if (!this.items.length) {
        Text(filterLabel(this.filter) ? '没有符合条件的笔记' : '写下第一条笔记')
          .fontSize(17).fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
        Text(filterLabel(this.filter) ? '试试更换筛选条件' : '随手记下一个想法，或录一段声音。')
          .fontSize(13).fontColor($r('app.color.muted'))
      } else if (this.more) {
        Button('加载更多').fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
          .onClick(() => this.load(false))
      } else {
        Text('共 ' + this.total + ' 条笔记').fontSize(12).fontColor($r('app.color.muted'))
      }
    }.width('100%').padding({ top: this.items.length ? 10 : 48, bottom: 16 })
  }

  build() {
    Column() {
      this.header()
      Stack({ alignContent: Alignment.BottomEnd }) {
        Refresh({ refreshing: $$this.refreshing }) {
          List({ space: 10, scroller: this.scroll }) {
            if (!filterLabel(this.filter)) {
              ListItem() {
                Column() {
                  ForEach([this.highlightId], (id: number) => {
                    Highlights({ onOpen: this.onOpen })
                  }, (id: number) => id.toString())
                }.width('100%')
              }
            }
            ForEach(this.items, (item: Memo) => {
              ListItem() {
                MemoCard({ memo: item, category: this.category(item.categoryId || ''),
                  selected: this.selected === item.memoId, onOpen: this.onOpen, onMedia: this.onMedia, onAction: this.onAction })
              }
            }, (item: Memo) => item.memoId + '-' + item.updatedAt)
            ListItem() { this.footer() }
          }.width('100%').height('100%').scrollBar(BarState.Off)
          .onDidScroll(() => {
            const y = this.scroll.currentOffset().yOffset
            if (this.top !== (y > 430)) this.top = y > 430
          })
          .onReachEnd(() => {
            if (this.items.length && !this.error) this.load(false)
          })
        }.width('100%').height('100%').onRefreshing(() => this.load(true))
        if (this.top) {
          Button('↑', { type: ButtonType.Circle }).width(42).height(42).fontSize(21)
            .margin({ bottom: 12, right: 6 }).accessibilityText('回到顶部')
            .backgroundColor($r('app.color.accent')).onClick(() => this.scroll.scrollEdge(Edge.Top))
        }
      }.width('100%').layoutWeight(1).padding({ left: 12, right: 12 })
      Column() { this.composer() }.width('100%').padding({ left: 10, right: 10, top: 8, bottom: 10 })
    }.width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}
