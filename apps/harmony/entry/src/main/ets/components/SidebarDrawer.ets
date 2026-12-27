import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { User } from '../core/Models'
import { mediaUrl } from '../core/Protocol'
import { changeTheme, readPreference } from '../account/Preferences'
import { Activity } from '../discover/Highlights'
import { ARadius } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

@Component
export struct SidebarContent {
  @Prop user: User
  @Prop activeRoute: string = ''
  @Prop pinned: boolean = false
  onNavigate: (route: string) => void = () => {}
  onShortcuts?: () => void
  onLogout: () => void = () => {}
  @StorageLink('app.theme') private theme: string = ''

  aboutToAppear(): void {
    const saved = readPreference('theme')
    if (!this.theme && saved) this.theme = saved
  }

  private isDarkActive(): boolean {
    if (this.theme === 'dark') return true
    if (this.theme === 'light') return false
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined
      return context?.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    } catch (_) {
      return false
    }
  }

  private nextTheme(): string {
    return this.isDarkActive() ? 'light' : 'dark'
  }

  private themeLabel(): string {
    return this.isDarkActive() ? '切换到浅色' : '切换到深色'
  }

  private async toggleTheme(): Promise<void> {
    const target = this.nextTheme()
    try {
      await changeTheme(target)
      this.theme = target
    } catch (_) {}
  }

  private confirmLogout(): void {
    this.getUIContext().showAlertDialog({
      title: '退出登录？',
      message: '将移除此设备的登录状态并关闭本机推送。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '退出登录', fontColor: $r('app.color.danger'), action: () => this.onLogout() }
    })
  }

  @Builder
  private navRow(mode: string, label: string, glyph: Resource) {
    Row({ space: 12 }) {
      SymbolGlyph(glyph)
        .fontSize(19)
        .fontColor([this.activeRoute === mode ? $r('app.color.accent') : $r('app.color.ink_secondary')])
      Text(label)
        .fontSize(14.5)
        .fontWeight(this.activeRoute === mode ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.activeRoute === mode ? $r('app.color.link') : $r('app.color.ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(44)
    .padding({ left: 12, right: 12 })
    .borderRadius(ARadius.md)
    .backgroundColor(this.activeRoute === mode ? $r('app.color.tint') : Color.Transparent)
    .stateStyles({
      pressed: {
        .backgroundColor($r('app.color.surface_muted'))
      }
    })
    .onClick(() => this.onNavigate(mode))
  }

  build() {
    Column() {
      Row({ space: 11 }) {
        Stack() {
          Text((this.user.nickname || this.user.email || 'A').substring(0, 1).toUpperCase())
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.link'))
          if (mediaUrl(this.user.avatar || '')) {
            Image(mediaUrl(this.user.avatar || ''))
              .width(42)
              .height(42)
              .objectFit(ImageFit.Cover)
              .orientation(ImageRotateOrientation.AUTO)
          }
        }
        .width(42)
        .height(42)
        .borderRadius(21)
        .clip(true)
        .backgroundColor($r('app.color.tint'))
        .border({ width: 0.8, color: $r('app.color.line') })

        Column({ space: 2 }) {
          Text(this.user.nickname || 'Aimo 用户')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.user.email) {
            Text(this.user.email)
              .fontSize(11.5)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 14, right: 12, top: 16, bottom: 12 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => this.onNavigate('settings'))

      Scroll() {
        Column({ space: 12 }) {
          Activity({
            compact: true,
            onTapCompact: () => this.onNavigate('insights')
          })

          Column({ space: 3 }) {
            this.navRow('', '全部笔记', $r('sys.symbol.doc_text'))
            this.navRow('reviews', '复习卡片', $r('sys.symbol.clock'))
            this.navRow('insights', '记录与回顾', $r('sys.symbol.waveform'))
            this.navRow('settings', '设置', $r('sys.symbol.gearshape'))

            Row({ space: 12 }) {
              SymbolGlyph(this.isDarkActive() ? $r('sys.symbol.sun_max') : $r('sys.symbol.moon'))
                .fontSize(19)
                .fontColor([$r('app.color.ink_secondary')])
              Text(this.themeLabel())
                .fontSize(14.5)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
                .maxLines(1)
            }
            .width('100%')
            .height(44)
            .padding({ left: 12, right: 12 })
            .borderRadius(ARadius.md)
            .stateStyles({
              pressed: {
                .backgroundColor($r('app.color.surface_muted'))
              }
            })
            .onClick(() => this.toggleTheme())
          }.width('100%')
        }.width('100%').padding({ left: 10, right: 10, bottom: 12 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(AScroll.edge, AScroll.nested)

      Divider().color($r('app.color.line')).margin({ left: 12, right: 12 })

      Row({ space: 4 }) {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.power'))
            .fontSize(17)
            .fontColor([$r('app.color.danger')])
          Text('退出登录')
            .fontSize(13.5)
            .fontColor($r('app.color.danger'))
        }
        .layoutWeight(1)
        .height(40)
        .padding({ left: 10, right: 8 })
        .borderRadius(ARadius.md)
        .stateStyles({
          pressed: {
            .backgroundColor($r('app.color.danger_bg'))
          }
        })
        .onClick(() => this.confirmLogout())

        if (this.pinned && this.onShortcuts) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.keyboard'))
              .fontSize(17)
              .fontColor([$r('app.color.muted')])
          }
          .width(36)
          .height(36)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .stateStyles({
            pressed: {
              .backgroundColor($r('app.color.surface_muted'))
            }
          })
          .accessibilityText('外接键盘快捷键')
          .onClick(() => this.onShortcuts?.())
        }
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 12 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.panel'))
  }
}
