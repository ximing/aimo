import { common } from '@kit.AbilityKit'
import { cancelSignIn, openSignIn, pendingVerifier } from '../core/UnifiedLogin'
import { browserCode } from '../core/LoginAttempt'
import { discardImports } from '../incoming/Inbox'
import { api } from '../core/Api'
import { User } from '../core/Models'
import { errorText } from '../core/Protocol'
import { ARadius, ASize } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

interface MobileProof { code: string; verifier: string }
interface Credentials {
  email: string
  password: string
  nickname?: string
}
interface Session {
  token: string
  user: User
}

@Component
export struct Auth {
  @StorageProp('incomingCount') private incomingCount: number = 0
  onSignIn: (user: User) => void = () => {}
  @State private signup: boolean = false
  @State private email: string = ''
  @State private password: string = ''
  @State private confirm: string = ''
  @State private name: string = ''
  @State private busy: boolean = false
  @State private busyMode: string = ''
  @State private error: string = ''
  @State private notice: string = ''

  private switchForm(): void {
    this.signup = !this.signup
    this.password = ''
    this.confirm = ''
    this.error = ''
    this.notice = ''
  }

  @StorageLink('oidc.return') @Watch('receiveSignIn') callback: string = ''
  @State private pending: boolean = false
  @State private pin: string = ''

  aboutToAppear(): void {
    try {
      this.pending = !!pendingVerifier()
      this.receiveSignIn()
    } catch (err) { this.error = (err as Error).message }
  }

  private resetSignIn(): void {
    if (this.busy) return
    try { cancelSignIn() } catch (err) { this.error = (err as Error).message; return }
    this.pin = ''
    this.pending = false
    this.error = ''
  }

  private enterPin(value: string): void {
    if (this.busy || !this.pending) return
    this.pin = value.replace(/[^0-9]/g, '')
    if (this.pin.length === 8) this.unified(this.pin)
  }

  private receiveSignIn(): void {
    if (!this.callback || this.busy) return
    const code = browserCode(this.callback)
    this.callback = ''
    if (!this.pending) return
    if (!code) {
      this.resetSignIn()
      this.error = '统一登录未完成，请重试'
      return
    }
    this.pin = code
    this.unified(code)
  }

  private focusField(id: string): void {
    try { this.getUIContext().getFocusController().requestFocus(id) } catch (_) {}
  }

  private async unified(code: string): Promise<void> {
    if (this.busy || this.signup) return
    this.busy = true
    this.busyMode = 'unified'
    this.error = ''
    this.password = ''
    try {
      if (!code) {
        await openSignIn(this.getUIContext().getHostContext() as common.UIAbilityContext)
        this.pending = true
      } else {
        const verifier = pendingVerifier()
        if (!verifier) {
          this.pending = false
          this.error = '登录请求已过期，请重新登录'
          return
        }
        const body: MobileProof = { code: code, verifier: verifier }
        const session = await api.post<Session>('/auth/oidc/mobile-exchange', body)
        if (!session?.user?.uid || !session.token) throw new Error('账户信息不完整')
        await api.signIn(session.token)
        this.onSignIn(session.user)
        try { cancelSignIn() } catch { /* The server has already consumed this code. */ }
        this.pending = false
        this.pin = ''
      }
    } catch (err) {
      this.error = code ? '登录码无效、已过期或连接失败，请重新登录' : (err as Error).message
    } finally {
      this.busy = false
      this.busyMode = ''
      this.receiveSignIn()
    }
  }

  private async submit(): Promise<void> {
    if (this.busy) return
    this.error = ''
    this.notice = ''
    if (!this.email.trim() || !this.password.trim()) {
      this.error = '请输入邮箱和密码'
      return
    }
    if (this.signup && (this.password !== this.confirm || this.password.trim().length < 6)) {
      this.error = this.password !== this.confirm ? '两次输入的密码不一致' : '密码至少需要 6 位'
      return
    }
    this.busy = true
    this.busyMode = 'email'
    try {
      const body: Credentials = { email: this.email.trim(), password: this.password }
      if (this.signup) {
        if (this.name.trim()) body.nickname = this.name.trim()
        await api.post<Object>('/auth/register', body)
        this.switchForm()
        this.notice = '注册成功，请登录'
      } else {
        const session = await api.post<Session>('/auth/login', body)
        if (!session?.user?.uid) throw new Error('账户信息不完整，请重试')
        await api.signIn(session.token)
        this.password = ''
        this.onSignIn(session.user)
      }
    } catch (err) {
      this.error = errorText(err as Error)
    } finally {
      this.busy = false
      this.busyMode = ''
    }
  }

