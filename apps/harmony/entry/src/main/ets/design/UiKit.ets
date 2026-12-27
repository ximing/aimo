import { ARadius, ASize, ASpace, AType } from './Tokens'

@Component
export struct IconBtn {
  @Prop glyph: Resource
  @Prop label: string = ''
  @Prop tint: ResourceColor = $r('app.color.ink_secondary')
  @Prop iconSize: number = ASize.icon
  @Prop btnSize: number = 40
  @Prop badge: boolean = false
  @Prop disabled: boolean = false
  tap: () => void = () => {}

  build() {
    Button({ type: ButtonType.Circle }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        SymbolGlyph(this.glyph)
          .fontSize(this.iconSize)
          .fontColor([this.tint])
        if (this.badge) {
          Row()
            .width(7)
            .height(7)
            .borderRadius(4)
            .backgroundColor($r('app.color.accent'))
            .border({ width: 1.5, color: $r('app.color.paper') })
            .offset({ x: 3, y: -2 })
        }
      }
    }
    .width(this.btnSize)
    .height(this.btnSize)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .stateStyles({
      pressed: {
        .backgroundColor($r('app.color.pressed'))
      }
    })
    .accessibilityText(this.label)
    .enabled(!this.disabled)
    .onClick(() => this.tap())
  }
}

@Component
export struct SegmentControl {
  @Prop labels: string[] = []
  @Prop selected: number = 0
  onSelect: (index: number) => void = () => {}

  build() {
    Row({ space: 3 }) {
      ForEach(this.labels, (label: string, index: number) => {
        Row() {
          Text(label)
            .width('100%')
            .textAlign(TextAlign.Center)
            .fontSize(AType.control)
            .fontWeight(this.selected === index ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.selected === index ? $r('app.color.ink') : $r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .height(34)
        .padding({ left: 6, right: 6 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .borderRadius(ARadius.sm + 1)
        .backgroundColor(this.selected === index ? $r('app.color.segment_face') : Color.Transparent)
        .shadow(this.selected === index
          ? { radius: 4, color: $r('app.color.shadow'), offsetY: 1 }
          : { radius: 0, color: Color.Transparent })
        .animation({ duration: 160, curve: Curve.EaseOut })
        .focusable(true)
        .accessibilityText(label)
        .accessibilitySelected(this.selected === index)
        .onClick(() => {
          if (this.selected !== index) this.onSelect(index)
        })
      }, (label: string, index: number) => index + ':' + label)
    }
    .width('100%')
    .padding(3)
    .borderRadius(ARadius.md)
    .backgroundColor($r('app.color.surface_muted'))
  }
}

@Component
export struct EmptyState {
  @Prop glyph?: Resource = undefined
  @Prop title: string = ''
  @Prop subtitle: string = ''
  @Prop actionLabel: string = ''
  @Prop danger: boolean = false
  onAction?: () => void

  build() {
    Column({ space: ASpace.md }) {
      if (this.glyph) {
        Stack() {
          SymbolGlyph(this.glyph)
            .fontSize(26)
            .fontColor([this.danger ? $r('app.color.danger') : $r('app.color.link')])
        }
        .width(58)
        .height(58)
        .borderRadius(29)
        .backgroundColor(this.danger ? $r('app.color.danger_bg') : $r('app.color.tint'))
      }
      Column({ space: 5 }) {
        Text(this.title)
          .fontSize(AType.section)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .textAlign(TextAlign.Center)
        if (this.subtitle) {
          Text(this.subtitle)
            .fontSize(AType.control)
            .lineHeight(20)
            .fontColor($r('app.color.muted'))
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 280 })
        }
      }.alignItems(HorizontalAlign.Center)
      if (this.actionLabel && this.onAction) {
        Button(this.actionLabel, { type: ButtonType.Capsule })
          .fontSize(AType.label)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.accent'))
          .height(38)
          .padding({ left: 20, right: 20 })
          .margin({ top: 4 })
          .onClick(() => this.onAction?.())
      }
    }
    .width('100%')
    .padding({ top: 36, bottom: 36, left: 24, right: 24 })
    .alignItems(HorizontalAlign.Center)
  }
}
