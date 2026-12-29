import { api, Unreachable } from '../core/Api'
import { memCache } from '../core/Cache'
import { offline, PendingNote } from '../core/Offline'
import { stamp, canLoad, filterLabel, memoListPath, currentTagNames } from '../core/Feed'
import { MemoDataSource } from '../core/MemoDataSource'
import { Memo, MemoFilter, MemoPage, Category, Attachment, Tag } from '../core/Models'
import { errorText } from '../core/Protocol'
import { FlashButton } from '../components/FlashButton'
import { MemoCard } from '../components/MemoCard'
import { Highlights } from '../discover/Highlights'
import { TimelineSkeleton } from '../design/Skeleton'
import { EmptyState, IconBtn } from '../design/UiKit'
import { ARadius, ASize, ASpace, AType } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

interface ListTags {
  tags: Tag[]
}

const SWIPE_SLOP = 12
const REVEAL_DISTANCE = 70 // Half the width of the two actions and their spacing.

export class TimelineController {
  refreshPending: () => void = () => {}
  patch: (memo: Memo) => void = () => {}
  remove: (memoId: string) => void = () => {}
  closeActions: () => boolean = () => false
}

export function cardReuseId(item: Memo): string {
  const files = item.attachments || []
  const hasRel = !!(item.relations && item.relations.length > 0)
  let hasAudio = false
  let visualCount = 0
  let hasDoc = false
  for (const file of files) {
    if (file.type?.startsWith('audio/')) {
      hasAudio = true
    } else if (file.type?.startsWith('image/') || file.type?.startsWith('video/') || !!file.coverUrl) {
      visualCount++
    } else {
      hasDoc = true
    }
  }
  let bucket = 't'
  if (files.length > 0) {
    if (visualCount === 1 && !hasAudio && !hasDoc) {
      bucket = 'v1'
    } else if (visualCount >= 2 && !hasAudio && !hasDoc) {
      bucket = 'vg'
    } else if (hasAudio && visualCount === 0 && !hasDoc) {
      bucket = 'a'
    } else {
      bucket = 'm'
    }
  }
  return bucket + (hasRel ? 'r' : '')
}

@Component
export struct Timeline {
  @Prop uid: string = ''
  onQueued: () => void = () => {}
  @Prop selected: string = ''
  @Prop @Watch('rebuildCategories') categories: Category[] = []
  @Prop filter: MemoFilter = new MemoFilter()
  @Prop @Watch('changed') revision: number = 0
  @Prop rail: boolean = false
  @Prop narrowSearch: boolean = false
  @Prop @Watch('resetSwipe') compact: boolean = false
  controller: TimelineController = new TimelineController()
  onRefreshed?: () => void
  onSynced?: () => void
  onMenu: () => void = () => {}
  onFilter: () => void = () => {}
  @State private local: boolean = false
  @State private outbox: PendingNote[] = []
  @State private expanded: boolean = false
  @State private syncing: boolean = false
  private closed: boolean = false
  onOpen: (id: string) => void = () => {}
  onRoute: (mode: string) => void = () => {}
  onCreate: (mode: string) => void = () => {}
  onAction: (name: string, item: Memo) => void = () => {}
  onMedia: (files: Attachment[], index: number) => void = () => {}
  private memoSource: MemoDataSource = new MemoDataSource()
  @State private itemCount: number = 0
  @State private total: number = 0
  @State private loading: boolean = false
  @State private refreshing: boolean = false
  @State private more: boolean = true
  @State private error: string = ''
  @State private top: boolean = false
  @State private highlightId: number = 0
  private page: number = 0
  private generation: number = 0
  private scroll: ListScroller = new ListScroller()
  private swipedId: string = ''
  private swipeStart?: TouchObject
  private firstMoveX: number = 0
  private current: string = ''
  private names: string[] = []
  @State private categoryMap: Record<string, string> = {}

