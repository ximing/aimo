import { common } from '@kit.AbilityKit'
import { api } from '../core/Api'
import { audioPlayer } from '../core/AudioPlayer'
import { memCache } from '../core/Cache'
import { offline } from '../core/Offline'
import { clearWidgets } from '../widget/WidgetSync'
import { discardImports } from '../incoming/Inbox'
import { User } from '../core/Models'
import { errorText } from '../core/Protocol'
import { expirePush, removePush, syncPush } from '../account/Push'
import { Auth } from './Auth'
import { Workspace, WorkspaceController } from './Workspace'
import { EmptyState } from '../design/UiKit'
import { ARadius } from '../design/Tokens'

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
    try {
      const ui = this.getUIContext()
      ui.setImageCacheCount(100)
      ui.setImageRawDataCacheSize(32 * 1024 * 1024)
    } catch (_) {}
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
        if (generation !== this.generation) return
        const cached = api.restoredUser()
        if (cached) {
          await this.enter(cached, true)
          if (generation !== this.generation) return
          syncPush(cached.uid).catch(() => {})
          this.refreshProfile(generation, cached.uid)
        } else {
          const profile = await api.get<User>('/user/info')
          if (!profile?.uid) throw new Error('账户信息不完整')
          if (generation === this.generation) await this.enter(profile)
        }
      } else if (generation === this.generation) {
        await clearWidgets(this.context())
      }
    } catch (err) {
      if (generation !== this.generation) return
      const previous = api.restoredUser()
      if (previous) {
        await this.enter(previous, true)
      } else {
        this.failure = errorText(err as Error)
      }
    } finally {
      if (generation === this.generation) this.loading = false
    }
  }

  private async refreshProfile(generation: number, uid: string): Promise<void> {
    try {
      const profile = await api.get<User>('/user/info')
      if (generation !== this.generation || !profile?.uid || profile.uid !== uid) return
      this.user = profile
      api.bindProfile(profile).catch(() => {})
    } catch (_) {
      // Transient errors keep the cached offline session active; 401 triggers api's expired callback.
    }
  }

  private async enter(user: User, disconnected: boolean = false): Promise<void> {
    const generation = this.generation
    memCache.setOwner(user.uid)
    // Keep editor/draft recovery unmounted until the journal and account are verified.
    const ready = offline.open(this.context().filesDir, user.uid)
    if (!disconnected) {
      await api.bindProfile(user).catch(() => this.toast('无法保存离线登录信息'))
    }
    await ready
    if (generation !== this.generation) return
    this.user = user
    if (!disconnected) syncPush(user.uid).catch(() => {})
  }

  private async login(user: User): Promise<void> {
    const generation = ++this.generation
    this.loading = true
    await this.enter(user)
    if (generation !== this.generation) return
    this.loading = false
    try {
      const full = await api.get<User>('/user/info')
      if (generation === this.generation && full.uid === user.uid) {
        this.user = full
        api.bindProfile(full).catch(() => {})
      }
    } catch (_) {}
  }

  private async logout(expired: boolean): Promise<void> {
    if (this.clearing) return
    this.clearing = true
    this.generation++
    this.failure = ''
    this.loading = true
    this.user = undefined
    memCache.clear()
    audioPlayer.stop()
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

  @Builder
  private splash() {
    Column() {
      Blank().layoutWeight(2)
      Column({ space: 14 }) {
        Image($r('app.media.logo'))
          .width(72)
          .height(72)
          .borderRadius(ARadius.xl)
          .shadow({ radius: 22, color: $r('app.color.shadow'), offsetY: 6 })
        Column({ space: 4 }) {
          Text('Aimo')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .letterSpacing(1.5)
            .fontColor($r('app.color.ink'))
          Text('捕捉每一个想法')
            .fontSize(13.5)
            .fontColor($r('app.color.muted'))
        }.alignItems(HorizontalAlign.Center)
      }.alignItems(HorizontalAlign.Center)
      Blank().layoutWeight(3)
      Row({ space: 8 }) {
        LoadingProgress().width(18).height(18).color($r('app.color.accent'))
        Text('正在连接…').fontSize(12.5).fontColor($r('app.color.muted'))
      }.margin({ bottom: 44 })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Center)
  }

  build() {
    Stack() {
      if (this.loading) {
        this.splash()
      } else if (this.failure) {
        Column({ space: 12 }) {
          EmptyState({
            glyph: $r('sys.symbol.person'),
            title: '未能恢复登录状态',
            subtitle: this.failure,
            actionLabel: '重试',
            danger: true,
            onAction: () => this.needsClear ? this.logout(false) : this.restore()
          })
          if (!this.needsClear) {
            Button('退出当前账户', { type: ButtonType.Normal })
              .fontSize(14)
              .fontColor($r('app.color.link'))
              .backgroundColor(Color.Transparent)
              .onClick(() => this.logout(false))
          }
        }.width('100%').constraintSize({ maxWidth: 400 }).padding(20)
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
