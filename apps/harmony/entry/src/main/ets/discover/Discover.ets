import { preferences } from '@kit.ArkData'
import { MemoCard } from '../components/MemoCard'
import { api } from '../core/Api'
import { memCache } from '../core/Cache'
import { appendPage } from '../core/Feed'
import { Category, Memo, MemoFilter, MemoPage } from '../core/Models'
import { dayKey, midnight, remember, reviewPath, reviewTime, shiftDay, vectorRequest } from './Discovery'
import { copyFilter, FilterOptions } from './FilterOptions'
import { Insights } from './Highlights'
import { TimelineSkeleton } from '../design/Skeleton'
import { EmptyState, IconBtn } from '../design/UiKit'
import { ARadius, ASize } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

interface ReviewCard {
  memoId: string
  title: string
  content: string
  reviewedAt: string | null
  status: string
  memo?: Memo | null
}

interface ReviewData {
  cards: ReviewCard[]
}

interface ReviewItem {
  memo: Memo
  status: string
  done: boolean
}

function categoryName(categories: Category[], memo: Memo): string {
  return categories.find((item: Category) => item.categoryId === memo.categoryId)?.name || ''
}

function reviewItem(card: ReviewCard, memo: Memo): ReviewItem {
  const done = card.status === 'reviewed'
  const status = done ? '已复习 ' + (card.reviewedAt ? reviewTime(card.reviewedAt) : '') : '待复习'
  return { memo: memo, status: status, done: done }
}

async function hydrate(card: ReviewCard): Promise<ReviewItem> {
  if (card.memo && card.memo.memoId) {
    return reviewItem(card, card.memo)
  }
  try {
    const memo = await api.get<Memo>('/memos/' + encodeURIComponent(card.memoId))
    return reviewItem(card, memo)
  } catch {
    // Older servers return only a preview. A missing memo must not hide the rest.
    return reviewItem(card, {
      memoId: card.memoId, content: card.content || card.title, type: 'text', uid: '',
      createdAt: 0, updatedAt: 0
    })
  }
}

async function hydrateAll(cards: ReviewCard[], concurrency: number = 4): Promise<ReviewItem[]> {
  if (!cards.length) {
    return []
  }
  const results: (ReviewItem | undefined)[] = []
  for (let i = 0; i < cards.length; i++) {
    results.push(undefined)
  }
  let cursor = 0
  const workerCount = Math.min(concurrency, cards.length)
  const workers: Promise<void>[] = []
  for (let i = 0; i < workerCount; i++) {
    workers.push((async (): Promise<void> => {
      while (cursor < cards.length) {
        const idx = cursor++
        results[idx] = await hydrate(cards[idx])
      }
    })())
  }
  await Promise.all(workers)
  const out: ReviewItem[] = []
  for (let i = 0; i < results.length; i++) {
    const item = results[i]
    if (item) {
      out.push(item)
    }
  }
  return out
}

@Component
struct Reviews {
  @Prop @Watch('rebuildCategories') categories: Category[] = []
  onOpen: (memoId: string) => void = () => {}
  @State private day: string = dayKey()
  @State private rows: ReviewItem[] = []
  @State private loading: boolean = true
  @State private failed: boolean = false
  @State private categoryMap: Record<string, string> = {}
  private request: number = 0

  private rebuildCategories(): void {
    const map: Record<string, string> = {}
    for (const item of this.categories) {
      map[item.categoryId] = item.name
    }
    this.categoryMap = map
  }

  aboutToAppear(): void {
    this.rebuildCategories()
    this.load(this.day)
  }

  aboutToDisappear(): void {
    this.request++
  }