  build() {
    Scroll() {
      Column() {
        Column({ space: 14 }) {
          Column({ space: 10 }) {
            Image($r('app.media.logo'))
              .width(64)
              .height(64)
              .borderRadius(18)
              .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 5 })
            Text('Aimo')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .letterSpacing(0.8)
              .fontColor($r('app.color.ink'))
            Text(this.signup ? '创建你的卡片笔记账户' : '捕捉每一个想法')
              .fontSize(14)
              .fontColor($r('app.color.muted'))
          }
          .alignItems(HorizontalAlign.Center)
          .margin({ bottom: 16 })

          if (this.incomingCount > 0) {
            Row({ space: 10 }) {
              Text('登录后可编辑收到的分享内容')
                .fontSize(13)
                .fontColor($r('app.color.link'))
                .layoutWeight(1)
              Button('取消', { type: ButtonType.Capsule })
                .fontSize(12.5)
                .height(28)
                .padding({ left: 10, right: 10 })
                .fontColor($r('app.color.link'))
                .backgroundColor($r('app.color.panel'))
                .onClick(() => discardImports())
            }
            .width('100%')
            .padding({ left: 14, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.tint'))
            .borderRadius(ARadius.md)
          }

          if (this.pending) {
            Column({ space: 14 }) {
              Text('输入 8 位登录码')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink'))
              Text('完成浏览器登录后请返回 Aimo。如未自动跳转，请在 90 秒内输入页面显示的登录码。')
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.muted'))
                .textAlign(TextAlign.Center)
              TextInput({ text: this.pin, placeholder: '8 位数字登录码' })
                .type(InputType.Number)
                .maxLength(8)
                .height(ASize.field)
                .fontSize(18)
                .textAlign(TextAlign.Center)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.muted'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(ARadius.md)
                .enabled(!this.busy)
                .onChange((value: string) => this.enterPin(value))
              if (this.error) {
                Text(this.error)
                  .fontColor($r('app.color.danger'))
                  .fontSize(13)
                  .width('100%')
                  .textAlign(TextAlign.Center)
              }
              Button({ type: ButtonType.Normal }) {
                Row({ space: 6 }) {
                  if (this.busy) {
                    LoadingProgress().width(16).height(16).color(Color.White)
                  }
                  Text(this.busy ? '验证中…' : '完成登录')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color.White)
                }
              }
              .width('100%')
              .height(44)
              .borderRadius(ARadius.md)
              .backgroundColor($r('app.color.accent'))
              .enabled(!this.busy && this.pin.length === 8)
              .onClick(() => this.unified(this.pin))

              Button('返回登录页', { type: ButtonType.Normal })
                .fontSize(14)
                .height(38)
                .backgroundColor(Color.Transparent)
                .fontColor($r('app.color.link'))
                .enabled(!this.busy)
                .onClick(() => this.resetSignIn())
            }
            .width('100%')
            .padding(20)
            .backgroundColor($r('app.color.panel'))
            .borderRadius(ARadius.xl)
            .border({ width: 0.8, color: $r('app.color.line') })
            .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 4 })
          } else {
            Column({ space: 12 }) {
              if (!this.signup) {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 8 }) {
                    if (this.busyMode === 'unified') {
                      LoadingProgress().width(16).height(16).color(Color.White)
                    }
                    Text('使用统一账号登录')
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Color.White)
                  }
                }
                .width('100%')
                .height(46)
                .borderRadius(ARadius.md)
                .backgroundColor($r('app.color.accent'))
                .enabled(!this.busy)
                .onClick(() => this.unified(''))