  private rebuildCategories(): void {
    const map: Record<string, string> = {}
    for (const item of this.categories) {
      map[item.categoryId] = item.name
    }
    this.categoryMap = map
  }

  aboutToAppear(): void {
    this.closed = false
    this.rebuildCategories()
    this.controller.patch = (memo: Memo) => this.patchMemo(memo)
    this.controller.remove = (memoId: string) => this.removeMemo(memoId)
    this.controller.closeActions = () => this.closeActions()
    this.controller.refreshPending = () => this.refreshPending()
    this.changed()
  }

  aboutToDisappear(): void {
    this.closed = true
    this.generation++
    this.controller.patch = () => {}
    this.controller.remove = () => {}
    this.controller.closeActions = () => false
    this.controller.refreshPending = () => {}
  }

  private closeActions(): boolean {
    if (!this.swipedId) return false
    this.swipedId = ''
    try {
      this.scroll.closeAllSwipeActions()
    } catch (_) {
      // A layout or route change can detach the list before the close request.
      return false
    }
    return true
  }

  private resetSwipe(): void {
    this.swipeStart = undefined
    this.closeActions()
  }

  // A quick first swipe can end before ListItem has measured its action buttons.
  // Let the native swipe settle first and only expand if it missed that drag.
  private finishSwipe(id: string): void {
    if (this.closed || !this.compact || this.swipedId || this.swipeStart) return
    const row = this.getUIContext().getFrameNodeById('memo-' + id)
    if (!row) return
    try {
      ListItemSwipeActionManager.expand(row, ListItemSwipeActionDirection.END)
    } catch (_) {
      // The row may have been recycled between the gesture and the next frame.
    }
  }

  // Observe without competing with ListItem, scrolling or pull-to-refresh.
  private trackSwipe(event: TouchEvent, memoId: string = ''): void {
    if (!this.compact || this.swipedId || event.touches.length > 1 || event.type === TouchType.Cancel) {
      this.swipeStart = undefined
      return
    }
    const point = event.changedTouches[0] ?? event.touches[0]
    if (event.type === TouchType.Down) {
      this.swipeStart = point
      this.firstMoveX = 0
      return
    }
    const start = this.swipeStart
    if (!start || !point || point.id !== start.id) return
    const dx = point.windowX - start.windowX
    const dy = Math.abs(point.windowY - start.windowY)
    if ((dy > SWIPE_SLOP && dy > Math.abs(dx)) || dx * this.firstMoveX < 0) {
      this.swipeStart = undefined
      return
    }
    if (!this.firstMoveX && Math.abs(dx) > SWIPE_SLOP) this.firstMoveX = dx
    if (event.type !== TouchType.Up) return
    this.swipeStart = undefined
    if (Math.abs(dx) <= dy * 1.6) return
    if (dx >= 56) this.onMenu()
    else if (memoId && dx <= -REVEAL_DISTANCE && this.firstMoveX <= -REVEAL_DISTANCE) {
      setTimeout(() => this.finishSwipe(memoId), 0)
    }
  }

  private patchMemo(memo: Memo): void {
    this.memoSource.update(memo)
  }

  private removeMemo(memoId: string): void {
    if (this.memoSource.remove(memoId)) {
      this.itemCount = this.memoSource.totalCount()
      this.total = Math.max(0, this.total - 1)
    }
  }

  private changed(): void {
    this.resetSwipe()
    const current = memoListPath(this.filter, 1)
    if (current !== this.current) {
      // Workspace mounts only after opening the current account's offline store.
      // Render one matching page immediately, then replace it with the cloud page.
      this.showCached(true)
      this.current = current
      if (this.page > 0) this.scroll.scrollEdge(Edge.Top)
    }
    this.refreshPending()
    this.load(true)
  }

  private showCached(preview: boolean): void {
    const cached = offline.list(this.filter)
    this.memoSource.reload(preview ? cached.slice(0, 20) : cached)
    this.itemCount = this.memoSource.totalCount()
    this.total = this.itemCount
  }

