import { api } from '../core/Api'
import { memCache } from '../core/Cache'
import { ActivityData, ActivityDay, ActivityGrid, activityGrid, dayKey } from './Discovery'
import { HeatmapSkeleton, HighlightsSkeleton, SkeletonBar } from '../design/Skeleton'
import { ARadius, AType } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

interface FeaturedNote {
  memoId: string
  content: string
  createdAt: number
  year?: number
}

interface FeaturedList {
  items: FeaturedNote[]
}

@Component
export struct Highlights {
  onOpen: (memoId: string) => void = () => {}
  expanded: boolean = false
  @State private picks: FeaturedNote[] = []
  @State private history: FeaturedNote[] = []
  @State private pending: number = 0
  @State private picksFailed: boolean = false
  @State private historyFailed: boolean = false
  private disposed: boolean = false
  private generation: number = 0

  aboutToAppear(): void {
    this.disposed = false
    this.load(false)
    this.load(true)
  }

  aboutToDisappear(): void {
    this.disposed = true
    this.generation++
  }

  private async load(old: boolean, force: boolean = false): Promise<void> {
    const req = this.generation
    const cacheKey = old ? 'highlights.history' : 'highlights.picks'
    if (!force) {
      const cached = memCache.get<FeaturedNote[]>(cacheKey)
      if (cached) {
        if (old) {
          this.history = cached
          this.historyFailed = false
        } else {
          this.picks = cached
          this.picksFailed = false
        }
        return
      }
    }
    this.pending++
    try {
      const path = old ? '/insights/on-this-day' : '/insights/daily-recommendations'
      const notes = (await api.get<FeaturedList>(path)).items
      memCache.set<FeaturedNote[]>(cacheKey, notes, 300000)
      if (this.disposed || req !== this.generation) return
      if (old) {
        this.history = notes
        this.historyFailed = false
      } else {
        this.picks = notes
        this.picksFailed = false
      }
    } catch {
      if (this.disposed || req !== this.generation) return
      if (old) {
        this.historyFailed = true
      } else {
        this.picksFailed = true
      }
    } finally {
      if (!this.disposed && req === this.generation) {
        this.pending--
      }
    }
  }

  @Builder
  private note(item: FeaturedNote, history: boolean) {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(history ? '往年今日' : '每日推荐')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(history ? $r('app.color.amber_fg') : $r('app.color.link'))
          .padding({ left: 7, right: 7, top: 2.5, bottom: 2.5 })
          .backgroundColor(history ? $r('app.color.amber_bg') : $r('app.color.tint'))
          .borderRadius(ARadius.pill)
        Blank()
        Text(dayKey(new Date(item.createdAt)))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }.width('100%').alignItems(VerticalAlign.Center)

