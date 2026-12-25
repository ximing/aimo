import { api } from '../core/Api'
import { ActivityData, ActivityDay, ActivityGrid, activityGrid, dayKey } from './Discovery'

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

  aboutToAppear(): void {
    this.load(false)
    this.load(true)
  }

  private async load(old: boolean): Promise<void> {
    this.pending++
    try {
      const path = old ? '/insights/on-this-day' : '/insights/daily-recommendations'
      const notes = (await api.get<FeaturedList>(path)).items
      if (old) {
        this.history = notes
        this.historyFailed = false
      } else {
        this.picks = notes
        this.picksFailed = false
      }
    } catch {
      if (old) {
        this.historyFailed = true
      } else {
        this.picksFailed = true
      }
    } finally {
      this.pending--
    }
  }

  @Builder
  private note(item: FeaturedNote, history: boolean) {
    Column({ space: 7 }) {
      Row() {
        Text(history ? '往年今日' : '每日推荐').fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.link'))
        Blank()
        Text(dayKey(new Date(item.createdAt))).fontSize(11).fontColor($r('app.color.muted'))
      }.width('100%')
      Text(item.content.trim() || '附件笔记').width('100%')
        .fontColor($r('app.color.ink')).fontSize(15).lineHeight(22)
        .maxLines(this.expanded ? 5 : 2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(this.expanded ? '100%' : 232).constraintSize({ minHeight: 96 }).padding(14)
    .backgroundColor(history ? $r('app.color.panel') : $r('app.color.tint'))
    .border({ width: history ? 1 : 0, color: $r('app.color.line'), radius: 16 })
    .alignItems(HorizontalAlign.Start).focusable(true)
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
    Column() {
      if (this.expanded) {
        Column({ space: 10 }) {
          this.notes()
          if (!this.pending && !this.picksFailed && !this.historyFailed &&
            !this.picks.length && !this.history.length) {
            Text('今天暂无推荐或往年笔记').fontSize(14).fontColor($r('app.color.muted')).padding(10)
          }
        }.width('100%')
      } else if (this.picks.length || this.history.length) {
        Scroll() {
          Row({ space: 10 }) {
            this.notes()
          }.alignItems(VerticalAlign.Top)
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .width('100%').align(Alignment.Start)
      }
      if (this.pending > 0 && this.expanded) {
        LoadingProgress().height(28).width(28).color($r('app.color.accent'))
      } else if (this.pending === 0 && (this.picksFailed || this.historyFailed)) {
        Button(this.historyFailed && !this.picksFailed ? '往年今日加载失败，重试' : '推荐加载失败，重试')
          .fontSize(13).fontColor($r('app.color.muted')).backgroundColor(Color.Transparent)
          .onClick(() => {
            if (this.picksFailed) {
              this.load(false)
            }
            if (this.historyFailed) {
              this.load(true)
            }
          })
      }
    }.width('100%')
  }
}

@Component
export struct Activity {
  @State private grid: ActivityGrid = { weeks: [], total: 0, active: 0, maximum: 0 }
  @State private selected: string = ''
  @State private failed: boolean = false

  aboutToAppear(): void {
    this.load()
  }

  private async load(): Promise<void> {
    this.failed = false
    try {
      const data = await api.get<ActivityData>('/insights/activity?days=90')
      this.grid = activityGrid(data)
    } catch {
      this.failed = true
    }
  }

  private strength(count: number): number {
    if (count === 0 || this.grid.maximum === 0) {
      return 1
    }
    return Math.ceil(4 * count / this.grid.maximum) / 4
  }

  @Builder
  private heatmap() {
    Column({ space: 12 }) {
      Row() {
        Text('近 12 周').fontWeight(FontWeight.Medium).fontSize(15).fontColor($r('app.color.ink'))
        Blank()
        Text(this.grid.active + ' 天 · ' + this.grid.total + ' 条笔记')
          .fontSize(13).fontColor($r('app.color.muted'))
      }.width('100%')
      Row({ space: 4 }) {
        Column({ space: 4 }) {
          ForEach(['一', '', '三', '', '五', '', '日'], (label: string) => {
            Text(label).fontColor($r('app.color.muted')).fontSize(11).height(18)
          }, (label: string, index: number) => String(index))
        }
        ForEach(this.grid.weeks, (week: ActivityDay[]) => {
          Column({ space: 4 }) {
            ForEach(week, (day: ActivityDay) => {
              Row().width('100%').height(18).borderRadius(4)
                .backgroundColor(day.count ? $r('app.color.accent') : $r('app.color.line'))
                .opacity(day.date ? this.strength(day.count) : 0)
                .accessibilityText(day.date + '，记录 ' + day.count + ' 条笔记')
                .enabled(!!day.date).onClick(() => { this.selected = day.date + ' · ' + day.count + ' 条笔记' })
            }, (day: ActivityDay, index: number) => String(index))
          }.layoutWeight(1)
        }, (week: ActivityDay[]) => week[0].date)
      }.width('100%')
      Text(this.selected ? this.selected + '（UTC）' : '按 UTC 日期统计，轻触方格查看数量')
        .fontSize(12).fontColor($r('app.color.muted'))
    }.padding(16).backgroundColor($r('app.color.panel')).borderRadius(16)
  }

  build() {
    Column() {
      if (this.failed) {
        Button('活动记录加载失败，重试').fontSize(14).backgroundColor(Color.Transparent)
          .fontColor($r('app.color.danger')).onClick(() => { this.load() })
      } else if (this.grid.weeks.length) {
        this.heatmap()
      } else {
        LoadingProgress().width(30).height(30).color($r('app.color.accent'))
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
      }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 20 })
    }.width('100%').height('100%').align(Alignment.Top)
  }
}
