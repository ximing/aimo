import { preferences } from '@kit.ArkData'
import { MemoCard } from '../components/MemoCard'
import { api } from '../core/Api'
import { memCache } from '../core/Cache'
import { appendPage, filterLabel } from '../core/Feed'
import { MemoDataSource } from '../core/MemoDataSource'
import { Attachment, Category, Memo, MemoFilter, MemoPage } from '../core/Models'
import { cardReuseId } from '../pages/Timeline'
import { dayKey, midnight, remember, reviewPath, reviewTime, shiftDay, vectorRequest } from './Discovery'
import { copyFilter, FilterOptions } from './FilterOptions'
import { Practice } from './Practice'
import { Insights } from './Highlights'
import { TimelineSkeleton } from '../design/Skeleton'
import { EmptyState, IconBtn } from '../design/UiKit'
import { ARadius, ASize, ASpace, AType } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

export class DiscoverController {
  closeFilter: () => boolean = () => false
  patch: (memo: Memo) => void = () => {}
  remove: (memoId: string) => void = () => {}
}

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

export interface ReviewItem {
  key: string
  memo: Memo
  status: string
  done: boolean
}

export class ReviewDataSource implements IDataSource {
  private items: ReviewItem[] = []
  private listeners: DataChangeListener[] = []

  totalCount(): number {
    return this.items.length
  }

  getData(index: number): ReviewItem {
    return this.items[index]
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener)
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const pos = this.listeners.indexOf(listener)
    if (pos >= 0) {
      this.listeners.splice(pos, 1)
    }
  }

  all(): ReviewItem[] {
    return this.items.slice()
  }

  reload(next: ReviewItem[]): void {
    this.items = next.slice()
    const snapshot = this.listeners.slice()
    snapshot.forEach((listener: DataChangeListener) => {
      listener.onDataReloaded()
    })
  }

  updateMemo(memo: Memo): boolean {
    let changed = false
    const snapshot = this.listeners.slice()
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].memo.memoId === memo.memoId) {
        this.items[i] = {
          key: this.items[i].key,
          memo: memo,
          status: this.items[i].status,
          done: this.items[i].done
        }
        changed = true
        snapshot.forEach((listener: DataChangeListener) => {
          listener.onDataChange(i)
        })
      }
    }
    return changed
  }

  removeMemo(memoId: string): boolean {
    let removed = false
    const snapshot = this.listeners.slice()
    for (let i = this.items.length - 1; i >= 0; i--) {
      if (this.items[i].memo.memoId === memoId) {
        this.items.splice(i, 1)
        removed = true
        snapshot.forEach((listener: DataChangeListener) => {
          listener.onDataDelete(i)
        })
      }
    }
    return removed
  }
}

function reviewItem(card: ReviewCard, memo: Memo, index: number): ReviewItem {
  const done = card.status === 'reviewed'
  const status = done ? '已复习 ' + (card.reviewedAt ? reviewTime(card.reviewedAt) : '') : '待复习'
  return { key: card.memoId + ':' + index, memo: memo, status: status, done: done }
}

async function hydrate(card: ReviewCard, index: number): Promise<ReviewItem> {
  if (card.memo && card.memo.memoId) {
    return reviewItem(card, card.memo, index)
  }
  try {
    const memo = await api.get<Memo>('/memos/' + encodeURIComponent(card.memoId))
    return reviewItem(card, memo, index)
  } catch {
    // Older servers return only a preview. A missing memo must not hide the rest.
    return reviewItem(card, {
      memoId: card.memoId, content: card.content || card.title, type: 'text', uid: '',
      createdAt: 0, updatedAt: 0
    }, index)
  }
}

