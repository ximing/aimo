import { common } from '@kit.AbilityKit'
import { api, Unreachable } from '../core/Api'
import { offline } from '../core/Offline'
import { clearWidgets } from '../widget/WidgetSync'
import { discardImports } from '../incoming/Inbox'
import { User } from '../core/Models'
import { errorText } from '../core/Protocol'
import { expirePush, removePush, syncPush } from '../account/Push'
import { Auth } from './Auth'
import { Workspace, WorkspaceController } from './Workspace'

@Entry
@Component
struct Index {
  @State private user?: User = undefined
  @State private loading: boolean = true
  @State private failure: string = ''
  private readonly screen: WorkspaceController = new WorkspaceController()
  private clearing: boolean = false
  private generation: number = 0
  private needsClear: boolean = false

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
    api.init(ctx.cacheDir, () => this.logout(true), ctx.filesDir)
    this.restore()
  }

  onBackPress(): boolean {
    return this.loading || this.screen.back()
  }

  onPageHide(): void { this.screen.hide() }

  onPageShow(): void {
    if (this.user) syncPush(this.user.uid).catch(() => {})
  }

  private toast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message }) } catch (_) {}
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async restore(): Promise<void> {
    const generation = ++this.generation
    this.loading = true
    this.failure = ''
    try {
      if (await api.restore()) {
        const profile = await api.get<User>('/user/info')
        if (!profile?.uid) throw new Error('账户信息不完整')
        if (generation === this.generation) this.enter(profile)
      } else if (generation === this.generation) {
        await clearWidgets(this.context())
      }
    } catch (err) {
      if (generation !== this.generation) return
      const previous = api.restoredUser()
      if (err instanceof Unreachable && previous) {
        this.enter(previous, true)
      } else {
        this.failure = errorText(err as Error)
      }
    } finally {
      if (generation === this.generation) this.loading = false
    }
  }

  private enter(user: User, disconnected: boolean = false): void {
    offline.open(this.context().filesDir, user.uid)
    this.user = user
    if (disconnected) return
    api.bindProfile(user).catch(() => this.toast('无法保存离线登录信息'))
    syncPush(user.uid).catch(() => {})
  }

  private async login(user: User): Promise<void> {
    const generation = ++this.generation
    this.enter(user)
    try {
      const full = await api.get<User>('/user/info')
      if (generation === this.generation && full.uid === user.uid) this.user = full
    } catch (_) {}
  }

  private async logout(expired: boolean): Promise<void> {
    if (this.clearing) return
    this.clearing = true
    this.generation++
    this.failure = ''
    this.loading = true
    this.user = undefined
    offline.close()
    discardImports()
    AppStorage.setOrCreate('openFromPush', '')
    try {
      api.blockRestore()
      await clearWidgets(this.context())
      if (expired) {
        expirePush()
        this.toast('登录已过期，请重新登录')
      } else {
        try {
          await removePush()
        } catch (err) {
          this.toast(errorText(err as Error))
        }
      }
      await api.clear()
      this.needsClear = false
    } catch (err) {
      this.needsClear = true
      this.failure = errorText(err as Error)
    } finally {
      this.loading = false
      this.clearing = false
    }
  }

  build() {
    Stack() {
      if (this.loading) {
        LoadingProgress().width(38).height(38).color($r('app.color.accent'))
      } else if (this.failure) {
        Column({ space: 16 }) {
          Text(this.failure).fontColor($r('app.color.ink')).fontSize(15)
          Button('重试').backgroundColor($r('app.color.accent'))
            .onClick(() => this.needsClear ? this.logout(false) : this.restore())
          if (!this.needsClear) {
            Button('退出当前账户').fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
              .onClick(() => this.logout(false))
          }
        }.padding(24)
      } else if (this.user) {
        Workspace({
          user: this.user, controller: this.screen, onLogout: () => this.logout(false),
          onProfile: (profile: User) => { this.user = profile }
        })
      } else {
        Auth({ onSignIn: (user: User) => this.login(user) })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.paper'))
  }
}
