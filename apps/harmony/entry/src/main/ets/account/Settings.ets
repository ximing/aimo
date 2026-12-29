import { bundleManager, common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { updateManager } from '@kit.AppGalleryKit'
import { api } from '../core/Api'
import { User } from '../core/Models'
import { mediaUrl } from '../core/Protocol'
import { chooseAvatar, uploadAvatar } from './Avatar'
import { changeTheme, readPreference } from './Preferences'
import { isPushEnabled, setPushEnabled } from './Push'
import { IconBtn, SegmentControl } from '../design/UiKit'
import { ARadius, ASize } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

// Set only after the Aimo app filing is issued. A website ICP number is not an app filing.
const APP_ICP_NUMBER: string = ''

interface Nickname {
  nickname: string
}

interface ProfileResult {
  user: User
}

export class SettingsController {
  back: () => void = () => {}
}

@Component
export struct Settings {
  controller: SettingsController = new SettingsController()
  user: User = { uid: '' }
  onUpdated: (value: User) => void = () => {}
  onLogout: () => void = () => {}
  onBack: () => void = () => {}
  @State private profile: User = { uid: '' }
  @State private nickname: string = ''
  @State private photo: string = ''
  @StorageLink('app.theme') private theme: string = ''
  @StorageProp('push.enabled') @Watch('syncPushState') private pushSynced: boolean = false
  @State private push: boolean = false
  @State private busy: string = ''
  @State private version: string = ''
  @State private bundle: string = ''
  @State private about: boolean = false
  private active: boolean = false

  aboutToAppear(): void {
    this.active = true
    this.controller.back = () => this.back()
    this.profile = this.user
    this.nickname = this.user.nickname || ''
    const savedTheme = readPreference('theme')
    if (!this.theme && savedTheme) this.theme = savedTheme
    this.push = isPushEnabled(this.user.uid)
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      this.version = info.versionName ? info.versionName + ' (' + info.versionCode + ')' : ''
      this.bundle = info.name
    } catch {
      this.version = '版本未知'
      this.bundle = this.context().applicationInfo.name
    }
  }

  aboutToDisappear(): void {
    this.active = false
    this.controller.back = () => {}
  }

  private syncPushState(): void {
    if (this.busy !== 'push') this.push = isPushEnabled(this.profile.uid)
  }

  private nicknameChanged(): boolean {
    return this.nickname.trim() !== (this.profile.nickname || '')
  }

  private back(): void {
    if (this.about) {
      this.about = false
    } else if (this.photo) {
      if (this.busy !== 'upload') this.photo = ''
    } else if (this.nicknameChanged() && this.busy !== 'nickname') {
      this.getUIContext().showAlertDialog({
        title: '昵称尚未保存',
        message: '离开后会放弃本次修改。',
        primaryButton: { value: '继续编辑', action: () => {} },
        secondaryButton: { value: '放弃修改', action: () => this.onBack() }
      })
    } else {
      this.onBack()
    }
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private toast(message: string): void {
    if (!this.active) return
    try {
      this.getUIContext().getPromptAction().showToast({ message: message })
    } catch {
      // An asynchronous task can complete as the window leaves the foreground.
    }
  }

  private async run(name: string, action: () => Promise<void>): Promise<void> {
    if (this.busy) return
    this.busy = name
    try {
      await action()
    } catch (error) {
      this.toast((error as Error).message || '操作失败，请稍后重试')
    } finally {
      this.busy = ''
    }
  }

  private saveNickname(): void {
    const value = this.nickname.trim()
    if (!value) {
      this.toast('请输入昵称')
      return
    }
    if (value === this.profile.nickname) return
    this.run('nickname', async () => {
      const request: Nickname = { nickname: value }
      const result = await api.put<ProfileResult>('/user/info', request)
      this.profile = result.user
      this.nickname = result.user.nickname || ''
      this.onUpdated(result.user)
      this.getUIContext().getFocusController().clearFocus()
      this.toast('已保存昵称')
    })
  }

  private saveAvatar(): void {
    this.run('upload', async () => {
      const avatar = await uploadAvatar(this.photo, this.context().cacheDir, () => this.active)
      const current = this.profile
      const updated: User = {
        uid: current.uid, email: current.email, nickname: current.nickname, avatar: avatar, phone: current.phone
      }
      this.profile = updated
      this.photo = ''
      this.onUpdated(updated)
      this.toast('已更新头像')
    })
  }

  private togglePush(target: boolean): void {
    if (target === this.push) return
    this.run('push', async () => {
      try {
        await setPushEnabled(this.profile.uid, target, this.context())
      } finally {
        this.push = isPushEnabled(this.profile.uid)
      }
      this.toast(this.push ? '已开启本机推送' : '已关闭本机推送')
    })
  }

  private checkUpdate(): void {
    this.run('update', async () => {
      try {
        const result = await updateManager.checkAppUpdate(this.context())
        if (!this.active) return
        if (result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
          const shown = await updateManager.showUpdateDialog(this.context())
          if (shown !== updateManager.ShowUpdateResultCode.SHOW_DIALOG_SUCCESS) {
            this.toast('请到应用市场查看更新')
          }
        } else {
          this.toast('应用市场暂无更新')
        }
      } catch (err) {
        const code = (err as BusinessError)?.code
        if (code === 1009400006) {
          this.toast('检查更新过于频繁，请稍后再试')
        } else if (code === 1009400005) {
          this.toast('请先在华为应用市场同意隐私协议')
        } else {
          this.toast('暂时无法检查更新，请稍后前往应用市场查看')
        }
      }
    })
  }

  private open(url: string): void {
    this.context().openLink(url).catch(() => this.toast('请检查浏览器后重试'))
  }

  private logout(): void {
    this.getUIContext().showAlertDialog({
      title: '退出登录？',
      message: '将移除此设备的登录状态并关闭本机推送。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '退出登录', fontColor: $r('app.color.danger'), action: () => this.onLogout() }
    })
  }

  private themeIndex(): number {
    if (this.theme === 'light') return 1
    if (this.theme === 'dark') return 2
    return 0
  }

  private setThemeIndex(index: number): void {
    const id = index === 1 ? 'light' : index === 2 ? 'dark' : ''
    this.run('theme', async () => {
      await changeTheme(id)
      this.theme = id
    })
  }

  @Builder
  private section(title: string) {
    Text(title)
      .fontSize(12.5)
      .fontColor($r('app.color.muted'))
      .fontWeight(FontWeight.Medium)
      .width('100%')
      .margin({ top: 18, bottom: 7 })
      .padding({ left: 6 })
  }

  @Builder
  private menuRow(label: string, value: string, trailing: string, busy: boolean, onTap: () => void) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(15)
        .fontColor($r('app.color.ink'))
      Blank()
      if (busy) {
        LoadingProgress().width(16).height(16).color($r('app.color.accent'))
      } else if (value) {
        Text(value)
          .fontSize(13.5)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '54%' })
      }
      if (trailing) {
        Text(trailing)
          .fontSize(trailing === '↗' ? 14 : 20)
          .fontColor($r('app.color.muted'))
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .padding({ left: 16, right: 14, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Center)
    .stateStyles({
      pressed: {
        .backgroundColor($r('app.color.surface_muted'))
      }
    })
    .onClick(onTap)
  }

  @Builder
  private identity() {
    Column() {
      Row({ space: 14 }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Stack() {
            Text((this.profile.nickname || this.profile.email || 'A').substring(0, 1).toUpperCase())
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.link'))
            if (this.photo || mediaUrl(this.profile.avatar || '')) {
              Image(this.photo || mediaUrl(this.profile.avatar || ''))
                .width(60)
                .height(60)
                .objectFit(ImageFit.Cover)
                .orientation(ImageRotateOrientation.AUTO)
            }
            if (this.busy === 'upload') {
              Stack() {
                LoadingProgress().width(22).height(22).color(Color.White)
              }.width('100%').height('100%').backgroundColor('#66000000')
            }
          }
          .width(60)
          .height(60)
          .borderRadius(30)
          .clip(true)
          .backgroundColor($r('app.color.tint'))
          .border({ width: 1, color: $r('app.color.line') })

          Stack() {
            SymbolGlyph($r('sys.symbol.camera')).fontSize(11).fontColor([Color.White])
          }
          .width(20)
          .height(20)
          .borderRadius(10)
          .backgroundColor($r('app.color.accent'))
          .border({ width: 2, color: $r('app.color.panel') })
        }
        .accessibilityText('选择头像')
        .onClick(() => {
          this.run('choose', async () => {
            const uri = await chooseAvatar()
            if (uri && this.active) this.photo = uri
          })
        })

        Column({ space: 4 }) {
          Text(this.profile.nickname || '未设置昵称')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.profile.email || '未设置邮箱')
            .width('100%')
            .fontSize(13)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .copyOption(CopyOptions.InApp)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 16 })
      .alignItems(VerticalAlign.Center)

      if (this.photo) {
        Row({ space: 8 }) {
          Text('已选择新头像')
            .fontSize(13)
            .fontColor($r('app.color.link'))
            .layoutWeight(1)
          Button('取消', { type: ButtonType.Capsule })
            .fontSize(12.5)
            .height(30)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('app.color.panel'))
            .fontColor($r('app.color.ink_secondary'))
            .enabled(this.busy !== 'upload')
            .onClick(() => { if (!this.busy) this.photo = '' })
          Button(this.busy === 'upload' ? '上传中…' : '保存头像', { type: ButtonType.Capsule })
            .fontSize(12.5)
            .fontWeight(FontWeight.Medium)
            .height(30)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('app.color.accent'))
            .fontColor(Color.White)
            .enabled(!this.busy)
            .onClick(() => this.saveAvatar())
        }
        .width('100%')
        .padding({ left: 16, right: 12, top: 8, bottom: 8 })
        .backgroundColor($r('app.color.tint'))
      }

      Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })

      Row({ space: 10 }) {
        Text('昵称')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .width(44)
        TextInput({ text: this.nickname, placeholder: '设置昵称' })
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.muted'))
          .backgroundColor(Color.Transparent)
          .fontSize(15)
          .height(44)
          .padding({ left: 4, right: 4 })
          .layoutWeight(1)
          .maxLength(64)
          .enterKeyType(EnterKeyType.Done)
          .enabled(this.busy !== 'nickname')
          .onChange((value: string) => { this.nickname = value })
          .onSubmit(() => this.saveNickname())

        if (this.busy === 'nickname') {
          LoadingProgress().width(18).height(18).color($r('app.color.accent'))
        } else if (this.nicknameChanged() && !!this.nickname.trim()) {
          Button('保存', { type: ButtonType.Capsule })
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .height(30)
            .padding({ left: 13, right: 13 })
            .backgroundColor($r('app.color.accent'))
            .fontColor(Color.White)
            .enabled(!this.busy)
            .onClick(() => this.saveNickname())
        } else {
          SymbolGlyph($r('sys.symbol.pencil_line')).fontSize(15).fontColor([$r('app.color.muted')]).opacity(0.7)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 14, top: 4, bottom: 4 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .borderRadius(ARadius.lg)
    .clip(true)
    .backgroundColor($r('app.color.panel'))
    .border({ width: 0.8, color: $r('app.color.line') })
  }

  @Builder
  private preferences() {
    Column() {
      Column({ space: 10 }) {
        Text('外观模式')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .width('100%')
        SegmentControl({
          labels: ['跟随系统', '浅色', '深色'],
          selected: this.themeIndex(),
          onSelect: (index: number) => this.setThemeIndex(index)
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })

      Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })

      Row({ space: 12 }) {
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text('本机推送')
              .fontColor($r('app.color.ink'))
              .fontSize(15)
            if (this.busy === 'push') {
              LoadingProgress().width(14).height(14).color($r('app.color.accent'))
            }
          }.alignItems(VerticalAlign.Center)
          Text('接收复习提醒和订阅内容，通知可能包含摘要。')
            .fontColor($r('app.color.muted'))
            .fontSize(12.5)
            .lineHeight(18)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: this.push })
          .selectedColor($r('app.color.accent'))
          .accessibilityText('本机推送')
          .enabled(!this.busy)
          .onChange((checked: boolean) => this.togglePush(checked))
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 14 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .borderRadius(ARadius.lg)
    .clip(true)
    .backgroundColor($r('app.color.panel'))
    .border({ width: 0.8, color: $r('app.color.line') })
  }

  @Builder
  private filingInfo() {
    if (APP_ICP_NUMBER.length > 0) {
      Column({ space: 5 }) {
        Text(APP_ICP_NUMBER)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .copyOption(CopyOptions.LocalDevice)
        Text('工信部备案查询 ↗')
          .fontSize(13)
          .fontColor($r('app.color.link'))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      .accessibilityText('应用备案号 ' + APP_ICP_NUMBER + '，前往工信部查询')
      .onClick(() => this.open('https://beian.miit.gov.cn/'))
      Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })
    }
  }

  @Builder
  private aboutApp() {
    Column({ space: 16 }) {
      Column({ space: 10 }) {
        Image($r('app.media.logo'))
          .width(68)
          .height(68)
          .borderRadius(18)
          .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 4 })
        Text('Aimo')
          .fontWeight(FontWeight.Bold)
          .fontSize(22)
          .fontColor($r('app.color.ink'))
        Text('版本 ' + this.version)
          .fontSize(13)
          .fontColor($r('app.color.muted'))
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 6 }) {
            if (this.busy === 'update') {
              LoadingProgress().width(14).height(14).color($r('app.color.link'))
            }
            Text(this.busy === 'update' ? '检查中…' : '检查更新')
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.link'))
          }
        }
        .backgroundColor($r('app.color.tint'))
        .height(34)
        .padding({ left: 18, right: 18 })
        .margin({ top: 4 })
        .enabled(!this.busy)
        .onClick(() => this.checkUpdate())
      }
      .width('100%')
      .padding({ top: 24, bottom: 22, left: 16, right: 16 })
      .alignItems(HorizontalAlign.Center)
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.lg)
      .border({ width: 0.8, color: $r('app.color.line') })

      Column() {
        Row({ space: 10 }) {
          Text('应用标识').fontSize(15).fontColor($r('app.color.ink'))
          Blank()
          Text(this.bundle)
            .fontSize(13.5)
            .fontColor($r('app.color.muted'))
            .copyOption(CopyOptions.LocalDevice)
        }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 })
        Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })
        Row({ space: 10 }) {
          Text('开发者').fontSize(15).fontColor($r('app.color.ink'))
          Blank()
          Text('ximing').fontSize(13.5).fontColor($r('app.color.muted'))
        }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 14 })
      }
      .width('100%')
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.lg)
      .border({ width: 0.8, color: $r('app.color.line') })

      Column() {
        this.filingInfo()
        this.menuRow('隐私政策', '', '↗', false,
          () => this.open('https://m.aimo.plus/harmony-privacy.html'))
        Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })
        this.menuRow('GitHub 项目', '', '↗', false,
          () => this.open('https://github.com/ximing/aimo/tree/master/apps/harmony'))
        Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })
        this.menuRow('版本记录', '', '↗', false,
          () => this.open('https://github.com/ximing/aimo/commits/master/apps/harmony'))
      }
      .width('100%')
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.lg)
      .clip(true)
      .border({ width: 0.8, color: $r('app.color.line') })
    }.width('100%')
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        IconBtn({
          glyph: $r('sys.symbol.chevron_left'),
          label: '返回',
          tint: $r('app.color.ink'),
          tap: () => this.back()
        })
        Text(this.about ? '关于 Aimo' : '设置')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
      }
      .height(ASize.header)
      .padding({ left: 6, right: 12 })
      .width('100%')
      .backgroundColor($r('app.color.panel'))
      .alignItems(VerticalAlign.Center)

      Divider().color($r('app.color.line'))

      Scroll() {
        Column() {
          if (this.about) {
            this.aboutApp()
          } else {
            this.identity()

            this.section('外观与通知')
            this.preferences()

            this.section('应用')
            Column() {
              this.menuRow('检查更新', this.version, '›', this.busy === 'update', () => this.checkUpdate())
              Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })
              this.filingInfo()
              this.menuRow('隐私政策', '', '↗', false,
                () => this.open('https://m.aimo.plus/harmony-privacy.html'))
              Divider().color($r('app.color.line')).margin({ left: 16, right: 16 })
              this.menuRow('关于 Aimo', '', '›', false, () => { this.about = true })
            }
            .width('100%')
            .borderRadius(ARadius.lg)
            .clip(true)
            .backgroundColor($r('app.color.panel'))
            .border({ width: 0.8, color: $r('app.color.line') })

            Button('退出登录', { type: ButtonType.Normal })
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .height(48)
              .width('100%')
              .margin({ top: 24 })
              .borderRadius(ARadius.lg)
              .backgroundColor($r('app.color.panel'))
              .border({ width: 0.8, color: $r('app.color.line') })
              .fontColor($r('app.color.danger'))
              .stateStyles({
                pressed: {
                  .backgroundColor($r('app.color.danger_bg'))
                }
              })
              .enabled(!this.busy)
              .onClick(() => this.logout())
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 580 })
        .padding({ left: 16, right: 16, top: 16, bottom: 48 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(AScroll.edge, AScroll.page)
    }.height('100%').width('100%').backgroundColor($r('app.color.paper'))
  }
}
