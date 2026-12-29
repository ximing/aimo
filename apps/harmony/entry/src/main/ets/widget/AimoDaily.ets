interface CardNote {
  id: string
  kind: string
  badge: string
  date: string
  text: string
}

const storage = new LocalStorage()

@Entry(storage)
@Component
struct AimoDaily {
  @LocalStorageProp('due') due: string = ''
  @LocalStorageProp('today') today: string = ''
  @LocalStorageProp('dim') dim: number = 3
  @LocalStorageProp('synced') synced: boolean = false
  @LocalStorageProp('picks') picks: string = '—'
  @LocalStorageProp('pickId') pickId: string = ''
  @LocalStorageProp('history') history: string = '—'
  @LocalStorageProp('historyId') historyId: string = ''
  @LocalStorageProp('pickNotes') @Watch('onNotesChanged') pickNotes: CardNote[] = []
  @LocalStorageProp('historyNotes') @Watch('onNotesChanged') historyNotes: CardNote[] = []
  @State private currentIndex: number = 0
  private readonly swiperController: SwiperController = new SwiperController()

  private onNotesChanged(): void {
    const total = this.carouselNotes().length
    if (this.currentIndex >= total) {
      this.currentIndex = 0
    }
  }

  private open(target: string, memoId: string = ''): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: { aimoTarget: target, aimoMemoId: memoId }
    })
  }

  private openNote(note: CardNote): void {
    this.open(note.id ? 'memo' : 'insights', note.id)
  }

  private primaryNote(): CardNote | undefined {
    return this.historyNotes[0] || this.pickNotes[0]
  }

  private carouselNotes(): CardNote[] {
    const list: CardNote[] = []
    const seen: Record<string, boolean> = {}
    const maxLen = Math.max(this.historyNotes.length, this.pickNotes.length)
    for (let i = 0; i < maxLen; i++) {
      const h = this.historyNotes[i]
      if (h && !seen[h.id]) {
        seen[h.id] = true
        list.push(h)
      }
      const p = this.pickNotes[i]
      if (p && !seen[p.id]) {
        seen[p.id] = true
        list.push(p)
      }
    }
    return list
  }

  private largeNotes(): CardNote[] {
    const list: CardNote[] = []
    if (this.historyNotes[0]) list.push(this.historyNotes[0])
    for (const item of this.pickNotes) {
      if (list.length >= 3) break
      list.push(item)
    }
    for (const item of this.historyNotes.slice(1)) {
      if (list.length >= 3) break
      list.push(item)
    }
    return list
  }

  private activeIndex(total: number): number {
    if (total <= 0) return 0
    return this.currentIndex >= total ? 0 : this.currentIndex
  }

  @Builder
  private noteTile(note: CardNote, lines: number) {
    Column({ space: 6 }) {
      Row({ space: 4 }) {
        Text(note.badge)
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(note.kind === 'history' ? $r('app.color.amber_fg') : $r('app.color.link'))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(note.kind === 'history' ? $r('app.color.amber_bg') : $r('app.color.tint'))
          .borderRadius(999)
          .maxLines(1)
        Blank()
        if (note.date) {
          Text(note.date)
            .fontSize(10.5)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
        }
      }.width('100%').alignItems(VerticalAlign.Center)

      Text(note.text)
        .fontSize(this.dim === 2 ? 13 : 13)
        .lineHeight(this.dim === 2 ? 18.5 : 19)
        .fontColor($r('app.color.ink'))
        .maxLines(lines)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 11, right: 11, top: 9, bottom: 9 })
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    .backgroundColor($r('app.color.paper'))
    .borderRadius(12)
    .border({ width: 0.6, color: $r('app.color.line') })
    .onClick(() => this.openNote(note))
  }

  @Builder
  private carouselPager(total: number) {
    Row({ space: 1 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(11)
          .fontColor([$r('app.color.muted')])
      }
      .width(22)
      .height(24)
      .borderRadius(12)
      .accessibilityText('上一条')
      .onClick(() => { this.swiperController.showPrevious() })

      Text(String(this.activeIndex(total) + 1) + '/' + String(total))
        .fontSize(10.5)
        .fontColor($r('app.color.muted'))
        .maxLines(1)

      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(11)
          .fontColor([$r('app.color.muted')])
      }
      .width(22)
      .height(24)
      .borderRadius(12)
      .accessibilityText('下一条')
      .onClick(() => { this.swiperController.showNext() })
    }
    .height(26)
    .padding({ left: 2, right: 2 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor($r('app.color.paper'))
    .borderRadius(13)
    .border({ width: 0.6, color: $r('app.color.line') })
  }

  @Builder
  private header(carouselTotal: number) {
    Row({ space: 6 }) {
      Row({ space: 5 }) {
        Image($r('app.media.logo')).width(18).height(18).borderRadius(5)
        Text(this.due ? '复习 ' + this.due + ' 张' : '每日回顾')
          .fontColor($r('app.color.ink'))
          .fontWeight(FontWeight.Bold)
          .fontSize(13.5)
          .minFontSize(11)
          .maxFontSize(13.5)
          .maxLines(1)
        if (this.dim !== 2 && this.today) {
          Text(this.today)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick(() => { this.open(this.due ? 'review' : 'insights') })

      if (this.dim === 3 && this.synced && carouselTotal > 1) {
        this.carouselPager(carouselTotal)
      }

      if (this.dim === 2) {
        Stack() {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(13)
            .fontColor([Color.White])
        }
        .width(26)
        .height(26)
        .borderRadius(13)
        .backgroundColor($r('app.color.accent'))
        .accessibilityText('写笔记')
        .onClick(() => { this.open('compose') })
      } else {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(12.5)
            .fontColor([Color.White])
          Text('写笔记')
            .fontColor(Color.White)
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
        }
        .height(26)
        .padding({ left: 9, right: 10 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.accent'))
        .borderRadius(13)
        .onClick(() => { this.open('compose') })
      }
    }
    .width('100%')
    .height(28)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private placeholder(title: string, subtitle: string) {
    Column({ space: 4 }) {
      Text(title)
        .fontColor($r('app.color.link'))
        .fontWeight(FontWeight.Medium)
        .fontSize(13.5)
        .maxLines(1)
      Text(subtitle)
        .fontColor($r('app.color.muted'))
        .fontSize(11.5)
        .maxLines(2)
        .textAlign(TextAlign.Center)
    }
    .layoutWeight(1)
    .width('100%')
    .padding(12)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.paper'))
    .borderRadius(12)
    .border({ width: 0.6, color: $r('app.color.line') })
    .onClick(() => { this.open('insights') })
  }

  build() {
    Column({ space: 8 }) {
      this.header(this.carouselNotes().length)

      if (!this.synced) {
        this.placeholder('打开 Aimo 查看', '每日推荐与往年今日')
      } else if (!this.pickNotes.length && !this.historyNotes.length) {
        this.placeholder('今日暂无回顾笔记', '点右上角随时记下一条新想法')
      } else if (this.dim === 2) {
        if (this.primaryNote()) {
          Column() {
            this.noteTile(this.primaryNote()!, 4)
          }.width('100%').layoutWeight(1)
        }
      } else if (this.dim === 4) {
        Column({ space: 8 }) {
          ForEach(this.largeNotes(), (note: CardNote) => {
            Column() {
              this.noteTile(note, 2)
            }.width('100%').layoutWeight(1)
          }, (note: CardNote) => note.kind + ':' + note.id)
        }.width('100%').layoutWeight(1)
      } else {
        Swiper(this.swiperController) {
          ForEach(this.carouselNotes(), (note: CardNote) => {
            Column() {
              this.noteTile(note, 3)
            }.width('100%').height('100%')
          }, (note: CardNote) => note.kind + ':' + note.id)
        }
        .width('100%')
        .layoutWeight(1)
        .vertical(true)
        .autoPlay(this.carouselNotes().length > 1)
        .interval(6000)
        .loop(this.carouselNotes().length > 1)
        .disableSwipe(false)
        .indicator(false)
        .onChange((index: number) => { this.currentIndex = index })
      }
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor($r('app.color.panel'))
  }
}
