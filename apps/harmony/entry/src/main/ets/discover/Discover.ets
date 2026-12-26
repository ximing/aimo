import { preferences } from '@kit.ArkData'
import { MemoCard } from '../components/MemoCard'
import { api } from '../core/Api'
import { appendPage } from '../core/Feed'
import { Category, Memo, MemoFilter, MemoPage } from '../core/Models'
import { dayKey, midnight, remember, reviewPath, reviewTime, shiftDay, vectorRequest } from './Discovery'
import { copyFilter, FilterOptions } from './FilterOptions'
import { Insights } from './Highlights'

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
}

function categoryName(categories: Category[], memo: Memo): string {
  return categories.find((item: Category) => item.categoryId === memo.categoryId)?.name || ''
}

function reviewItem(card: ReviewCard, memo: Memo): ReviewItem {
  const status = card.status === 'reviewed' ?
    '已复习 ' + (card.reviewedAt ? reviewTime(card.reviewedAt) : '') : '待复习'
  return { memo: memo, status: status }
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

@Component
struct Reviews {
  @Prop categories: Category[] = []
  onOpen: (memoId: string) => void = () => {}
  @State private day: string = dayKey()
  @State private rows: ReviewItem[] = []
  @State private loading: boolean = true
  @State private failed: boolean = false
  private request: number = 0

  aboutToAppear(): void {
    this.load(this.day)
  }

  aboutToDisappear(): void {
    this.request++
  }

  private async load(value: string): Promise<void> {
    const request = ++this.request
    const today = dayKey()
    this.day = value > today ? today : value
    this.loading = true
    this.failed = false
    this.rows = []
    try {
      const reply = await api.get<ReviewData>(reviewPath(this.day, today))
      if (request !== this.request) {
        return
      }
      const rows = await Promise.all(reply.cards.map((card: ReviewCard) => hydrate(card)))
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

  private jump(): void {
    this.getUIContext().showDatePickerDialog({
      selected: midnight(this.day),
      end: new Date(),
      onDateAccept: (value: Date) => { this.load(dayKey(value)) }
    })
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Button('前一天').fontSize(14).fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
          .onClick(() => { this.load(shiftDay(this.day, -1)) })
        Column({ space: 3 }) {
          Text(this.day === dayKey() ? '今天' : this.day)
            .minFontSize(12).maxFontSize(16).maxLines(1).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(this.loading ? '加载中' : this.failed ? '加载失败' : this.rows.length + ' 张')
            .fontSize(12).fontColor($r('app.color.muted'))
        }.layoutWeight(1).onClick(() => this.jump()).accessibilityText('选择复习日期 ' + this.day)
        Button('后一天').fontSize(14).fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
          .enabled(this.day < dayKey()).onClick(() => { this.load(shiftDay(this.day, 1)) })
      }.width('100%')
      if (this.loading) {
        LoadingProgress().width(30).height(30).color($r('app.color.accent'))
      } else if (this.failed) {
        Button('未能获取复习记录，重试').fontColor($r('app.color.danger')).backgroundColor(Color.Transparent)
          .onClick(() => { this.load(this.day) })
      } else if (!this.rows.length) {
        Text('这一天没有复习卡片').fontSize(15).fontColor($r('app.color.muted')).padding(20)
      } else {
        List({ space: 10 }) {
          ForEach(this.rows, (item: ReviewItem) => {
            ListItem() {
              Column({ space: 6 }) {
                Text(item.status).fontSize(13).fontColor($r('app.color.link')).padding({ left: 4 })
                if (item.memo.createdAt) {
                  MemoCard({ memo: item.memo, category: categoryName(this.categories, item.memo), onOpen: this.onOpen })
                } else {
                  Text(item.memo.content || '打开原笔记').width('100%').padding(16).fontSize(16)
                    .fontColor($r('app.color.ink')).backgroundColor($r('app.color.panel')).borderRadius(16)
                    .onClick(() => this.onOpen(item.memo.memoId))
                }
              }.alignItems(HorizontalAlign.Start).width('100%')
            }
          }, (item: ReviewItem, index: number) => item.memo.memoId + '-' + index)
        }.width('100%').layoutWeight(1).contentEndOffset(18)
      }
    }.width('100%').height('100%').padding({ left: 16, right: 16 })
  }
}

@Component
struct SearchPanel {
  initialFilter: MemoFilter = new MemoFilter()
  uid: string = ''
  @Prop categories: Category[] = []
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
  private request: number = 0
  private store?: preferences.Preferences

  aboutToAppear(): void {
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

  private description(): string {
    const parts: string[] = []
    if (this.filter.categoryName) {
      parts.push(this.filter.categoryName)
    }
    if (this.filter.startDate || this.filter.endDate) {
      parts.push((this.filter.startDate || '起始') + ' 至 ' + (this.filter.endDate || '今天'))
    }
    return parts.length > 0 ? parts.join(' · ') : '分类与日期'
  }

  @Builder
  private history() {
    Row() {
      Text('最近搜索').fontSize(14).fontColor($r('app.color.muted'))
      Blank()
      Button('清除全部').fontSize(14).backgroundColor(Color.Transparent).fontColor($r('app.color.link'))
        .onClick(() => this.keep([]))
    }.width('100%')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.recent, (term: string) => {
        Row() {
          Text(term).fontSize(14).fontColor($r('app.color.ink')).padding({ left: 13 })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '80%' })
            .onClick(() => {
              this.query = term
              this.search()
            })
          Button('×').fontSize(17).width(38).height(38).fontColor($r('app.color.muted'))
            .backgroundColor(Color.Transparent).accessibilityText('删除历史记录 ' + term)
            .onClick(() => this.keep(this.recent.filter((item: string) => item !== term)))
        }.backgroundColor($r('app.color.panel')).borderRadius(19).margin({ right: 8, bottom: 8 })
      }, (term: string) => term)
    }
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
              Text('相关度 ' + Math.round(memo.relevanceScore * 100) + '%')
                .fontSize(13).fontColor($r('app.color.link')).padding({ left: 4 })
            }
            MemoCard({ memo: memo, category: categoryName(this.categories, memo), onOpen: this.onOpen })
          }.alignItems(HorizontalAlign.Start).width('100%')
        }
      }, (memo: Memo) => memo.memoId)
      ListItem() {
        Column() {
          if (this.loading) {
            LoadingProgress().width(30).height(30).color($r('app.color.accent'))
          } else if (this.failed) {
            Button('搜索失败，重试').fontColor($r('app.color.danger')).backgroundColor(Color.Transparent)
              .onClick(() => { this.search(this.page !== 0) })
          } else if (this.more) {
            Button('加载更多').fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
              .onClick(() => { this.search(true) })
          } else if (this.page) {
            Text(this.rows.length ? '已加载全部' : '未找到相关笔记').padding(14)
              .fontColor($r('app.color.muted')).fontSize(14)
          } else if (!this.recent.length && !this.query) {
            Image($r('app.media.ic_search')).width(34).height(34).margin({ top: 36, bottom: 14 })
            Text('输入关键词或一句话，查找意思相近的笔记')
              .fontColor($r('app.color.muted')).fontSize(14).textAlign(TextAlign.Center)
          }
        }.width('100%')
      }
    }.width('100%').layoutWeight(1).contentEndOffset(20)
    .onReachEnd(() => {
      if (this.more && !this.failed && !this.loading && !this.editing) {
        this.search(true)
      }
    })
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: '搜索笔记内容' })
          .id('aimo-search').defaultFocus(true)
          .fontSize(16).fontColor($r('app.color.ink')).backgroundColor($r('app.color.panel'))
          .enabled(!this.editing).layoutWeight(1).maxLength(256).enterKeyType(EnterKeyType.Search)
          .cancelButton({ style: CancelButtonStyle.INPUT })
          .onChange((value: string) => this.reset(value))
          .onSubmit(() => { this.search() })
        Button('搜索').backgroundColor($r('app.color.accent')).fontColor(Color.White).fontSize(15)
          .enabled(this.query.trim().length > 0 && !this.editing).onClick(() => { this.search() })
      }.width('100%').padding({ left: 16, right: 16 })
      Row() {
        Text(this.editing ? '取消筛选' : this.description()).fontSize(14)
          .fontColor($r('app.color.link')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.editing ? '  ▴' : '  ▾').fontSize(14).fontColor($r('app.color.link'))
      }.height(44).width('100%').padding({ left: 16, right: 16 }).onClick(() => {
        this.getUIContext().getFocusController().clearFocus()
        this.editing = !this.editing
      })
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
      }.layoutWeight(1).width('100%').padding({ left: 16, right: 16 })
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
        Image($r('app.media.ic_back')).width(46).height(46).padding(11).margin({ left: 6 })
          .focusable(true).accessibilityText('返回').onClick(() => this.onBack())
        Text(this.title()).fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      }.width('100%').height(56)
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
