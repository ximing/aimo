import { discardImports } from '../incoming/Inbox'
import { api } from '../core/Api'
import { User } from '../core/Models'
import { errorText } from '../core/Protocol'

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
  @State private error: string = ''
  @State private notice: string = ''

  private switchForm(): void {
    this.signup = !this.signup
    this.password = ''
    this.confirm = ''
    this.error = ''
    this.notice = ''
  }

  private async submit(): Promise<void> {
    if (this.busy) return
    this.error = ''
    this.notice = ''
    if (!this.email.trim() || !this.password) {
      this.error = '请输入邮箱和密码'
      return
    }
    if (this.signup && (this.password !== this.confirm || this.password.length < 6)) {
      this.error = this.password !== this.confirm ? '两次输入的密码不一致' : '密码至少需要 6 位'
      return
    }
    this.busy = true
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
    }
  }

  build() {
    Scroll() {
      Column({ space: 15 }) {
        Image($r('app.media.logo')).width(68).height(68).borderRadius(18).margin({ bottom: 4 })
        Text('Aimo').fontSize(34).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Text(this.signup ? '创建账户' : '登录你的卡片笔记').fontSize(15)
          .fontColor($r('app.color.muted')).margin({ bottom: 20 })
        if (this.incomingCount > 0) {
          Row({ space: 8 }) {
            Text('登录后可编辑分享内容').fontSize(14).fontColor($r('app.color.ink'))
            Button('取消接收').fontSize(14).fontColor($r('app.color.link')).backgroundColor($r('app.color.tint'))
              .onClick(() => discardImports())
          }
        }
        TextInput({ placeholder: '邮箱', text: this.email }).type(InputType.Email)
          .height(52).backgroundColor($r('app.color.panel')).borderRadius(14)
          .onChange((value: string) => this.email = value)
        TextInput({ placeholder: '密码', text: this.password }).type(InputType.Password)
          .height(52).backgroundColor($r('app.color.panel')).borderRadius(14)
          .onChange((value: string) => this.password = value)
          .onSubmit(() => { if (!this.signup) this.submit() })
        if (this.signup) {
          TextInput({ placeholder: '确认密码', text: this.confirm }).type(InputType.Password)
            .height(52).backgroundColor($r('app.color.panel')).borderRadius(14)
            .onChange((value: string) => this.confirm = value)
          TextInput({ placeholder: '昵称（可选）', text: this.name })
            .height(52).backgroundColor($r('app.color.panel')).borderRadius(14)
            .onChange((value: string) => this.name = value)
        }
        if (this.error || this.notice) {
          Text(this.error || this.notice).fontSize(14)
            .fontColor(this.error ? $r('app.color.danger') : $r('app.color.link'))
        }
        Button(this.busy ? '请稍候…' : this.signup ? '注册' : '登录').width('100%').height(50).margin({ top: 6 })
          .fontColor(Color.White).backgroundColor($r('app.color.link')).enabled(!this.busy)
          .onClick(() => this.submit())
        Button(this.signup ? '已有账户，返回登录' : '创建新账户').backgroundColor(Color.Transparent)
          .fontColor($r('app.color.link')).enabled(!this.busy).onClick(() => this.switchForm())
      }.width('100%').constraintSize({ maxWidth: 438 }).padding({ top: 36, bottom: 36, left: 28, right: 28 })
    }.height('100%').width('100%').backgroundColor($r('app.color.paper')).scrollBar(BarState.Off)
  }
}