  private async load(value: string, force: boolean = false): Promise<void> {
    const request = ++this.request
    const today = dayKey()
    this.day = value > today ? today : value
    const cacheKey = 'reviews.' + this.day
    if (!force) {
      const cached = memCache.get<ReviewItem[]>(cacheKey)
      if (cached) {
        this.rows = cached
        this.loading = false
        this.failed = false
        return
      }
    }
    this.loading = true
    this.failed = false
    this.rows = []
    try {
      const reply = await api.get<ReviewData>(reviewPath(this.day, today))
      if (request !== this.request) {
        return
      }
      const rows = await hydrateAll(reply.cards, 4)
      const ttl = this.day === today ? 60 * 1000 : 10 * 60 * 1000
      memCache.set<ReviewItem[]>(cacheKey, rows, ttl)
      if (request === this.request) {
        this.rows = rows
      }
    } catch {
      if (request === this.request) {
        this.failed = true
      }
    } finally {
      if (request === this.request) {
        this.loading = false
      }
    }
  }

  private reviewedCount(): number {
    return this.rows.filter((item: ReviewItem) => item.done).length
  }

  private jump(): void {
    this.getUIContext().showDatePickerDialog({
      selected: midnight(this.day),
      end: new Date(),
      onDateAccept: (value: Date) => { this.load(dayKey(value)) }
    })
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Button('‹', { type: ButtonType.Circle })
          .width(36)
          .height(36)
          .fontSize(22)
          .fontColor($r('app.color.ink_secondary'))
          .backgroundColor($r('app.color.surface_muted'))
          .accessibilityText('前一天')
          .onClick(() => { this.load(shiftDay(this.day, -1)) })

        Column({ space: 2 }) {
          Row({ space: 4 }) {
            Text(this.day === dayKey() ? '今天' : this.day)
              .minFontSize(12)
              .maxFontSize(16)
              .maxLines(1)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
            Text('▾').fontSize(12).fontColor($r('app.color.muted'))
          }
          Text(this.loading ? '正在加载…' : this.failed ? '加载失败' :
            this.rows.length ? '已复习 ' + this.reviewedCount() + ' / ' + this.rows.length + ' 张' : '无复习卡片')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
        }
        .layoutWeight(1)
        .padding({ top: 4, bottom: 4 })
        .onClick(() => this.jump())
        .accessibilityText('选择复习日期 ' + this.day)

        Button('›', { type: ButtonType.Circle })
          .width(36)
          .height(36)
          .fontSize(22)
          .fontColor(this.day < dayKey() ? $r('app.color.ink_secondary') : $r('app.color.muted'))
          .backgroundColor($r('app.color.surface_muted'))
          .opacity(this.day < dayKey() ? 1 : 0.4)
          .accessibilityText('后一天')
          .enabled(this.day < dayKey())
          .onClick(() => { this.load(shiftDay(this.day, 1)) })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.lg)
      .border({ width: 0.8, color: $r('app.color.line') })

      if (this.loading) {
        Scroll() {
          TimelineSkeleton({ count: 3 })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      } else if (this.failed) {
        EmptyState({
          glyph: $r('sys.symbol.clock'),
          title: '未能获取复习记录',
          subtitle: '请检查网络连接后重试。',
          actionLabel: '重新加载',
          danger: true,
          onAction: () => { this.load(this.day, true) }
        })
      } else if (!this.rows.length) {
        EmptyState({
          glyph: $r('sys.symbol.clock'),
          title: '这一天没有复习卡片',
          subtitle: '可切换其他日期查看历史复习记录。'
        })
      } else {
        List({ space: 12 }) {
          ForEach(this.rows, (item: ReviewItem) => {
            ListItem() {
              Column({ space: 6 }) {
                Row({ space: 6 }) {
                  Row()
                    .width(6)
                    .height(6)
                    .borderRadius(3)
                    .backgroundColor(item.done ? $r('app.color.accent') : $r('app.color.amber_fg'))
                  Text(item.status)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(item.done ? $r('app.color.link') : $r('app.color.amber_fg'))
                }.padding({ left: 4 })

                if (item.memo.createdAt) {
                  MemoCard({ memo: item.memo, category: this.categoryMap[item.memo.categoryId || ''] || '', onOpen: this.onOpen })
                } else {
                  Text(item.memo.content || '打开原笔记')
                    .width('100%')
                    .padding(16)
                    .fontSize(15.5)
                    .lineHeight(24)
                    .fontColor($r('app.color.ink'))
                    .backgroundColor($r('app.color.panel'))
                    .borderRadius(ARadius.lg)
                    .border({ width: 0.8, color: $r('app.color.line') })
                    .onClick(() => this.onOpen(item.memo.memoId))
                }
              }.alignItems(HorizontalAlign.Start).width('100%')
            }
          }, (item: ReviewItem, index: number) => item.memo.memoId + '-' + index)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(AScroll.edge, AScroll.page)
        .contentEndOffset(24)
      }
    }.width('100%').height('100%').padding({ left: 14, right: 14, top: 8 })
  }
}