async function hydrateAll(cards: ReviewCard[], active: () => boolean, concurrency: number = 4): Promise<ReviewItem[]> {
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
      while (cursor < cards.length && active()) {
        const idx = cursor++
        results[idx] = await hydrate(cards[idx], idx)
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
  onPractice: () => void = () => {}
  @Prop @Watch('rebuildCategories') categories: Category[] = []
  controller: DiscoverController = new DiscoverController()
  onOpen: (memoId: string) => void = () => {}
  onAction?: (name: string, item: Memo) => void
  onMedia?: (files: Attachment[], index: number) => void
  @State private day: string = dayKey()
  @State private rowCount: number = 0
  @State private doneCount: number = 0
  @State private loading: boolean = true
  @State private refreshing: boolean = false
  @State private failed: boolean = false
  @State private categoryMap: Record<string, string> = {}
  private reviewSource: ReviewDataSource = new ReviewDataSource()
  private request: number = 0
  private boundPatch?: (memo: Memo) => void
  private boundRemove?: (memoId: string) => void

  private rebuildCategories(): void {
    const map: Record<string, string> = {}
    for (const item of this.categories) {
      map[item.categoryId] = item.name
    }
    this.categoryMap = map
  }

  aboutToAppear(): void {
    this.rebuildCategories()
    const patch = (memo: Memo) => this.patchMemo(memo)
    const remove = (memoId: string) => this.removeMemo(memoId)
    this.boundPatch = patch
    this.boundRemove = remove
    this.controller.patch = patch
    this.controller.remove = remove
    this.load(this.day)
  }

  aboutToDisappear(): void {
    this.request++
    if (this.controller.patch === this.boundPatch) {
      this.controller.patch = () => {}
    }
    if (this.controller.remove === this.boundRemove) {
      this.controller.remove = () => {}
    }
  }

  private applyRows(rows: ReviewItem[]): void {
    this.reviewSource.reload(rows)
    this.rowCount = rows.length
    this.doneCount = rows.filter((item: ReviewItem) => item.done).length
  }

  private patchMemo(memo: Memo): void {
    memCache.invalidate('reviews.')
    this.reviewSource.updateMemo(memo)
  }

  private removeMemo(memoId: string): void {
    memCache.invalidate('reviews.')
    if (this.reviewSource.removeMemo(memoId)) {
      const remaining = this.reviewSource.all()
      this.rowCount = remaining.length
      this.doneCount = remaining.filter((item: ReviewItem) => item.done).length
    }
  }

  private async load(value: string, force: boolean = false, keepRows: boolean = false): Promise<void> {
    const request = ++this.request
    const today = dayKey()
    const targetDay = value > today ? today : value
    const sameDay = targetDay === this.day
    this.day = targetDay
    const epoch = memCache.epoch()
    const active = (): boolean => request === this.request && epoch === memCache.epoch()
    const cacheKey = 'reviews.' + epoch + '.' + targetDay
    if (!force) {
      const cached = memCache.get<ReviewItem[]>(cacheKey)
      if (cached) {
        this.applyRows(cached)
        this.loading = false
        this.refreshing = false
        this.failed = false
        return
      }
    }
    this.loading = true
    this.failed = false
    if (!keepRows || !sameDay) {
      this.applyRows([])
    }
    try {
      const reply = await api.get<ReviewData>(reviewPath(targetDay, today))
      if (!active()) return
      const rows = await hydrateAll(reply.cards, active)
      if (!active()) return
      const ttl = targetDay === today ? 60 * 1000 : 10 * 60 * 1000
      memCache.set<ReviewItem[]>(cacheKey, rows, ttl, epoch)
      this.applyRows(rows)
    } catch {
      if (active()) this.failed = true
    } finally {
      if (active()) {
        this.loading = false
        this.refreshing = false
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

  @Builder
  private reviewFooter() {
    Column() {
      if (this.loading && !this.rowCount) {
        TimelineSkeleton({ count: 3 })
      } else if (this.failed && !this.rowCount) {
        EmptyState({
          glyph: $r('sys.symbol.clock'),
          title: '未能获取复习记录',
          subtitle: '请检查网络连接后重试。',
          actionLabel: '重新加载',
          danger: true,
          onAction: () => { this.load(this.day, true) }
        })
      } else if (this.failed && this.rowCount > 0) {
        Button('刷新失败，点此重试', { type: ButtonType.Normal })
          .fontSize(12.5)
          .height(34)
          .backgroundColor(Color.Transparent)
          .fontColor($r('app.color.danger'))
          .onClick(() => { this.load(this.day, true) })
      } else if (!this.loading && !this.rowCount) {
        EmptyState({
          glyph: $r('sys.symbol.clock'),
          title: '这一天没有复习卡片',
          subtitle: '可切换其他日期查看历史复习记录。'
        })
      }
    }.width('100%')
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
          Text(this.loading && !this.rowCount ? '正在加载…' : this.failed && !this.rowCount ? '加载失败' :
            this.rowCount ? '已复习 ' + this.doneCount + ' / ' + this.rowCount + ' 张' : '无复习卡片')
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

      if (this.day === dayKey()) {
        Button('开始今日复习', { type: ButtonType.Capsule })
          .width('100%').height(44).fontSize(15).fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.accent')).onClick(() => this.onPractice())
      }
      Refresh({ refreshing: $$this.refreshing }) {
        List({ space: 12 }) {
          ListItemGroup({ footer: this.reviewFooter(), space: 12 }) {
            LazyForEach(this.reviewSource, (item: ReviewItem) => {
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
                    MemoCard({
                      memo: item.memo,
                      category: this.categoryMap[item.memo.categoryId || ''] || '',
                      onOpen: this.onOpen,
                      onAction: this.onAction,
                      onMedia: this.onMedia
                    }).reuseId(cardReuseId(item.memo))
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
            }, (item: ReviewItem) => item.key + '-' + item.memo.updatedAt + '-' +
              (item.memo.categoryId || '') + '-' + (item.memo.isPublic ? '1' : '0'))
          }
        }
        .width('100%')
        .height('100%')
        .cachedCount(4)
        .scrollBar(BarState.Off)
        .edgeEffect(AScroll.edge, AScroll.page)
        .contentEndOffset(24)
      }
      .width('100%')
      .layoutWeight(1)
      .onRefreshing(() => { this.load(this.day, true, true) })
    }.width('100%').height('100%').padding({ left: 14, right: 14, top: 8 })
  }
}

@Component
struct SearchPanel {
  @Prop rail: boolean = false
  @Prop narrowSearch: boolean = false
  initialFilter: MemoFilter = new MemoFilter()
  uid: string = ''
  onBack: () => void = () => {}
  @Prop @Watch('rebuildCategories') categories: Category[] = []
  controller: DiscoverController = new DiscoverController()
  onOpen: (memoId: string) => void = () => {}
  onAction?: (name: string, item: Memo) => void
  onMedia?: (files: Attachment[], index: number) => void
  @State private query: string = ''
  @State private filter: MemoFilter = new MemoFilter()
  @State private editing: boolean = false
  @State private rowCount: number = 0
  @State private recent: string[] = []
  @State private loading: boolean = false
  @State private refreshing: boolean = false
  @State private failed: boolean = false
  @State private more: boolean = false
  @State private page: number = 0
  @State private categoryMap: Record<string, string> = {}
  private memoSource: MemoDataSource = new MemoDataSource()
  private focusPending: boolean = true
  private request: number = 0
  private store?: preferences.Preferences
  private boundPatch?: (memo: Memo) => void
  private boundRemove?: (memoId: string) => void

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
    const patch = (memo: Memo) => this.patchMemo(memo)
    const remove = (memoId: string) => this.removeMemo(memoId)
    this.boundPatch = patch
    this.boundRemove = remove
    this.controller.closeFilter = () => this.closeFilter()
    this.controller.patch = patch
    this.controller.remove = remove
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
    if (this.controller.patch === this.boundPatch) {
      this.controller.closeFilter = () => false
      this.controller.patch = () => {}
    }
    if (this.controller.remove === this.boundRemove) {
      this.controller.remove = () => {}
    }
  }

  private patchMemo(memo: Memo): void {
    memCache.invalidate('reviews.')
    const existing = this.memoSource.all().find((item: Memo) => item.memoId === memo.memoId)
    if (!existing) {
      return
    }
    const patched: Memo = {
      pending: memo.pending,
      memoId: memo.memoId,
      uid: memo.uid,
      content: memo.content,
      type: memo.type,
      categoryId: memo.categoryId,
      isPublic: memo.isPublic,
      source: memo.source,
      attachments: memo.attachments,
      relations: memo.relations,
      tags: memo.tags,
      createdAt: memo.createdAt,
      updatedAt: memo.updatedAt,
      relevanceScore: memo.relevanceScore !== undefined ? memo.relevanceScore : existing.relevanceScore,
      similarity: memo.similarity !== undefined ? memo.similarity : existing.similarity
    }
    if (this.memoSource.update(patched)) {
      this.rowCount = this.memoSource.totalCount()
    }
  }

  private removeMemo(memoId: string): void {
    memCache.invalidate('reviews.')
    if (this.memoSource.remove(memoId)) {
      this.rowCount = this.memoSource.totalCount()
    }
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
    this.refreshing = false
    this.memoSource.reload([])
    this.rowCount = 0
  }

  private async search(next: boolean = false, fromRefresh: boolean = false): Promise<void> {
    const term = this.query.trim()
    if (!term || (next && (this.loading || !this.more))) {
      this.refreshing = false
      return
    }
    if (!next) {
      if (fromRefresh) {
        this.request++
        this.query = term
        this.page = 0
        this.more = false
        this.failed = false
      } else {
        this.reset(term)
        this.getUIContext().getFocusController().clearFocus()
      }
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
      if (!next) {
        const fresh = appendPage([], reply)
        this.more = reply.items.length === body.limit && fresh.length > 0
        this.memoSource.reload(fresh)
      } else {
        const before = this.memoSource.totalCount()
        this.memoSource.append(reply.items)
        const after = this.memoSource.totalCount()
        // The vector endpoint estimates the total with at most 1,000 hits.
        this.more = reply.items.length === body.limit && after > before
      }
      this.rowCount = this.memoSource.totalCount()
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
        this.refreshing = false
      }
    }
  }

  private focusOnEntry(visible: boolean): void {
    // The panel stays mounted behind a note. Returning to results must not reopen the keyboard.
    if (!visible || !this.focusPending) return
    this.focusPending = false
    if (this.editing) return
    try {
      this.getUIContext().getFocusController().requestFocus('aimo-search')
    } catch (_) {
      // The workspace can be disabled or closed before the visibility callback runs.
    }
  }

  private closeFilter(): boolean {
    if (!this.editing) return false
    this.editing = false
    return true
  }

  private toggleFilter(): void {
    this.getUIContext().getFocusController().clearFocus()
    this.editing = !this.editing
  }

  private applyScope(filter: MemoFilter): void {
    this.filter = filter
    this.editing = false
    this.search()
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
  private searchHeader() {
    Column({ space: 8 }) {
      if (!this.loading && !this.failed && !this.page && !this.rowCount && this.recent.length > 0) {
        this.history()
      }
    }.width('100%')
  }

  @Builder
  private searchFooter() {
    Column() {
      if (this.loading && !this.rowCount) {
        TimelineSkeleton({ count: 3 })
      } else if (this.loading && !this.refreshing) {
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
        if (this.rowCount) {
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

  @Builder
  private results() {
    Refresh({ refreshing: $$this.refreshing }) {
      List({ space: 10 }) {
        ListItemGroup({ header: this.searchHeader(), footer: this.searchFooter(), space: 10 }) {
          LazyForEach(this.memoSource, (memo: Memo) => {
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
                MemoCard({
                  memo: memo,
                  category: this.categoryMap[memo.categoryId || ''] || '',
                  onOpen: this.onOpen,
                  onAction: this.onAction,
                  onMedia: this.onMedia
                }).reuseId(cardReuseId(memo))
              }.alignItems(HorizontalAlign.Start).width('100%')
            }
          }, (memo: Memo) => memo.memoId + '-' + memo.updatedAt + '-' +
            (memo.categoryId || '') + '-' + (memo.isPublic ? '1' : '0'))
        }
      }
      .width('100%')
      .height('100%')
      .cachedCount(4)
      .scrollBar(BarState.Off)
      .edgeEffect(AScroll.edge, AScroll.page)
      .contentEndOffset(24)
      .onReachEnd(() => {
        if (this.more && !this.failed && !this.loading && !this.editing) {
          this.search(true)
        }
      })
    }
    .width('100%')
    .layoutWeight(1)
    .onRefreshing(() => {
      if (!this.query.trim()) {
        this.refreshing = false
        return
      }
      this.search(false, true)
    })
  }

  @Builder
  private backButton() {
    IconBtn({
      glyph: $r('sys.symbol.chevron_left'),
      label: this.editing ? '取消筛选' : '返回',
      tint: $r('app.color.ink'),
      btnSize: this.rail ? ASize.iconSm + 2 * ASpace.sm : ASize.button,
      tap: () => {
        if (!this.closeFilter()) this.onBack()
      }
    })
    .margin(this.rail ? { left: -ASpace.sm, right: -ASpace.sm } : 0)
  }

  @Builder
  private navigation() {
    Row({ space: 6 }) {
      if (!this.rail) {
        this.backButton()
      }
      Row({ space: ASpace.sm }) {
        if (this.rail) {
          // With a pinned sidebar there is no menu button to replace. Use the magnifier's slot.
          this.backButton()
        } else if (!this.narrowSearch) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(ASize.iconSm)
            .fontColor([$r('app.color.muted')])
        }
        TextInput({ text: this.query, placeholder: '搜索笔记…' })
          .id('aimo-search')
          .enableKeyboardOnFocus(true)
          .onVisibleAreaChange([0], (visible: boolean) => this.focusOnEntry(visible))
          .fontSize(AType.label)
          .fontColor($r('app.color.ink'))
          .placeholderFont({ size: AType.label })
          .placeholderColor($r('app.color.muted'))
          .backgroundColor(Color.Transparent)
          .padding(0)
          .enabled(!this.editing)
          .layoutWeight(1)
          .height('100%')
          .maxLength(256)
          .enterKeyType(EnterKeyType.Search)
          .cancelButton({ style: CancelButtonStyle.INPUT })
          .onChange((value: string) => {
            if (value === this.query) {
              return
            }
            this.reset(value)
          })
          .onSubmit(() => { this.search() })
        if (this.query.trim() && !this.editing) {
          Button('搜索', { type: ButtonType.Capsule })
            .fontSize(AType.label)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.link'))
            .backgroundColor(Color.Transparent)
            .height('100%')
            .padding({ left: 2, right: 2 })
            .onClick(() => { this.search() })
        }
      }
      .layoutWeight(1)
      .height(ASize.compactHit)
      .padding({ left: 13, right: 10 })
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.pill)
      .border({ width: 0.8, color: $r('app.color.line') })
      .alignItems(VerticalAlign.Center)

      IconBtn({
        glyph: $r('sys.symbol.slider_horizontal_2'),
        label: this.editing ? '收起筛选' : '按分类与日期筛选',
        tint: this.editing || filterLabel(this.filter) ? $r('app.color.accent') : $r('app.color.ink'),
        iconSize: 21,
        badge: !!filterLabel(this.filter),
        tap: () => this.toggleFilter()
      })
    }
    .width('100%')
    .height(ASize.header)
    .padding({ left: this.rail ? 12 : 8, right: 8 })
    .alignItems(VerticalAlign.Center)

    if (!this.editing && filterLabel(this.filter)) {
      Row({ space: 8 }) {
        Text(filterLabel(this.filter))
          .fontSize(13)
          .fontColor($r('app.color.link'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .onClick(() => this.toggleFilter())
        Button('清除筛选', { type: ButtonType.Capsule })
          .fontSize(12.5)
          .height(30)
          .padding({ left: 10, right: 10 })
          .fontColor($r('app.color.link'))
          .backgroundColor($r('app.color.tint'))
          .onClick(() => this.applyScope(new MemoFilter()))
      }.width('100%').padding({ left: 16, right: 14, bottom: 8 })
    }
  }

  build() {
    Column() {
      this.navigation()
      if (this.editing) {
        FilterOptions({
          initialFilter: this.filter,
          searchOnly: true,
          onApply: (value: MemoFilter) => this.applyScope(value)
        }).layoutWeight(1)
      }
      Column() {
        this.results()
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 14, right: 14, top: 2 })
      .visibility(this.editing ? Visibility.None : Visibility.Visible)
    }.width('100%').height('100%')
  }
}

@Component
export struct Discover {
  @State private practicing: boolean = false
  onGraded: () => void = () => {}

  private closePractice(): boolean {
    if (!this.practicing) return false
    this.practicing = false
    return true
  }

  mode: string = 'search'
  @Prop rail: boolean = false
  @Prop narrowSearch: boolean = false
  initialFilter: MemoFilter = new MemoFilter()
  uid: string = ''
  onApply: (value: MemoFilter) => void = () => {}
  @Prop categories: Category[] = []
  controller: DiscoverController = new DiscoverController()
  onOpen: (memoId: string) => void = () => {}
  onAction?: (name: string, item: Memo) => void
  onMedia?: (files: Attachment[], index: number) => void
  onBack: () => void = () => {}
  private readonly childController: DiscoverController = new DiscoverController()
  private boundPatch?: (memo: Memo) => void
  private boundRemove?: (memoId: string) => void

  aboutToAppear(): void {
    const patch = (memo: Memo) => {
      memCache.invalidate('reviews.')
      this.childController.patch(memo)
    }
    const remove = (memoId: string) => {
      memCache.invalidate('reviews.')
      this.childController.remove(memoId)
    }
    this.boundPatch = patch
    this.boundRemove = remove
    this.controller.closeFilter = () => this.closePractice() || this.childController.closeFilter()
    this.controller.patch = patch
    this.controller.remove = remove
  }

  aboutToDisappear(): void {
    if (this.controller.patch === this.boundPatch) {
      this.controller.closeFilter = () => false
      this.controller.patch = () => {}
    }
    if (this.controller.remove === this.boundRemove) {
      this.controller.remove = () => {}
    }
  }

  private title(): string {
    if (this.mode === 'filter') {
      return '筛选与排序'
    }
    if (this.mode === 'reviews') {
      return '复习卡片'
    }
    return '记录与回顾'
  }

  build() {
    Column() {
      if (this.mode !== 'search') {
        Row({ space: 4 }) {
          IconBtn({
            glyph: $r('sys.symbol.chevron_left'),
            label: '返回',
            tint: $r('app.color.ink'),
            tap: () => { if (!this.closePractice()) this.onBack() }
          })
          Text(this.practicing ? '今日复习' : this.title())
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
        }
        .width('100%')
        .height(ASize.header)
        .padding({ left: 6, right: 12 })
        .alignItems(VerticalAlign.Center)

        Divider().color($r('app.color.line'))
      }

      Column() {
        if (this.mode === 'filter') {
          FilterOptions({ initialFilter: this.initialFilter, onApply: this.onApply })
        } else if (this.mode === 'reviews' && this.practicing) {
          Practice({ uid: this.uid, onMedia: this.onMedia, onGraded: this.onGraded,
            onClose: () => { this.closePractice() } })
        } else if (this.mode === 'reviews') {
          Reviews({
            onPractice: () => { this.practicing = true },
            categories: this.categories,
            controller: this.childController,
            onOpen: this.onOpen,
            onAction: this.onAction,
            onMedia: this.onMedia
          })
        } else if (this.mode === 'insights') {
          Insights({ onOpen: this.onOpen })
        } else {
          SearchPanel({
            rail: this.rail,
            narrowSearch: this.narrowSearch,
            onBack: this.onBack,
            categories: this.categories,
            initialFilter: this.initialFilter,
            uid: this.uid,
            controller: this.childController,
            onOpen: this.onOpen,
            onAction: this.onAction,
            onMedia: this.onMedia
          })
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}