      Text(item.content.trim() || '附件笔记')
        .width('100%')
        .fontColor($r('app.color.ink'))
        .fontSize(14.5)
        .lineHeight(21.5)
        .maxLines(this.expanded ? 5 : 2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(this.expanded ? '100%' : 232)
    .constraintSize({ minHeight: 94 })
    .padding({ left: 14, right: 14, top: 12, bottom: 13 })
    .backgroundColor($r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({ width: 0.8, color: $r('app.color.line') })
    .shadow({ radius: 6, color: $r('app.color.shadow'), offsetY: 1.5 })
    .alignItems(HorizontalAlign.Start)
    .focusable(true)
    .stateStyles({
      pressed: {
        .scale({ x: 0.985, y: 0.985 })
      },
      normal: {
        .scale({ x: 1, y: 1 })
      }
    })
    .animation({ duration: 130, curve: Curve.EaseOut })
    .onClick(() => this.onOpen(item.memoId))
  }

  @Builder
  private notes() {
    ForEach(this.picks, (item: FeaturedNote) => {
      this.note(item, false)
    }, (item: FeaturedNote) => 'today' + item.memoId)
    ForEach(this.history, (item: FeaturedNote) => {
      this.note(item, true)
    }, (item: FeaturedNote) => 'past' + item.memoId)
  }

  build() {
    Column({ space: 6 }) {
      if (this.pending > 0 && !this.picks.length && !this.history.length) {
        HighlightsSkeleton({ expanded: this.expanded })
      } else if (this.expanded) {
        Column({ space: 10 }) {
          if (this.picks.length || this.history.length) {
            Text('精选回顾')
              .fontSize(AType.label)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding({ left: 2, top: 4 })
          }
          this.notes()
          if (!this.pending && !this.picksFailed && !this.historyFailed &&
            !this.picks.length && !this.history.length) {
            Text('今天暂无推荐或往年笔记')
              .fontSize(AType.label)
              .fontColor($r('app.color.muted'))
              .padding({ top: 18, bottom: 18 })
          }
        }.width('100%')
      } else if (this.picks.length || this.history.length) {
        Scroll() {
          Row({ space: 10 }) {
            this.notes()
          }.alignItems(VerticalAlign.Top).padding({ top: 2, bottom: 4 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(AScroll.edge, AScroll.nested)
        .width('100%')
        .align(Alignment.Start)
      }
      if (this.pending === 0 && (this.picksFailed || this.historyFailed)) {
        Button(this.historyFailed && !this.picksFailed ? '往年今日加载失败，点此重试' : '推荐加载失败，点此重试')
          .fontSize(12.5)
          .fontColor($r('app.color.muted'))
          .backgroundColor(Color.Transparent)
          .height(34)
          .onClick(() => {
            if (this.picksFailed) {
              this.load(false, true)
            }
            if (this.historyFailed) {
              this.load(true, true)
            }
          })
      }
    }.width('100%')
  }
}

@Component
export struct Activity {
  @Prop compact: boolean = false
  onTapCompact?: () => void
  @State private grid: ActivityGrid = { weeks: [], total: 0, active: 0, maximum: 0 }
  @State private selectedDate: string = ''
  @State private selectedCount: number = 0
  @State private failed: boolean = false
  private disposed: boolean = false
  private generation: number = 0

  aboutToAppear(): void {
    this.disposed = false
    this.load(false)
  }

  aboutToDisappear(): void {
    this.disposed = true
    this.generation++
  }

  private async load(force: boolean = false): Promise<void> {
    const req = ++this.generation
    if (!force) {
      const cached = memCache.get<ActivityGrid>('activity.90')
      if (cached) {
        this.failed = false
        this.grid = cached
        return
      }
    }
    this.failed = false
    try {
      const data = await api.get<ActivityData>('/insights/activity?days=90')
      const grid = activityGrid(data)
      memCache.set<ActivityGrid>('activity.90', grid, 5 * 60 * 1000)
      if (this.disposed || req !== this.generation) return
      this.grid = grid
    } catch {
      if (this.disposed || req !== this.generation) return
      this.failed = true
    }
  }

  private strength(count: number): number {
    if (count === 0 || this.grid.maximum === 0) {
      return 1
    }
    return 0.28 + 0.72 * (Math.ceil(4 * count / this.grid.maximum) / 4)
  }

  @Builder
  private statCard(value: string, label: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
      Text(label)
        .fontSize(11.5)
        .fontColor($r('app.color.muted'))
    }
    .layoutWeight(1)
    .padding({ top: 10, bottom: 10 })
    .backgroundColor($r('app.color.surface_muted'))
    .borderRadius(ARadius.md)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private compactHeatmap() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        Text(this.grid.active + ' 天 · ' + this.grid.total + ' 条')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_secondary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(11)
          .fontColor([$r('app.color.muted')])
      }.width('100%').alignItems(VerticalAlign.Center)

      Row({ space: 2.5 }) {
        ForEach(this.grid.weeks, (week: ActivityDay[]) => {
          Column({ space: 2.5 }) {
            ForEach(week, (day: ActivityDay) => {
              Row()
                .width('100%')
                .height(10)
                .borderRadius(2.5)
                .backgroundColor(day.count ? $r('app.color.accent') : $r('app.color.surface_muted'))
                .opacity(day.date ? this.strength(day.count) : 0)
            }, (day: ActivityDay, index: number) => String(index))
          }.layoutWeight(1)
        }, (week: ActivityDay[]) => week[0].date)
      }.width('100%')
    }
    .width('100%')
    .padding(11)
    .backgroundColor($r('app.color.paper'))
    .borderRadius(ARadius.md)
    .border({ width: 0.6, color: $r('app.color.line') })
    .onClick(() => this.onTapCompact?.())
  }

  @Builder
  private heatmap() {
    Column({ space: 14 }) {
      Row() {
        Text('近 12 周活跃度')
          .fontWeight(FontWeight.Bold)
          .fontSize(AType.section)
          .fontColor($r('app.color.ink'))
        Blank()
        Text('UTC')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(ARadius.xs)
      }.width('100%').alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        this.statCard(String(this.grid.active), '活跃天数')
        this.statCard(String(this.grid.total), '笔记总数')
        this.statCard(String(this.grid.maximum), '单日最高')
      }.width('100%')

      Row({ space: 4 }) {
        Column({ space: 4 }) {
          ForEach(['一', '', '三', '', '五', '', '日'], (label: string) => {
            Text(label)
              .fontColor($r('app.color.muted'))
              .fontSize(10.5)
              .height(17)
              .textAlign(TextAlign.Center)
          }, (label: string, index: number) => String(index))
        }.margin({ right: 2 })
        ForEach(this.grid.weeks, (week: ActivityDay[]) => {
          Column({ space: 4 }) {
            ForEach(week, (day: ActivityDay) => {
              Row()
                .width('100%')
                .height(17)
                .borderRadius(4)
                .backgroundColor(day.count ? $r('app.color.accent') : $r('app.color.surface_muted'))
                .opacity(day.date ? this.strength(day.count) : 0)
                .border(day.date && this.selectedDate === day.date
                  ? { width: 1.5, color: $r('app.color.ink') }
                  : { width: 0 })
                .accessibilityText(day.date + '，记录 ' + day.count + ' 条笔记')
                .enabled(!!day.date)
                .onClick(() => {
                  this.selectedDate = day.date
                  this.selectedCount = day.count
                })
            }, (day: ActivityDay, index: number) => String(index))
          }.layoutWeight(1)
        }, (week: ActivityDay[]) => week[0].date)
      }.width('100%')

      Row({ space: 6 }) {
        Text(this.selectedDate
          ? this.selectedDate + ' · ' + this.selectedCount + ' 条笔记'
          : '轻触方格查看当日记录')
          .fontSize(12)
          .fontColor(this.selectedDate ? $r('app.color.link') : $r('app.color.muted'))
          .fontWeight(this.selectedDate ? FontWeight.Medium : FontWeight.Regular)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 3 }) {
          Text('少').fontSize(10.5).fontColor($r('app.color.muted'))
          Row().width(10).height(10).borderRadius(2.5).backgroundColor($r('app.color.surface_muted'))
          ForEach([0.35, 0.58, 0.8, 1], (alpha: number, idx: number) => {
            Row().width(10).height(10).borderRadius(2.5)
              .backgroundColor($r('app.color.accent')).opacity(alpha)
          }, (alpha: number, idx: number) => 'lg-' + idx)
          Text('多').fontSize(10.5).fontColor($r('app.color.muted'))
        }.alignItems(VerticalAlign.Center)
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .padding(16)
    .backgroundColor($r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({ width: 0.8, color: $r('app.color.line') })
    .shadow({ radius: 6, color: $r('app.color.shadow'), offsetY: 1.5 })
  }

  build() {
    Column() {
      if (this.failed) {
        if (this.compact) {
          Row() {
            Text('活跃度加载失败，点此重试').fontSize(11.5).fontColor($r('app.color.muted'))
          }
          .width('100%').padding(10).backgroundColor($r('app.color.paper')).borderRadius(ARadius.md)
          .onClick(() => { this.load(true) })
        } else {
          Column({ space: 8 }) {
            Text('活动记录加载失败').fontSize(14).fontColor($r('app.color.muted'))
            Button('重新加载', { type: ButtonType.Capsule })
              .fontSize(13)
              .height(34)
              .backgroundColor($r('app.color.tint'))
              .fontColor($r('app.color.link'))
              .onClick(() => { this.load(true) })
          }
          .width('100%')
          .padding(20)
          .backgroundColor($r('app.color.panel'))
          .borderRadius(ARadius.lg)
          .border({ width: 0.8, color: $r('app.color.line') })
        }
      } else if (this.grid.weeks.length) {
        if (this.compact) {
          this.compactHeatmap()
        } else {
          this.heatmap()
        }
      } else if (this.compact) {
        Column({ space: 8 }) {
          SkeletonBar({ barWidth: 88, barHeight: 11, radius: 5 })
          SkeletonBar({ barWidth: '100%', barHeight: 86, radius: 6 })
        }
        .width('100%').padding(11).backgroundColor($r('app.color.paper')).borderRadius(ARadius.md)
        .alignItems(HorizontalAlign.Start)
      } else {
        HeatmapSkeleton()
      }
    }.width('100%')
  }
}

@Component
export struct Insights {
  onOpen: (memoId: string) => void = () => {}

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Activity()
        Highlights({ expanded: true, onOpen: this.onOpen })
      }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .edgeEffect(AScroll.edge, AScroll.page)
  }
}