@Component
struct SearchPanel {
  initialFilter: MemoFilter = new MemoFilter()
  uid: string = ''
  @Prop @Watch('rebuildCategories') categories: Category[] = []
  onOpen: (memoId: string) => void = () => {}
  @State private query: string = ''
  @State private filter: MemoFilter = new MemoFilter()
  @State private editing: boolean = false
  @State private rows: Memo[] = []
  @State private recent: string[] = []
  @State private loading: boolean = false
  @State private failed: boolean = false
  @State private more: boolean = false
  @State private page: number = 0
  @State private categoryMap: Record<string, string> = {}
  private request: number = 0
  private store?: preferences.Preferences

  private rebuildCategories(): void {
    const map: Record<string, string> = {}
    for (const item of this.categories) {
      map[item.categoryId] = item.name
    }
    this.categoryMap = map
  }

  aboutToAppear(): void {
    this.rebuildCategories()
    this.filter = copyFilter(this.initialFilter, true)
    const context = this.getUIContext().getHostContext()
    if (context && this.uid) {
      try {
        this.store = preferences.getPreferencesSync(context, { name: 'search_history' })
        const saved = this.store.getSync(this.uid, '[]') as string
        this.recent = (JSON.parse(saved) as string[]).slice(0, 10)
      } catch {
        this.recent = []
      }
    }
  }

  aboutToDisappear(): void {
    this.request++
  }

  private keep(terms: string[]): void {
    this.recent = terms
    if (this.store && this.uid) {
      try {
        this.store.putSync(this.uid, JSON.stringify(terms))
        this.store.flush().catch(() => {})
      } catch {
        // Recent searches remain available in memory when preferences are unavailable.
      }
    }
  }

  private reset(value: string): void {
    this.request++
    this.query = value
    this.page = 0
    this.more = false
    this.failed = false
    this.loading = false
    this.rows = []
  }

  private async search(next: boolean = false): Promise<void> {
    const term = this.query.trim()
    if (!term || (next && (this.loading || !this.more))) {
      return
    }
    if (!next) {
      this.reset(term)
      this.getUIContext().getFocusController().clearFocus()
    }
    const request = ++this.request
    this.loading = true
    this.failed = false
    try {
      const body = vectorRequest(term, this.page + 1, this.filter.categoryId,
        this.filter.startDate, this.filter.endDate)
      const reply = await api.post<MemoPage>('/memos/search/vector', body)
      if (request !== this.request) {
        return
      }
      const merged = appendPage(this.rows, reply)
      // The vector endpoint estimates the total with at most 1,000 hits.
      this.more = reply.items.length === body.limit && merged.length > this.rows.length
      this.rows = merged
      this.page = body.page
      if (!next) {
        this.keep(remember(this.recent, term))
      }
    } catch {
      if (request === this.request) {
        this.failed = true
      }
    } finally {
      if (request === this.request) {
        this.loading = false
      }
    }
  }

  private hasScope(): boolean {
    return !!(this.filter.categoryId || this.filter.startDate || this.filter.endDate)
  }

  private description(): string {
    const parts: string[] = []
    if (this.filter.categoryName) {
      parts.push(this.filter.categoryName)
    }
    if (this.filter.startDate || this.filter.endDate) {
      parts.push((this.filter.startDate || '起始') + ' 至 ' + (this.filter.endDate || '今天'))
    }
    return parts.length > 0 ? parts.join(' · ') : '限定分类与日期'
  }