  private refreshPending(): void {
    if (this.closed) return
    this.outbox = offline.pending()
    if (!this.outbox.length) this.expanded = false
  }

  private toast(message: string): void {
    try {
      if (!this.closed) this.getUIContext().getPromptAction().showToast({ message: message })
    } catch (_) {}
  }

  private async sync(note?: PendingNote): Promise<void> {
    if (this.syncing || this.closed) return
    this.syncing = true
    try {
      const count = note ? (await offline.confirm(note.key, note.state) ? 1 : 0) : await offline.sync()
      if (this.closed) return
      this.refreshPending()
      if (count) {
        this.toast('已同步 ' + count + ' 条笔记')
        this.onSynced?.()
      } else if (note) {
        this.toast('仍保存在本机，请检查网络或同步状态')
      }
    } catch (err) {
      this.toast(errorText(err as Error))
    } finally {
      if (!this.closed) this.syncing = false
    }
  }

  private resolve(note: PendingNote, remove: boolean): void {
    if (!remove && note.state === 'waiting') {
      this.sync(note)
      return
    }
    const fork = note.state === 'conflict'
    const label = remove ? '删除本机副本' : fork ? '另存为私密笔记' : '确认重试'
    this.getUIContext().showAlertDialog({
      title: label + '？',
      message: remove ? '待同步内容和本地附件将永久移除。云端笔记不受影响。' :
        fork ? '将本机修改另存为一条私密笔记，云端已有笔记不受影响。' :
        '请先在云端核对这条笔记和附件。如果之前已保存，再次提交可能产生重复记录。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: label, action: () => {
        if (this.closed || this.syncing) return
        if (!remove) {
          this.sync(note)
          return
        }
        this.discard(note.key)
      } }
    })
  }

  private async discard(key: string): Promise<void> {
    this.syncing = true
    try {
      await offline.discard(key)
      this.refreshPending()
    } catch (err) {
      this.toast(errorText(err as Error))
    } finally {
      if (!this.closed) this.syncing = false
    }
  }

  private async load(reset: boolean, syncPending: boolean = false): Promise<void> {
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
      this.local = false
      offline.remember(result.items)
      if (reset) {
        this.memoSource.reload(result.items)
      } else {
        this.memoSource.append(result.items)
      }
      this.itemCount = this.memoSource.totalCount()
      this.page = next
      this.total = result.pagination?.total ?? result.total ?? this.itemCount
      this.more = canLoad(result, next)
      if (reset && this.refreshing) {
        memCache.invalidate('highlights.')
        this.highlightId++
        this.onRefreshed?.()
      }
      if (syncPending && this.outbox.some((entry: PendingNote) => entry.state === 'waiting')) this.sync()
    } catch (err) {
      if (generation !== this.generation) return
      if (err instanceof Unreachable) {
        this.local = true
        if (reset) this.showCached(false)
        this.more = false
      } else {
        this.error = errorText(err as Error)
      }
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

  private filterPills(): string[] {
    const chips: string[] = []
    if (this.filter.categoryId) chips.push(this.filter.categoryName || '无分类')
    for (const tag of this.filter.tagNames) chips.push('#' + tag)
    if (this.filter.startDate || this.filter.endDate) {
      chips.push((this.filter.startDate || '最早') + ' ~ ' + (this.filter.endDate || '今天'))
    }
    if (this.filter.sortBy === 'updatedAt') chips.push('按编辑时间')
    if (this.filter.sortOrder === 'asc') chips.push('从旧到新')
    return chips
  }

  @Builder
  private pendingCard(note: PendingNote) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(note.original ? '待同步修改' : '待同步新笔记')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(note.state === 'waiting' ? $r('app.color.amber_fg') : $r('app.color.danger'))
          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          .backgroundColor(note.state === 'waiting' ? $r('app.color.amber_bg') : $r('app.color.danger_bg'))
          .borderRadius(ARadius.pill)
        Blank()
        Text(stamp(note.created)).fontSize(11.5).fontColor($r('app.color.muted'))
      }.width('100%')

      Text(note.values.content || '附件笔记')
        .fontSize(AType.body)
        .lineHeight(23)
        .fontColor($r('app.color.ink'))
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .copyOption(CopyOptions.LocalDevice)

      if (note.values.files.length) {
        Text('含 ' + note.values.files.length + ' 个附件').fontSize(12).fontColor($r('app.color.muted'))
      }

      Text(note.hint)
        .fontSize(12.5)
        .fontColor(note.state === 'waiting' ? $r('app.color.link') : $r('app.color.danger'))

      Flex({ wrap: FlexWrap.Wrap }) {
        Button(note.state === 'conflict' ? '另存私密笔记' : note.state === 'waiting' ? '立即同步' : '核对后重试')
          .fontSize(13)
          .height(32)
          .padding({ left: 14, right: 14 })
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .margin({ right: 8, top: 4 })
          .onClick(() => this.resolve(note, false))
        if (note.original) {
          Button('查看原笔记')
            .fontSize(13)
            .height(32)
            .padding({ left: 12, right: 12 })
            .fontColor($r('app.color.link'))
            .backgroundColor($r('app.color.tint'))
            .margin({ right: 8, top: 4 })
            .onClick(() => this.onOpen(note.original!.memoId))
        }
        Button('移除')
          .fontSize(13)
          .height(32)
          .padding({ left: 10, right: 10 })
          .fontColor($r('app.color.danger'))
          .backgroundColor(Color.Transparent)
          .margin({ top: 4 })
          .onClick(() => this.resolve(note, true))
      }.enabled(!this.syncing)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(ARadius.lg)
    .padding(14)
    .backgroundColor($r('app.color.panel'))
    .border({ width: 1, color: note.state === 'waiting' ? $r('app.color.amber_fg') : $r('app.color.danger') })
  }

  @Builder
  private localStatus() {
    if (offline.warning()) {
      Row({ space: 8 }) {
        Text(offline.warning())
          .fontSize(12.5)
          .fontColor($r('app.color.danger'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .margin({ left: 12, right: 12, bottom: 6 })
      .backgroundColor($r('app.color.danger_bg'))
      .borderRadius(ARadius.md)
    }
    if (this.local || this.outbox.length) {
      Row({ space: 8 }) {
        Row()
          .width(7)
          .height(7)
          .borderRadius(4)
          .backgroundColor(this.local ? $r('app.color.amber_fg') : $r('app.color.accent'))
        if (this.local) {
          Text('离线模式 · 显示本机缓存')
            .fontSize(12.5)
            .fontColor($r('app.color.amber_fg'))
            .fontWeight(FontWeight.Medium)
        }
        if (this.outbox.length) {
          Text((this.expanded ? '收起待同步' : '待同步 ' + this.outbox.length + ' 条'))
            .fontSize(12.5)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.link'))
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .backgroundColor($r('app.color.tint'))
            .borderRadius(ARadius.xs)
            .onClick(() => {
              this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
                this.expanded = !this.expanded
              })
              this.scroll.scrollEdge(Edge.Top)
            })
        }
        Blank()
        if (this.syncing || this.loading) {
          LoadingProgress().width(18).height(18).color($r('app.color.accent'))
        } else {
          Button(this.local ? '重连' : '同步', { type: ButtonType.Capsule })
            .fontSize(12)
            .height(28)
            .padding({ left: 12, right: 12 })
            .fontColor($r('app.color.ink'))
            .backgroundColor($r('app.color.panel'))
            .border({ width: 0.8, color: $r('app.color.line') })
            .onClick(() => {
              this.expanded = this.outbox.length > 0
              this.load(true, true)
            })
        }
      }
      .padding({ left: 12, right: 10, top: 8, bottom: 8 })
      .margin({ left: 12, right: 12, bottom: 6 })
      .backgroundColor(this.local ? $r('app.color.amber_bg') : $r('app.color.panel'))
      .borderRadius(ARadius.md)
      .border({ width: 0.8, color: $r('app.color.line') })
    }
  }

  @Builder
  header() {
    Row({ space: 6 }) {
      if (!this.rail) {
        IconBtn({
          glyph: $r('sys.symbol.line_3_horizontal'),
          label: '打开侧边栏',
          tint: $r('app.color.ink'),
          iconSize: 22,
          tap: () => this.onMenu()
        })
      }

      Row({ space: ASpace.sm }) {
        if (!this.narrowSearch) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(ASize.iconSm)
            .fontColor([$r('app.color.muted')])
        }
        Text('搜索笔记…')
          .fontSize(AType.label)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .maxLines(1)
        if (this.total > 0) {
          Text(this.total.toString())
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(ARadius.pill)
        }
      }
      .layoutWeight(1)
      .height(ASize.compactHit)
      .padding({ left: 13, right: 10 })
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.pill)
      .border({ width: 0.8, color: $r('app.color.line') })
      .alignItems(VerticalAlign.Center)
      .stateStyles({
        pressed: {
          .backgroundColor($r('app.color.surface_muted'))
        }
      })
      .accessibilityText('语义搜索')
      .onClick(() => this.onRoute('search'))

      IconBtn({
        glyph: $r('sys.symbol.slider_horizontal_2'),
        label: '筛选与排序',
        tint: filterLabel(this.filter) ? $r('app.color.accent') : $r('app.color.ink'),
        iconSize: 21,
        badge: !!filterLabel(this.filter),
        tap: () => this.onFilter()
      })
    }
    .width('100%')
    .height(ASize.header)
    .padding({ left: this.rail ? 12 : 8, right: 8 })
    .alignItems(VerticalAlign.Center)

    if (filterLabel(this.filter)) {
      Row({ space: 8 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.filterPills(), (label: string, idx: number) => {
              Text(label)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.link'))
                .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                .backgroundColor($r('app.color.tint'))
                .borderRadius(ARadius.pill)
                .onClick(() => this.onFilter())
            }, (label: string, idx: number) => idx + ':' + label)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .onTouch((event: TouchEvent) => event.stopPropagation())
        .scrollBar(BarState.Off)
        .edgeEffect(AScroll.edge, AScroll.nested)
        .layoutWeight(1)

        Text('重置')
          .fontSize(12.5)
          .fontColor($r('app.color.muted'))
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(ARadius.xs)
          .stateStyles({
            pressed: {
              .backgroundColor($r('app.color.pressed'))
            }
          })
          .onClick(() => this.onRoute('reset'))
      }
      .width('100%')
      .padding({ left: 14, right: 10, bottom: 8 })
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  tool(glyph: Resource, name: string, mode: string) {
    IconBtn({
      glyph: glyph,
      label: name,
      tint: $r('app.color.ink_secondary'),
      iconSize: 20,
      btnSize: 42,
      tap: () => this.onCreate(mode)
    })
  }

  @Builder
  composer() {
    Row({ space: 2 }) {
      this.tool($r('sys.symbol.picture'), '插入图片或视频', 'image')
      this.tool($r('sys.symbol.character_viewfinder'), '识别图片文字', 'ocr')
      FlashButton({ uid: this.uid, onTap: () => this.onCreate('voice'), onQueued: () => this.onQueued() })
      Blank()
      Button({ type: ButtonType.Capsule }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(16).fontColor([Color.White])
          Text('写笔记').fontSize(14.5).fontWeight(FontWeight.Medium).fontColor(Color.White)
        }
      }
      .height(40)
      .padding({ left: 16, right: 18 })
      .backgroundColor($r('app.color.accent'))
      .stateStyles({
        pressed: {
          .scale({ x: 0.96, y: 0.96 })
        },
        normal: {
          .scale({ x: 1, y: 1 })
        }
      })
      .animation({ duration: 120, curve: Curve.EaseOut })
      .onClick(() => this.onCreate('text'))
    }
    .width('100%')
    .constraintSize({ maxWidth: 460 })
    .backgroundColor($r('app.color.panel'))
    .borderRadius(28)
    .padding({ left: 8, right: 6, top: 5, bottom: 5 })
    .border({ width: 0.8, color: $r('app.color.line') })
    .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 5 })
  }

  private cardReuseId(item: Memo): string {
    return cardReuseId(item)
  }

  @Builder
  private swipeButton(item: Memo, name: string, label: string, glyph: Resource) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 5 }) {
        SymbolGlyph(glyph).fontSize(21)
          .fontColor([name === 'delete' ? $r('app.color.danger') : $r('app.color.link')])
        Text(label).fontSize(AType.control).fontWeight(FontWeight.Medium)
          .fontColor(name === 'delete' ? $r('app.color.danger') : $r('app.color.link'))
      }
    }
    .width(60)
    .height(68)
    .padding(0)
    .borderRadius(ARadius.lg)
    .backgroundColor(name === 'delete' ? $r('app.color.danger_bg') : $r('app.color.tint'))
    .accessibilityText(label + '笔记')
    .onClick(() => {
      this.closeActions()
      this.onAction(name, item)
    })
  }

  @Builder
  private swipeButtons(item: Memo) {
    Row({ space: 8 }) {
      this.swipeButton(item, 'edit', '编辑', $r('sys.symbol.pencil_line'))
      this.swipeButton(item, 'delete', '删除', $r('sys.symbol.trash'))
    }.padding({ left: 10, right: 2 })
  }

  private hasListHeader(): boolean {
    return (this.expanded && this.outbox.length > 0) || (!this.local && !filterLabel(this.filter))
  }

  @Builder
  private listHeader() {
    Column({ space: 10 }) {
      if (this.expanded) {
        ForEach(this.outbox, (note: PendingNote) => {
          this.pendingCard(note)
        }, (note: PendingNote) => note.key + note.state + note.hint)
      }
      if (!this.local && !filterLabel(this.filter)) {
        Column() {
          ForEach([this.highlightId], (id: number) => {
            Highlights({ onOpen: this.onOpen })
          }, (id: number) => id.toString())
        }.width('100%').onTouch((event: TouchEvent) => event.stopPropagation())
      }
    }
    .width('100%')
    .margin({ bottom: this.hasListHeader() && this.itemCount > 0 ? 10 : 0 })
  }

  @Builder
  footer() {
    Column({ space: 10 }) {
      if (this.loading && !this.itemCount) {
        TimelineSkeleton({ count: 4 })
      } else if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().color($r('app.color.accent')).width(20).height(20)
          Text('加载更多…').fontSize(13).fontColor($r('app.color.muted'))
        }.padding({ top: 8, bottom: 8 })
      } else if (this.error) {
        EmptyState({
          glyph: $r('sys.symbol.doc_text'),
          title: '未能加载笔记',
          subtitle: this.error,
          actionLabel: '重新加载',
          danger: true,
          onAction: () => this.load(!this.itemCount || this.page === 0)
        })
      } else if (this.local && !this.itemCount) {
        EmptyState({
          glyph: $r('sys.symbol.doc_text'),
          title: '暂无离线缓存',
          subtitle: '本机尚无匹配的缓存笔记，仍可离线记录新想法。',
          actionLabel: '离线写笔记',
          onAction: () => this.onCreate('text')
        })
      } else if (!this.itemCount) {
        EmptyState({
          glyph: filterLabel(this.filter) ? $r('sys.symbol.slider_horizontal_2') : $r('sys.symbol.square_and_pencil'),
          title: filterLabel(this.filter) ? '没有符合条件的笔记' : '写下第一条笔记',
          subtitle: filterLabel(this.filter) ? '试试调整或清除当前筛选条件。' : '随手记下一个灵感，或录一段声音。',
          actionLabel: filterLabel(this.filter) ? '清除筛选' : '开始记录',
          onAction: () => filterLabel(this.filter) ? this.onRoute('reset') : this.onCreate('text')
        })
      } else if (this.more) {
        Button('加载更多', { type: ButtonType.Capsule })
          .fontSize(13)
          .height(34)
          .padding({ left: 16, right: 16 })
          .fontColor($r('app.color.link'))
          .backgroundColor($r('app.color.tint'))
          .onClick(() => this.load(false))
      } else {
        Row({ space: 8 }) {
          Row().width(20).height(0.8).backgroundColor($r('app.color.line'))
          Text('共 ' + this.total + ' 条笔记').fontSize(12).fontColor($r('app.color.muted'))
          Row().width(20).height(0.8).backgroundColor($r('app.color.line'))
        }.padding({ top: 10, bottom: 10 }).alignItems(VerticalAlign.Center)
      }
    }.width('100%').padding({ top: this.itemCount ? 8 : 6, bottom: 10 })
  }

  build() {
    Column() {
      this.header()
      this.localStatus()
      Stack({ alignContent: Alignment.Bottom }) {
        Refresh({ refreshing: $$this.refreshing }) {
          List({ space: 10, scroller: this.scroll }) {
            ListItemGroup({ header: this.listHeader(), footer: this.footer(), space: 10 }) {
              LazyForEach(this.memoSource, (item: Memo) => {
                ListItem() {
                  MemoCard({
                    memo: item,
                    category: this.categoryMap[item.categoryId || ''] || '',
                    selected: this.selected === item.memoId,
                    onOpen: this.onOpen,
                    onMedia: this.onMedia,
                    onAction: this.onAction
                  }).reuseId(this.cardReuseId(item))
                }
                .id('memo-' + item.memoId)
                .onTouch((event: TouchEvent) => {
                  event.stopPropagation()
                  this.trackSwipe(event, item.memoId)
                })
                .swipeAction(this.compact ? {
                  end: {
                    builder: () => { this.swipeButtons(item) },
                    onStateChange: (state: SwipeActionState) => {
                      if (state === SwipeActionState.EXPANDED) this.swipedId = item.memoId
                      else if (this.swipedId === item.memoId) this.swipedId = ''
                    }
                  },
                  edgeEffect: SwipeEdgeEffect.None
                } : {})
              }, (item: Memo) => item.memoId + '-' + item.updatedAt + '-' + (item.categoryId || '') + '-' + (item.isPublic ? '1' : '0'))
            }
          }
          .width('100%')
          .height('100%')
          .cachedCount(4)
          .scrollBar(BarState.Off)
          .edgeEffect(AScroll.edge, AScroll.page)
          .contentStartOffset(2)
          .contentEndOffset(86)
          .onScrollStart(() => { this.closeActions() })
          .onDidScroll(() => {
            const y = this.scroll.currentOffset().yOffset
            if (this.top !== (y > 420)) {
              this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
                this.top = y > 420
              })
            }
          })
          .onReachEnd(() => {
            if (this.itemCount && !this.error) this.load(false)
          })
        }
        .width('100%')
        .height('100%')
        .padding({ left: 12, right: 12 })
        .onRefreshing(() => this.load(true, true))

        if (this.top) {
          Row() {
            Blank()
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(18).fontColor([$r('app.color.ink')])
            }
            .width(40)
            .height(40)
            .padding(0)
            .backgroundColor($r('app.color.panel'))
            .border({ width: 0.8, color: $r('app.color.line') })
            .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 3 })
            .accessibilityText('回到顶部')
            .onClick(() => this.scroll.scrollEdge(Edge.Top))
          }
          .width('100%')
          .padding({ right: 16, bottom: 78 })
          .hitTestBehavior(HitTestMode.Transparent)
          .transition(TransitionEffect.OPACITY.animation({ duration: 160 }))
        }

        Column() {
          this.composer()
        }
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 12 })
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('app.color.paper'))
    .onTouch((event: TouchEvent) => this.trackSwipe(event))
  }
}
