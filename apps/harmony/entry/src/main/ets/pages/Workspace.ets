import { common } from '@kit.AbilityKit'
import { refreshWidgets } from '../widget/WidgetSync'
import { DraftFile } from '../editor/EditorData'
import { latestDraft } from '../editor/DraftStore'
import { peekImport, finishImport, claimFiles, Incoming } from '../incoming/Inbox'
import { offline } from '../core/Offline'
import { pasteboard } from '@kit.BasicServicesKit'
import { api } from '../core/Api'
import { User, Memo, Attachment, MemoFilter, Category } from '../core/Models'
import { Crease, Panes, panes } from '../core/Layout'
import { validMemoId, errorText } from '../core/Protocol'
import { readPreference, writePreference } from '../account/Preferences'
import { Activity } from '../discover/Highlights'
import { Discover } from '../discover/Discover'
import { Settings, SettingsController } from '../account/Settings'
import { Editor, EditorController } from '../editor/Editor'
import { Detail } from './Detail'
import { Timeline } from './Timeline'
import { Viewer, ViewerController } from './Viewer'

interface CategoryResult {
  categories: Category[]
}

interface MoveRequest {
  content: string
  categoryId: string | null
}

export class WorkspaceController {
  back: () => boolean = () => false
  hide: () => void = () => {}
}

@Component
export struct Workspace {
  @Prop user: User
  controller: WorkspaceController = new WorkspaceController()
  onProfile: (value: User) => void = () => {}
  onLogout: () => void = () => {}
  @StorageProp('folds') @Watch('measure') private folds: Crease[] = []
  @StorageLink('openFromPush') @Watch('consumePush') private pending: string = ''
  @StorageProp('incomingCount') @Watch('consumePush') private incomingCount: number = 0
  @StorageProp('workspaceActive') @Watch('refreshCards') private foreground: number = 0
  @State private draft?: string = undefined
  @State private layout: Panes = new Panes()
  @State private route: string = ''
  @State private history: string[] = []
  @State private filter: MemoFilter = new MemoFilter()
  @State private categories: Category[] = []
  @State private revision: number = 0
  @State private editing: string = ''
  @State private busy: boolean = false
  @State private moving?: Memo = undefined
  @State private media: Attachment[] = []
  private mediaIndex: number = 0
  private areaWidth: number = 0
  private areaHeight: number = 0
  private recoverId: string = ''
  private initialShareText: string = ''
  private initialShareFiles: DraftFile[] = []
  private original?: Memo
  private quote?: Memo
  private readonly editor: EditorController = new EditorController()
  private readonly settings: SettingsController = new SettingsController()
  private readonly viewer: ViewerController = new ViewerController()
  private active: boolean = true

  aboutToAppear(): void {
    this.controller.back = () => this.back()
    this.controller.hide = () => this.editor.background()
    try {
      const saved = JSON.parse(readPreference('filter.' + this.user.uid)) as MemoFilter
      if (saved && Array.isArray(saved.tagNames) && Array.isArray(saved.tagIds)) this.filter = saved
    } catch (_) {}
    this.refreshCards()
    this.findDraft()
    this.loadCategories()
    this.consumePush()
  }

  aboutToDisappear(): void {
    this.active = false
    this.controller.back = () => false
    this.controller.hide = () => {}
  }

  private refreshCards(): void {
    if (this.active) refreshWidgets(this.getUIContext().getHostContext() as common.UIAbilityContext, this.user.uid)
  }

  private findDraft(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.draft = latestDraft(context.filesDir, this.user.uid)
  }

  private resumeDraft(): void {
    if (this.draft === undefined || this.editing || this.busy) return
    if (this.draft) this.edit(this.draft, true)
    else this.create('text')
  }