  @Builder
  private history() {
    Row() {
      Text('最近搜索')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
      Blank()
      Button('清除全部', { type: ButtonType.Normal })
        .fontSize(12.5)
        .height(28)
        .backgroundColor(Color.Transparent)
        .fontColor($r('app.color.link'))
        .onClick(() => this.keep([]))
    }.width('100%').padding({ top: 4 })

    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.recent, (term: string) => {
        Row({ space: 2 }) {
          Text(term)
            .fontSize(13.5)
            .fontColor($r('app.color.ink'))
            .padding({ left: 12, top: 6, bottom: 6 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '78%' })
            .onClick(() => {
              this.query = term
              this.search()
            })
          Button('×', { type: ButtonType.Circle })
            .fontSize(15)
            .width(30)
            .height(30)
            .fontColor($r('app.color.muted'))
            .backgroundColor(Color.Transparent)
            .accessibilityText('删除历史记录 ' + term)
            .onClick(() => this.keep(this.recent.filter((item: string) => item !== term)))
        }
        .backgroundColor($r('app.color.panel'))
        .borderRadius(ARadius.pill)
        .border({ width: 0.8, color: $r('app.color.line') })
        .margin({ right: 8, bottom: 8 })
      }, (term: string) => term)
    }.width('100%')
  }

  @Builder
  private results() {
    List({ space: 10 }) {
      if (!this.loading && !this.failed && !this.page && this.recent.length > 0) {
        ListItem() {
          Column({ space: 8 }) {
            this.history()
          }.width('100%')
        }
      }
      ForEach(this.rows, (memo: Memo) => {
        ListItem() {
          Column({ space: 6 }) {
            if (memo.relevanceScore !== undefined) {
              Text('语义相关 ' + Math.round(memo.relevanceScore * 100) + '%')
                .fontSize(11.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.link'))
                .padding({ left: 8, right: 8, top: 2.5, bottom: 2.5 })
                .backgroundColor($r('app.color.tint'))
                .borderRadius(ARadius.pill)
                .margin({ left: 2 })
            }
            MemoCard({ memo: memo, category: this.categoryMap[memo.categoryId || ''] || '', onOpen: this.onOpen })
          }.alignItems(HorizontalAlign.Start).width('100%')
        }
      }, (memo: Memo) => memo.memoId)
      ListItem() {
        Column() {
          if (this.loading && !this.rows.length) {
            TimelineSkeleton({ count: 3 })
          } else if (this.loading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color($r('app.color.accent'))
              Text('加载更多结果…').fontSize(13).fontColor($r('app.color.muted'))
            }.padding({ top: 10, bottom: 10 })
          } else if (this.failed) {
            EmptyState({
              glyph: $r('sys.symbol.magnifyingglass'),
              title: '搜索失败',
              subtitle: '请检查网络后重新尝试语义搜索。',
              actionLabel: '重试',
              danger: true,
              onAction: () => { this.search(this.page !== 0) }
            })
          } else if (this.more) {
            Button('加载更多', { type: ButtonType.Capsule })
              .fontSize(13)
              .height(34)
              .padding({ left: 16, right: 16 })
              .fontColor($r('app.color.link'))
              .backgroundColor($r('app.color.tint'))
              .onClick(() => { this.search(true) })
          } else if (this.page) {
            if (this.rows.length) {
              Text('已加载全部结果')
                .padding({ top: 10, bottom: 14 })
                .fontColor($r('app.color.muted'))
                .fontSize(12.5)
            } else {
              EmptyState({
                glyph: $r('sys.symbol.magnifyingglass'),
                title: '未找到相关笔记',
                subtitle: '试试换一种表达，或放宽分类与日期范围。'
              })
            }
          } else if (!this.recent.length && !this.query) {
            EmptyState({
              glyph: $r('sys.symbol.magnifyingglass'),
              title: '语义搜索',
              subtitle: '输入关键词或一句话，查找意思相近的笔记。'
            })
          }
        }.width('100%')
      }
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(AScroll.edge, AScroll.page)
    .contentEndOffset(24)
    .onReachEnd(() => {
      if (this.more && !this.failed && !this.loading && !this.editing) {
        this.search(true)
      }
    })
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(16)
            .fontColor([$r('app.color.muted')])
            .margin({ left: 12 })
          TextInput({ text: this.query, placeholder: '搜索笔记内容或语义…' })
            .id('aimo-search')
            .defaultFocus(true)
            .fontSize(15)
            .fontColor($r('app.color.ink'))
            .placeholderColor($r('app.color.muted'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 4, right: 8 })
            .enabled(!this.editing)
            .layoutWeight(1)
            .height(42)
            .maxLength(256)
            .enterKeyType(EnterKeyType.Search)
            .cancelButton({ style: CancelButtonStyle.INPUT })
            .onChange((value: string) => this.reset(value))
            .onSubmit(() => { this.search() })
        }
        .layoutWeight(1)
        .backgroundColor($r('app.color.panel'))
        .borderRadius(ARadius.md)
        .border({ width: 0.8, color: $r('app.color.line') })

        Button('搜索', { type: ButtonType.Normal })
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .height(42)
          .padding({ left: 14, right: 14 })
          .borderRadius(ARadius.md)
          .enabled(this.query.trim().length > 0 && !this.editing)
          .onClick(() => { this.search() })
      }.width('100%').padding({ left: 14, right: 14, top: 8 })

      Row() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
            .fontSize(14)
            .fontColor([this.hasScope() || this.editing ? $r('app.color.link') : $r('app.color.muted')])
          Text(this.editing ? '收起筛选条件' : this.description())
            .fontSize(13)
            .fontWeight(this.hasScope() ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.hasScope() || this.editing ? $r('app.color.link') : $r('app.color.ink_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.editing ? '▴' : '▾')
            .fontSize(12)
            .fontColor(this.hasScope() || this.editing ? $r('app.color.link') : $r('app.color.muted'))
        }
        .padding({ left: 11, right: 11, top: 6, bottom: 6 })
        .backgroundColor(this.hasScope() || this.editing ? $r('app.color.tint') : $r('app.color.panel'))
        .borderRadius(ARadius.pill)
        .border({ width: 0.8, color: this.hasScope() || this.editing ? $r('app.color.accent') : $r('app.color.line') })
        .onClick(() => {
          this.getUIContext().getFocusController().clearFocus()
          this.editing = !this.editing
        })
      }.width('100%').padding({ left: 14, right: 14, bottom: 2 })

      if (this.editing) {
        FilterOptions({
          initialFilter: this.filter,
          searchOnly: true,
          onApply: (value: MemoFilter) => {
            this.filter = value
            this.editing = false
            this.search()
          }
        }).layoutWeight(1)
      }
      Column() {
        this.results()
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 14, right: 14 })
      .visibility(this.editing ? Visibility.None : Visibility.Visible)
    }.width('100%').height('100%')
  }
}

@Component
export struct Discover {
  mode: string = 'search'
  initialFilter: MemoFilter = new MemoFilter()
  uid: string = ''
  onApply: (value: MemoFilter) => void = () => {}
  @Prop categories: Category[] = []
  onOpen: (memoId: string) => void = () => {}
  onBack: () => void = () => {}

  private title(): string {
    if (this.mode === 'filter') {
      return '筛选与排序'
    }
    if (this.mode === 'reviews') {
      return '复习卡片'
    }
    return this.mode === 'insights' ? '记录与回顾' : '语义搜索'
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
        Text(this.title())
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
      }
      .width('100%')
      .height(ASize.header)
      .padding({ left: 6, right: 12 })
      .alignItems(VerticalAlign.Center)

      Divider().color($r('app.color.line'))

      Column() {
        if (this.mode === 'filter') {
          FilterOptions({ initialFilter: this.initialFilter, onApply: this.onApply })
        } else if (this.mode === 'reviews') {
          Reviews({ categories: this.categories, onOpen: this.onOpen })
        } else if (this.mode === 'insights') {
          Insights({ onOpen: this.onOpen })
        } else {
          SearchPanel({ categories: this.categories, initialFilter: this.initialFilter, uid: this.uid, onOpen: this.onOpen })
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}
