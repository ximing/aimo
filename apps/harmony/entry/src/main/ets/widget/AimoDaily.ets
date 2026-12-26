const storage = new LocalStorage()

@Entry(storage)
@Component
struct AimoDaily {
  @LocalStorageProp('today') today: string = ''
  @LocalStorageProp('picks') picks: string = '—'
  @LocalStorageProp('pickId') pickId: string = ''
  @LocalStorageProp('history') history: string = '—'
  @LocalStorageProp('historyId') historyId: string = ''

  private open(target: string, memoId: string = ''): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: { aimoTarget: target, aimoMemoId: memoId }
    })
  }

  @Builder
  private count(old: boolean) {
    Column({ space: 2 }) {
      Text(old ? this.history : this.picks).fontColor($r('app.color.link')).fontSize(22).fontWeight(FontWeight.Bold)
        .minFontSize(14).maxFontSize(22).maxLines(1)
      Text(old ? '往年今日' : '每日推荐').fontColor($r('app.color.ink')).fontSize(12)
        .minFontSize(9).maxFontSize(12).maxLines(1)
    }
    .height('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.tint')).borderRadius(12)
    .onClick(() => {
      const id = old ? this.historyId : this.pickId
      this.open(id ? 'memo' : 'insights', id)
    })
  }

  build() {
    Column({ space: 7 }) {
      Row({ space: 5 }) {
        Image($r('app.media.logo')).width(19).height(19).borderRadius(5)
        Text('每日回顾').fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
          .fontSize(14).minFontSize(10).maxFontSize(14).maxLines(1).layoutWeight(1)
        Text(this.today).fontSize(11).fontColor($r('app.color.muted')).maxLines(1)
      }
      .width('100%').height(23)
      .onClick(() => { this.open('insights') })
      if (this.picks === '—' && this.history === '—') {
        Column({ space: 3 }) {
          Text('打开 Aimo 查看').fontColor($r('app.color.link')).fontWeight(FontWeight.Medium)
            .fontSize(14).minFontSize(11).maxFontSize(14).maxLines(1)
          Text('每日推荐 · 往年今日').fontColor($r('app.color.ink'))
            .fontSize(11).minFontSize(9).maxFontSize(11).maxLines(1)
        }
        .layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.tint')).borderRadius(12)
        .onClick(() => { this.open('insights') })
      } else {
        Row({ space: 6 }) {
          this.count(false)
          this.count(true)
        }.width('100%').layoutWeight(1)
      }
      Row({ space: 6 }) {
        Image($r('app.media.ic_pen')).width(16).height(16)
        Text('写笔记').fontColor(Color.White).fontSize(14).fontWeight(FontWeight.Medium)
      }
      .width('100%').height(34).justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.accent')).borderRadius(18)
      .onClick(() => { this.open('compose') })
    }
    .width('100%').height('100%').padding(12).backgroundColor($r('app.color.panel'))
  }
}