                Row({ space: 10 }) {
                  Row().height(0.8).layoutWeight(1).backgroundColor($r('app.color.line'))
                  Text('或使用邮箱').fontSize(12).fontColor($r('app.color.muted'))
                  Row().height(0.8).layoutWeight(1).backgroundColor($r('app.color.line'))
                }.width('100%').padding({ top: 4, bottom: 4 }).alignItems(VerticalAlign.Center)
              }

              TextInput({ placeholder: '邮箱地址', text: this.email })
                .id('auth-email')
                .type(InputType.Email)
                .height(ASize.field)
                .fontSize(15)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.muted'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(ARadius.md)
                .enterKeyType(EnterKeyType.Next)
                .enabled(!this.busy)
                .onChange((value: string) => this.email = value)
                .onSubmit(() => this.focusField('auth-password'))

              TextInput({ placeholder: '密码', text: this.password })
                .id('auth-password')
                .type(InputType.Password)
                .height(ASize.field)
                .fontSize(15)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.muted'))
                .backgroundColor($r('app.color.surface_muted'))
                .borderRadius(ARadius.md)
                .enterKeyType(this.signup ? EnterKeyType.Next : EnterKeyType.Done)
                .enabled(!this.busy)
                .onChange((value: string) => this.password = value)
                .onSubmit(() => {
                  if (this.signup) this.focusField('auth-confirm')
                  else this.submit()
                })

              if (this.signup) {
                TextInput({ placeholder: '确认密码', text: this.confirm })
                  .id('auth-confirm')
                  .type(InputType.Password)
                  .height(ASize.field)
                  .fontSize(15)
                  .fontColor($r('app.color.ink'))
                  .placeholderColor($r('app.color.muted'))
                  .backgroundColor($r('app.color.surface_muted'))
                  .borderRadius(ARadius.md)
                  .enterKeyType(EnterKeyType.Next)
                  .enabled(!this.busy)
                  .onChange((value: string) => this.confirm = value)
                  .onSubmit(() => this.focusField('auth-name'))

                TextInput({ placeholder: '昵称（可选）', text: this.name })
                  .id('auth-name')
                  .height(ASize.field)
                  .fontSize(15)
                  .fontColor($r('app.color.ink'))
                  .placeholderColor($r('app.color.muted'))
                  .backgroundColor($r('app.color.surface_muted'))
                  .borderRadius(ARadius.md)
                  .enterKeyType(EnterKeyType.Done)
                  .enabled(!this.busy)
                  .onChange((value: string) => this.name = value)
                  .onSubmit(() => this.submit())
              }

              if (this.error || this.notice) {
                Row() {
                  Text(this.error || this.notice)
                    .fontSize(13)
                    .lineHeight(19)
                    .fontColor(this.error ? $r('app.color.danger') : $r('app.color.link'))
                    .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .backgroundColor(this.error ? $r('app.color.danger_bg') : $r('app.color.tint'))
                .borderRadius(ARadius.sm)
              }

              Button({ type: ButtonType.Normal }) {
                Row({ space: 6 }) {
                  if (this.busyMode === 'email') {
                    LoadingProgress().width(16).height(16)
                      .color(this.signup ? Color.White : $r('app.color.link'))
                  }
                  Text(this.busyMode === 'email' ? '请稍候…' : this.signup ? '创建账户' : '邮箱登录')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.signup ? Color.White : $r('app.color.link'))
                }
              }
              .width('100%')
              .height(44)
              .margin({ top: 4 })
              .borderRadius(ARadius.md)
              .backgroundColor(this.signup ? $r('app.color.accent') : $r('app.color.tint'))
              .enabled(!this.busy)
              .onClick(() => this.submit())
            }
            .width('100%')
            .padding(20)
            .backgroundColor($r('app.color.panel'))
            .borderRadius(ARadius.xl)
            .border({ width: 0.8, color: $r('app.color.line') })
            .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 4 })

            Button(this.signup ? '已有账户，返回登录' : '没有账户？创建新账户', { type: ButtonType.Normal })
              .fontSize(14)
              .height(40)
              .margin({ top: 4 })
              .backgroundColor(Color.Transparent)
              .fontColor($r('app.color.link'))
              .enabled(!this.busy)
              .onClick(() => this.switchForm())
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 420 })
        .padding({ top: 44, bottom: 40, left: 20, right: 20 })
      }
      .width('100%')
      .constraintSize({ minHeight: '100%' })
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    }
    .height('100%')
    .width('100%')
    .backgroundColor($r('app.color.paper'))
    .scrollBar(BarState.Off)
    .edgeEffect(AScroll.edge, AScroll.page)
  }
}
