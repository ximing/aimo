import { bundleManager, common } from '@kit.AbilityKit'
import { updateManager } from '@kit.AppGalleryKit'
import { api } from '../core/Api'
import { User } from '../core/Models'
import { mediaUrl } from '../core/Protocol'
import { chooseAvatar, uploadAvatar } from './Avatar'
import { changeTheme, readPreference } from './Preferences'
import { isPushEnabled, setPushEnabled } from './Push'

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
  @State private theme: string = ''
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
    this.theme = readPreference('theme')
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

  private back(): void {
    if (this.about) {
      this.about = false
    } else if (this.photo) {
      if (this.busy !== 'upload') this.photo = ''
    } else if (this.nickname.trim() !== (this.profile.nickname || '') && this.busy !== 'nickname') {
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

  private togglePush(): void {
    this.run('push', async () => {
      try {
        await setPushEnabled(this.profile.uid, !this.push, this.context())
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
      } catch {
        this.toast('暂时无法检查更新，请稍后前往应用市场查看')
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
      secondaryButton: { value: '退出登录', action: () => this.onLogout() }
    })
  }

  @Builder
  private section(title: string) {
    Text(title).fontSize(14).fontColor($r('app.color.muted')).fontWeight(FontWeight.Medium)
      .width('100%').margin({ top: 22, bottom: 8 }).padding({ left: 4 })
  }

  @Builder
  private identity() {
    Column({ space: 14 }) {
      Row({ space: 16 }) {
        Stack() {
          Text((this.profile.nickname || this.profile.email || 'A').substring(0, 1).toUpperCase())
            .fontSize(25).fontWeight(FontWeight.Bold).fontColor($r('app.color.link'))
          if (this.photo || mediaUrl(this.profile.avatar || '')) {
            Image(this.photo || mediaUrl(this.profile.avatar || '')).width(72).height(72)
              .objectFit(ImageFit.Cover).orientation(ImageRotateOrientation.AUTO)
          }
        }.width(72).height(72).borderRadius(36).clip(true).backgroundColor($r('app.color.tint'))
          .accessibilityText('选择头像')
          .onClick(() => {
            this.run('choose', async () => {
              const uri = await chooseAvatar()
              if (uri && this.active) this.photo = uri
            })
          })
        Column({ space: 6 }) {
          Text(this.profile.email || '未设置邮箱').width('100%').fontSize(15).fontColor($r('app.color.ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.InApp)
          if (this.photo) {
            Row({ space: 12 }) {
              Button(this.busy === 'upload' ? '上传中' : '使用头像').fontSize(14)
                .backgroundColor($r('app.color.accent')).fontColor(Color.White).height(36)
                .onClick(() => this.saveAvatar())
              Text('取消').fontColor($r('app.color.muted')).fontSize(14).height(36)
                .onClick(() => { if (!this.busy) this.photo = '' })
            }
          } else {
            Text('点击更换头像 · 邮箱只读').fontSize(13).fontColor($r('app.color.muted'))
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%')
      Divider().color($r('app.color.line'))
      Row({ space: 10 }) {
        Text('昵称').fontSize(15).fontColor($r('app.color.ink'))
        TextInput({ text: this.nickname, placeholder: '输入昵称' })
          .fontColor($r('app.color.ink')).backgroundColor($r('app.color.paper'))
          .fontSize(15).height(44).borderRadius(12).layoutWeight(1).maxLength(64)
          .enabled(this.busy !== 'nickname')
          .onChange((value: string) => { this.nickname = value })
          .onSubmit(() => this.saveNickname())
        Button(this.busy === 'nickname' ? '保存中' : '保存').fontSize(14)
          .backgroundColor($r('app.color.accent')).fontColor(Color.White).height(40)
          .enabled(!this.busy && !!this.nickname.trim() && this.nickname.trim() !== this.profile.nickname)
          .onClick(() => this.saveNickname())
      }.width('100%')
    }.padding(16).width('100%').borderRadius(20).backgroundColor($r('app.color.panel'))
  }

  @Builder
  private themeButton(id: string, label: string) {
    Button(label, { type: ButtonType.Normal }).fontSize(14)
      .backgroundColor(this.theme === id ? $r('app.color.tint') : Color.Transparent)
      .fontColor(this.theme === id ? $r('app.color.link') : $r('app.color.muted'))
      .layoutWeight(1).height(44).borderRadius(12).padding(0)
      .onClick(() => {
        this.run('theme', async () => {
          await changeTheme(id)
          this.theme = id
        })
      })
  }

  @Builder
  private preferences() {
    Column({ space: 16 }) {
      Row() {
        this.themeButton('', '跟随系统')
        this.themeButton('light', '浅色')
        this.themeButton('dark', '深色')
      }.width('100%').borderRadius(14).padding(3).backgroundColor($r('app.color.paper'))
      Divider().color($r('app.color.line'))
      Row({ space: 10 }) {
        Column({ space: 5 }) {
          Text('本机推送').fontColor($r('app.color.ink')).fontSize(16).fontWeight(FontWeight.Medium)
          Text('接收复习提醒和订阅内容，通知可能显示笔记摘要。')
            .fontColor($r('app.color.muted')).fontSize(13).lineHeight(20)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button(this.busy === 'push' ? '同步中' : (this.push ? '关闭' : '开启'))
          .backgroundColor(this.push ? $r('app.color.tint') : $r('app.color.accent'))
          .fontColor(this.push ? $r('app.color.link') : Color.White).fontSize(14).height(40)
          .enabled(!this.busy).onClick(() => this.togglePush())
      }.width('100%')
    }.padding(16).width('100%').borderRadius(20).backgroundColor($r('app.color.panel'))
  }

  @Builder
  private aboutApp() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Image($r('app.media.logo')).width(44).height(44).borderRadius(12)
        Column({ space: 4 }) {
          Text('Aimo').fontWeight(FontWeight.Bold).fontSize(18).fontColor($r('app.color.ink'))
          Text(this.version).fontSize(13).fontColor($r('app.color.muted'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button(this.busy === 'update' ? '检查中' : '检查更新')
          .backgroundColor($r('app.color.tint')).fontColor($r('app.color.link')).fontSize(14)
          .height(40).enabled(!this.busy).onClick(() => this.checkUpdate())
      }.width('100%')
      Divider().color($r('app.color.line'))
      Text('应用标识  ' + this.bundle + '\n开发者  ximing')
        .fontColor($r('app.color.muted')).fontSize(14).lineHeight(24).width('100%')
        .copyOption(CopyOptions.LocalDevice)
      Row({ space: 20 }) {
        Text('GitHub 项目').fontColor($r('app.color.link')).fontSize(15).height(40)
          .onClick(() => this.open('https://github.com/ximing/aimo/tree/master/apps/harmony'))
        Text('版本记录').fontColor($r('app.color.link')).fontSize(15).height(40)
          .onClick(() => this.open('https://github.com/ximing/aimo/commits/master/apps/harmony'))
      }.width('100%')
    }.padding(16).width('100%').borderRadius(20).backgroundColor($r('app.color.panel'))
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        Image($r('app.media.ic_back')).width(44).height(44).padding(10)
          .accessibilityText('返回').onClick(() => this.back())
        Text(this.about ? '关于 Aimo' : '设置').fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      }.height(58).padding({ left: 6 }).width('100%')
      if (this.about) {
        Scroll() {
          Column() {
            this.aboutApp()
          }.width('100%').constraintSize({ maxWidth: 640 }).padding(16)
        }.layoutWeight(1).width('100%').align(Alignment.Top)
      } else {
        Scroll() {
          Column() {
            this.identity()
            this.section('外观与通知')
            this.preferences()
            Row({ space: 12 }) {
              Image($r('app.media.logo')).width(36).height(36).borderRadius(10)
              Text('关于 Aimo').fontColor($r('app.color.ink')).fontSize(16).layoutWeight(1)
              Text(this.version).fontColor($r('app.color.muted')).fontSize(13)
              Text('›').fontColor($r('app.color.muted')).fontSize(22)
            }.width('100%').padding(16).margin({ top: 16 }).borderRadius(20)
              .backgroundColor($r('app.color.panel')).onClick(() => { this.about = true })
            Button('退出登录', { type: ButtonType.Normal })
              .fontSize(16).height(48).width('100%').margin({ top: 24 }).borderRadius(16)
              .backgroundColor($r('app.color.panel')).fontColor($r('app.color.danger'))
              .enabled(!this.busy).onClick(() => this.logout())
          }.width('100%').constraintSize({ maxWidth: 640 })
            .padding({ left: 16, right: 16, top: 6, bottom: 36 })
        }.layoutWeight(1).width('100%').align(Alignment.Top)
      }
    }.height('100%').width('100%').backgroundColor($r('app.color.paper'))
  }
}