  private edit(id: string, resume: boolean = false): void {
    this.run(async () => {
      try {
        this.original = await offline.readForEdit(id)
      } catch (err) {
        if (!resume || !this.active || !validMemoId(id)) throw err as Error
        // A deleted or evicted original must not leave a local draft stranded.
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: '暂时无法打开原笔记',
          message: '可将本机草稿恢复为一条新的私密笔记。原笔记不会被修改。',
          buttons: [
            { text: '稍后再试', color: $r('app.color.muted') },
            { text: '恢复为新笔记', color: $r('app.color.link') }
          ]
        })
        if (!this.active || choice.index !== 1) return
        this.original = undefined
        this.recoverId = id
      }
      if (this.active) this.create('text')
    })
  }

  private measure(): void {
    this.layout = panes(this.areaWidth, this.areaHeight, this.folds)
  }

  private toast(message: string): void {
    if (!this.active) return
    try { this.getUIContext().getPromptAction().showToast({ message: message }) } catch (_) {}
  }

  private async loadCategories(): Promise<void> {
    try {
      this.categories = (await api.get<CategoryResult>('/categories')).categories
    } catch (_) {}
  }

  private selected(): string {
    return this.history[this.history.length - 1] || ''
  }

  private open(id: string, follow: boolean = false): void {
    if (!validMemoId(id) || id === this.selected() || this.editing) return
    this.history = follow ? this.history.concat([id]) : [id]
  }

  private show(route: string): void {
    if (this.editing || this.busy) return
    if (route === 'reset') {
      this.apply(new MemoFilter())
      return
    }
    this.history = []
    this.route = route
  }

  private blocked(): boolean {
    return !this.active || this.busy || this.media.length > 0 || !!this.moving || this.route === 'settings'
  }

  private shortcut(action: string): void {
    if (this.blocked()) return
    if (action === 'save') {
      if (this.editing) this.editor.save()
    } else if (this.editing) {
      this.toast('请先保存或退出当前编辑')
    } else if (action === 'new') {
      this.create('text')
    } else {
      this.show('search')
      setTimeout(() => {
        if (this.active && this.route === 'search' && !this.editing) {
          this.getUIContext().getFocusController().requestFocus('aimo-search')
        }
      }, 50)
    }
  }

  private acceptShare(item: Incoming, append: boolean): void {
    if (item.files.length) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      claimFiles(item, context.filesDir)
    }
    if (!item.text && !item.files.length) {
      this.toast('未能读取分享内容，请重新分享或使用文件选择器')
      finishImport(item, false)
      return
    }
    if (append) {
      if (!this.editor.appendShare(item.text, item.files)) {
        this.toast('请结束当前操作后再添加')
        return
      }
    } else {
      this.initialShareText = item.text
      this.initialShareFiles = item.files
      this.create('text')
    }
    if (item.skipped) this.toast('部分附件无法读取，请重新选择')
    finishImport(item, true)
  }

  private consumePush(): void {
    if (this.blocked() || this.editing) return
    const item = peekImport()
    if (item) {
      this.acceptShare(item, false)
      return
    }
    if (!this.pending) return
    const target = this.pending
    this.pending = ''
    if (target === '@home') this.show('')
    else if (target === '@compose') this.create('text')
    else if (target === '@insights') this.show('insights')
    else if (target === '@review') this.show('reviews')
    else this.open(target)
  }

  private back(): boolean {
    if (this.busy) return true
    if (this.media.length) this.viewer.back()
    else if (this.moving) this.moving = undefined
    else if (this.editing) this.editor.back()
    else if (this.history.length) this.history = this.history.slice(0, -1)
    else if (this.route === 'settings') this.settings.back()
    else if (this.route) this.route = ''
    else return false
    this.consumePush()
    return true
  }

  private apply(filter: MemoFilter): void {
    this.filter = filter
    this.route = ''
    this.history = []
    this.revision++
    this.loadCategories()
    writePreference('filter.' + this.user.uid, JSON.stringify(filter)).catch(() => this.toast('筛选只在本次登录生效'))
  }

  private create(mode: string): void {
    if (!this.editing) this.editing = mode
  }

  private closeEditor(saved?: Memo): void {
    this.editing = ''
    this.original = undefined
    this.quote = undefined
    this.recoverId = ''
    this.initialShareText = ''
    this.initialShareFiles = []
    this.findDraft()
    if (saved) {
      this.revision++
      if (saved.pending) {
        this.history = []
        this.route = ''
      } else if (saved.memoId !== this.selected()) this.open(saved.memoId, !!this.selected())
      this.loadCategories()
    }
    // Allow ArkUI to remove the closed editor before mounting the next share.
    setTimeout(() => this.consumePush(), 50)
  }

  private view(files: Attachment[], index: number): void {
    if (!files[index]) return
    this.mediaIndex = index
    this.media = files
  }

  private async run(operation: () => Promise<void>): Promise<void> {
    if (this.busy) return
    this.busy = true
    try {
      await operation()
    } catch (err) {
      this.toast(errorText(err as Error))
    } finally {
      this.busy = false
      this.consumePush()
    }
  }

  private action(name: string, item: Memo): void {
    if (name === 'copy') {
      pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, item.content))
        .then(() => this.toast('已复制正文')).catch(() => this.toast('复制失败'))
    } else if (name === 'delete') {
      this.getUIContext().showAlertDialog({
        title: '删除这条笔记？', message: item.content.slice(0, 72),
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '删除', fontColor: $r('app.color.danger'), action: () => {
          this.run(async () => {
            await api.delete<Object>('/memos/' + encodeURIComponent(item.memoId))
            offline.forget(item.memoId)
            this.history = this.history.filter((id: string) => id !== item.memoId)
            this.revision++
            this.toast('笔记已删除')
          })
        } }
      })
    } else if (name === 'category') {
      this.moving = item
      this.loadCategories()
    } else if (name === 'quote') {
      this.quote = item
      this.create('text')
    } else if (name === 'edit') {
      this.edit(item.memoId)
    }
  }

  private move(categoryId: string | null): void {
    const item = this.moving
    if (!item) return
    this.run(async () => {
      // The controller requires content on PUT. Refetch first so a stale card cannot overwrite the latest body.
      const path = '/memos/' + encodeURIComponent(item.memoId)
      const current = await api.get<Memo>(path)
      const request: MoveRequest = { content: current.content, categoryId: categoryId }
      await api.put<Object>(path, request)
      offline.forget(item.memoId)
      this.revision++
      this.moving = undefined
      this.toast('分类已更新')
    })
  }

  @Builder
  categoryPicker() {
    Stack() {
      Column({ space: 8 }) {
        Text('修改分类').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).padding(10)
        List() {
          ListItem() {
            Button('无分类').width('100%').backgroundColor(Color.Transparent).fontColor($r('app.color.ink'))
              .onClick(() => this.move(null))
          }
          ForEach(this.categories, (category: Category) => {
            ListItem() {
              Button(category.name).width('100%').fontColor($r('app.color.ink'))
                .backgroundColor(category.categoryId === this.moving?.categoryId ? $r('app.color.tint') : Color.Transparent)
                .onClick(() => this.move(category.categoryId))
            }
          }, (category: Category) => category.categoryId)
        }.width('100%').layoutWeight(1)
        Button('取消').backgroundColor($r('app.color.tint')).fontColor($r('app.color.link'))
          .onClick(() => this.back())
      }.width('86%').height('72%').constraintSize({ maxWidth: 400, maxHeight: 510 }).padding(16)
      .borderRadius(24).backgroundColor($r('app.color.panel'))
    }.width('100%').height('100%').backgroundColor('#66000000')
  }

  @Builder
  navItem(mode: string, label: string, icon: Resource) {
    Row({ space: 12 }) {
      Image(icon).width(22).height(22)
      Text(label).fontSize(15).fontWeight(this.route === mode ? FontWeight.Bold : FontWeight.Regular)
        .fontColor($r('app.color.ink'))
    }.width('100%').height(46).padding({ left: 15 }).borderRadius(12)
    .backgroundColor(this.route === mode ? $r('app.color.tint') : Color.Transparent)
    .onClick(() => this.show(mode))
  }

  @Builder
  sidebar() {
    Scroll() {
      Column({ space: 6 }) {
        Row({ space: 10 }) {
          Image($r('app.media.logo')).width(36).height(36).borderRadius(11)
          Text('Aimo').fontSize(23).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        }.width('100%').padding({ left: 13, top: 12, bottom: 24 })
        this.navItem('', '笔记列表', $r('app.media.ic_book'))
        this.navItem('search', '搜索', $r('app.media.ic_search'))
        this.navItem('reviews', '复习卡片', $r('app.media.ic_review'))
        this.navItem('insights', '记录与回顾', $r('app.media.ic_chart'))
        this.navItem('settings', '账户与设置', $r('app.media.ic_person'))
        Text('Ctrl + N    新建\nCtrl + F    搜索\nCtrl + S    保存')
          .fontSize(13).fontColor($r('app.color.muted')).lineHeight(26).width('100%').padding(15)
      }.width('100%').padding(12)
    }.width(this.layout.rail).height('100%').align(Alignment.Top).backgroundColor($r('app.color.panel'))
      .visibility(this.layout.rail ? Visibility.Visible : Visibility.None).enabled(!this.editing)
  }

  @Builder
  master() {
    Column() {
      if (this.draft !== undefined && !this.editing && !this.route) {
        Button('继续上次未保存的草稿').fontSize(14).fontColor($r('app.color.link'))
          .backgroundColor($r('app.color.tint')).height(38).width('92%').margin({ top: 8 })
          .onClick(() => this.resumeDraft())
      }
      Timeline({
        onSynced: () => {
          this.revision++
          this.refreshCards()
        },
        onRefreshed: () => this.refreshCards(),
        selected: this.selected(), categories: this.categories, filter: this.filter, revision: this.revision,
        rail: this.layout.rail > 0, onOpen: (id: string) => this.open(id), onRoute: (mode: string) => this.show(mode),
        onCreate: (mode: string) => this.create(mode), onAction: (name: string, item: Memo) => this.action(name, item),
        onMedia: (files: Attachment[], index: number) => this.view(files, index)
      }).layoutWeight(1).visibility(this.route ? Visibility.None : Visibility.Visible)
      if (this.route && this.route !== 'settings') {
        ForEach([this.route], (value: string) => {
          Discover({
            mode: value, uid: this.user.uid, categories: this.categories, initialFilter: this.filter,
            onApply: (filter: MemoFilter) => this.apply(filter), onOpen: (id: string) => this.open(id),
            onBack: () => this.show('')
          })
        }, (value: string) => value)
      }
    }.width(this.layout.split && !this.layout.stacked ? this.layout.list : '100%')
    .height(this.layout.stacked ? this.layout.list : '100%')
    .visibility(this.layout.split || (!this.editing && !this.selected()) ? Visibility.Visible : Visibility.None)
    .enabled(!this.editing)
  }

  @Builder
  overview() {
    Scroll() {
      Column({ space: 14 }) {
        Row() {
          Text('记录与回顾').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Blank()
          Button('复习卡片').fontSize(14).fontColor($r('app.color.link')).backgroundColor($r('app.color.tint'))
            .onClick(() => this.show('reviews'))
        }.width('100%')
        Activity()
        Row({ space: 8 }) {
          Image($r('app.media.ic_book')).width(22).height(22)
          Text('选择一条笔记阅读，或记录新想法').fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
        }.width('100%').margin({ top: 10 })
        Button('写笔记').backgroundColor($r('app.color.accent')).onClick(() => this.create('text'))
      }.width('100%').constraintSize({ maxWidth: 544 }).padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%')
  }

  @Builder
  content() {
    Stack() {
      if (this.editing) {
        Column() {
          if (this.incomingCount > 0) {
            Row({ space: 6 }) {
              Text('收到分享').fontSize(14).fontColor($r('app.color.ink')).layoutWeight(1)
              Button('忽略').fontSize(14).fontColor($r('app.color.muted')).backgroundColor(Color.Transparent)
                .onClick(() => {
                  const item = peekImport()
                  if (item) finishImport(item, false)
                })
              Button('加入当前笔记').fontSize(14).backgroundColor($r('app.color.accent'))
                .onClick(() => {
                  const item = peekImport()
                  if (item) this.acceptShare(item, true)
                })
            }.width('100%').padding(8).backgroundColor($r('app.color.tint'))
          }
          Editor({
            uid: this.user.uid, recoverId: this.recoverId, initialShareText: this.initialShareText, initialShareFiles: this.initialShareFiles,
            controller: this.editor, mode: this.editing, memo: this.original, quote: this.quote,
            onSaved: (memo: Memo) => this.closeEditor(memo), onCancel: () => this.closeEditor()
          }).layoutWeight(1)
        }.width('100%').height('100%')
      } else if (this.selected()) {
        ForEach([this.selected()], (id: string) => {
          Detail({
            memoId: id, categories: this.categories, onOpen: (id: string) => this.open(id, true), onBack: () => this.back(),
            onAction: (name: string, item: Memo) => this.action(name, item),
            onMedia: (files: Attachment[], index: number) => this.view(files, index)
          })
        }, (id: string) => id + ':' + this.revision)
      } else if (this.layout.split && !this.route) {
        this.overview()
      } else if (this.layout.split) {
        Column({ space: 16 }) {
          Image($r('app.media.ic_book')).height(48).width(48)
          Text('选择一条笔记阅读').fontSize(19).fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
          Button('写笔记').fontSize(15).height(42).margin({ top: 6 }).backgroundColor($r('app.color.accent'))
            .onClick(() => this.create('text'))
        }
      }
    }.layoutWeight(1).align(Alignment.Center).backgroundColor($r('app.color.panel'))
    .keyboardShortcut('s', [ModifierKey.CTRL], () => this.shortcut('save'))
    .visibility(this.layout.split || this.editing || this.selected() ? Visibility.Visible : Visibility.None)
  }

  build() {
    Stack() {
      // Stable children across folds. Resizing changes constraints, never the editor's identity.
      Flex({ direction: this.layout.stacked ? FlexDirection.Column : FlexDirection.Row, alignItems: ItemAlign.Stretch }) {
        this.sidebar()
        this.master()
        Blank().width(this.layout.stacked ? '100%' : this.layout.gap).height(this.layout.stacked ? this.layout.gap : '100%')
          .flexGrow(0).flexShrink(0).backgroundColor($r('app.color.line'))
        this.content()
      }.height('100%').width('100%')
      .visibility(this.route === 'settings' || this.media.length ? Visibility.None : Visibility.Visible)
      .enabled(!this.moving && !this.busy)
      .keyboardShortcut('f', [ModifierKey.CTRL], () => this.shortcut('search'))
      if (this.route === 'settings') {
        Settings({
          user: this.user, controller: this.settings, onUpdated: this.onProfile, onLogout: this.onLogout,
          onBack: () => {
            this.route = ''
            this.consumePush()
          }
        }).constraintSize({ maxWidth: 680 })
      }
      if (this.moving) {
        this.categoryPicker()
      }
      if (this.media.length) {
        Viewer({
          files: this.media, initial: this.mediaIndex, controller: this.viewer,
          onClose: () => {
            this.media = []
            this.consumePush()
          }
        })
      }
      if (this.busy) {
        Stack() {
          LoadingProgress().width(36).height(36).color($r('app.color.accent'))
        }.width('100%').height('100%').backgroundColor('#32000000')
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.paper'))
    .keyboardShortcut('n', [ModifierKey.CTRL], () => this.shortcut('new'))
    .onAreaChange((oldArea: Area, area: Area) => {
      this.areaWidth = Number(area.width)
      this.areaHeight = Number(area.height)
      this.measure()
    })
  }
}
