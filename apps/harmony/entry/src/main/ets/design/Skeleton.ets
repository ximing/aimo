import { ARadius, ASpace } from './Tokens'

@Component
export struct SkeletonBar {
  barWidth: Length = '100%'
  barHeight: number = 14
  radius: number = ARadius.xs
  @State private pulse: number = 0.55

  aboutToAppear(): void {
    this.pulse = 1
  }

  build() {
    Row()
      .width(this.barWidth)
      .height(this.barHeight)
      .borderRadius(this.radius)
      .backgroundColor($r('app.color.skeleton'))
      .opacity(this.pulse)
      .animation({
        duration: 900,
        curve: Curve.EaseInOut,
        iterations: -1,
        playMode: PlayMode.Alternate
      })
  }
}

@Component
export struct MemoCardSkeleton {
  short: boolean = false

  build() {
    Column({ space: 10 }) {
      Row() {
        SkeletonBar({ barWidth: 88, barHeight: 11, radius: 5 })
        Blank()
        SkeletonBar({ barWidth: 20, barHeight: 11, radius: 5 })
      }.width('100%')
      Column({ space: 8 }) {
        SkeletonBar({ barWidth: '94%', barHeight: 14, radius: 6 })
        SkeletonBar({ barWidth: this.short ? '68%' : '86%', barHeight: 14, radius: 6 })
        if (!this.short) {
          SkeletonBar({ barWidth: '58%', barHeight: 14, radius: 6 })
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
      Row({ space: 8 }) {
        SkeletonBar({ barWidth: 52, barHeight: 20, radius: 10 })
        SkeletonBar({ barWidth: 64, barHeight: 20, radius: 10 })
      }.width('100%').margin({ top: 2 })
    }
    .width('100%')
    .padding({ top: 14, bottom: 14, left: 16, right: 16 })
    .backgroundColor($r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({ width: 1, color: $r('app.color.line') })
  }
}

@Component
export struct TimelineSkeleton {
  count: number = 4

  build() {
    Column({ space: 10 }) {
      ForEach(Array.from({ length: this.count }, (_: undefined, idx: number) => idx), (idx: number) => {
        MemoCardSkeleton({ short: idx % 2 === 1 })
      }, (idx: number) => 'sk-' + idx)
    }.width('100%').padding({ top: 4, bottom: 16 })
  }
}

@Component
export struct HighlightsSkeleton {
  expanded: boolean = false

  @Builder
  private card() {
    Column({ space: 10 }) {
      Row() {
        SkeletonBar({ barWidth: 58, barHeight: 18, radius: 9 })
        Blank()
        SkeletonBar({ barWidth: 52, barHeight: 11, radius: 5 })
      }.width('100%')
      Column({ space: 7 }) {
        SkeletonBar({ barWidth: '92%', barHeight: 13, radius: 6 })
        SkeletonBar({ barWidth: '66%', barHeight: 13, radius: 6 })
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    .width(this.expanded ? '100%' : 228)
    .height(94)
    .padding(14)
    .backgroundColor($r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({ width: 1, color: $r('app.color.line') })
  }

  build() {
    if (this.expanded) {
      Column({ space: 10 }) {
        this.card()
        this.card()
      }.width('100%')
    } else {
      Scroll() {
        Row({ space: 10 }) {
          this.card()
          this.card()
          this.card()
        }.padding({ top: 2, bottom: 2 })
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .width('100%').align(Alignment.Start)
    }
  }
}

@Component
export struct DetailSkeleton {
  build() {
    Column({ space: 18 }) {
      Row() {
        SkeletonBar({ barWidth: 110, barHeight: 12, radius: 6 })
        Blank()
        SkeletonBar({ barWidth: 44, barHeight: 20, radius: 10 })
      }.width('100%')
      Row({ space: 8 }) {
        SkeletonBar({ barWidth: 58, barHeight: 24, radius: 12 })
        SkeletonBar({ barWidth: 66, barHeight: 24, radius: 12 })
        SkeletonBar({ barWidth: 54, barHeight: 24, radius: 12 })
      }.width('100%')
      Column({ space: 11 }) {
        SkeletonBar({ barWidth: '96%', barHeight: 16, radius: 6 })
        SkeletonBar({ barWidth: '90%', barHeight: 16, radius: 6 })
        SkeletonBar({ barWidth: '84%', barHeight: 16, radius: 6 })
        SkeletonBar({ barWidth: '92%', barHeight: 16, radius: 6 })
        SkeletonBar({ barWidth: '56%', barHeight: 16, radius: 6 })
      }.width('100%').alignItems(HorizontalAlign.Start)
      Divider().color($r('app.color.line')).margin({ top: 8 })
      SkeletonBar({ barWidth: 84, barHeight: 15, radius: 6 })
      Column({ space: 10 }) {
        SkeletonBar({ barWidth: '100%', barHeight: 72, radius: 12 })
        SkeletonBar({ barWidth: '100%', barHeight: 72, radius: 12 })
      }.width('100%')
    }
    .width('100%')
    .constraintSize({ maxWidth: 720 })
    .padding({ left: 20, right: 20, top: 16, bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct HeatmapSkeleton {
  build() {
    Column({ space: 14 }) {
      Row() {
        SkeletonBar({ barWidth: 76, barHeight: 15, radius: 6 })
        Blank()
        SkeletonBar({ barWidth: 108, barHeight: 13, radius: 6 })
      }.width('100%')
      Row({ space: 8 }) {
        SkeletonBar({ barWidth: '30%', barHeight: 46, radius: 10 })
        SkeletonBar({ barWidth: '30%', barHeight: 46, radius: 10 })
        SkeletonBar({ barWidth: '30%', barHeight: 46, radius: 10 })
      }.width('100%').justifyContent(FlexAlign.SpaceBetween)
      SkeletonBar({ barWidth: '100%', barHeight: 142, radius: 10 })
      Row() {
        SkeletonBar({ barWidth: 136, barHeight: 11, radius: 5 })
        Blank()
        SkeletonBar({ barWidth: 74, barHeight: 11, radius: 5 })
      }.width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({ width: 1, color: $r('app.color.line') })
  }
}

@Component
export struct BusyHud {
  label: string = '处理中…'

  build() {
    Stack() {
      Row({ space: ASpace.md }) {
        LoadingProgress().width(22).height(22).color($r('app.color.accent'))
        Text(this.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      }
      .padding({ left: 18, right: 20, top: 12, bottom: 12 })
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.pill)
      .border({ width: 1, color: $r('app.color.line') })
      .shadow({ radius: 20, color: $r('app.color.shadow'), offsetY: 6 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#1E000000')
  }
}
