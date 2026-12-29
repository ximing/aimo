import { common } from '@kit.AbilityKit'
import { refreshWidgets } from '../widget/WidgetSync'
import { DraftFile } from '../editor/EditorData'
import { latestDraft } from '../editor/DraftStore'
import { peekImport, finishImport, claimFiles, Incoming } from '../incoming/Inbox'
import { offline } from '../core/Offline'
import { memCache } from '../core/Cache'
import { audioPlayer } from '../core/AudioPlayer'
import { pasteboard } from '@kit.BasicServicesKit'
import { api } from '../core/Api'
import { User, Memo, Attachment, MemoFilter, Category } from '../core/Models'
import { Crease, Panes, panes } from '../core/Layout'
import { validMemoId, errorText } from '../core/Protocol'
import { readPreference, writePreference } from '../account/Preferences'
import { Discover, DiscoverController } from '../discover/Discover'
import { FilterOptions } from '../discover/FilterOptions'
import { Settings, SettingsController } from '../account/Settings'
import { Editor, EditorController } from '../editor/Editor'
import { Detail } from './Detail'
import { Timeline, TimelineController } from './Timeline'
import { Viewer, ViewerController } from './Viewer'
import { SidebarContent } from '../components/SidebarDrawer'
import { BusyHud } from '../design/Skeleton'
import { EmptyState, IconBtn } from '../design/UiKit'
import { ARadius, ASize } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

interface CategoryResult {
  categories: Category[]
}

interface MoveRequest {
  expectedUpdatedAt: number
  content: string
  categoryId: string | null
}

interface VisibilityRequest {
  expectedUpdatedAt: number
  content: string
  isPublic: boolean
}

interface MemoUpdateReply {
  memo?: Memo
}

interface CreateCategoryRequest {
  name: string
  color: string
}

interface CreatedCategoryReply {
  category: Category
}

const CATEGORY_COLORS: string[] = [
  '#22c55e', '#3b82f6', '#f59e0b', '#ef4444', '#8b5cf6', '#ec4899', '#14b8a6', '#6366f1'
]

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
  @StorageProp('workspaceActive') @Watch('onForeground') private foreground: number = 0
  @State private draft?: string = undefined
  @State private layout: Panes = new Panes()
  @State private route: string = ''
  @State private history: string[] = []
  @State private filter: MemoFilter = new MemoFilter()
  @State private categories: Category[] = []
  @State private revision: number = 0
  @State private detailRevision: number = 0
  @State private editing: string = ''
  @State private busy: boolean = false
  @State private moving?: Memo = undefined
  @State private newCategoryName: string = ''
  @State private newCategoryColor: string = '#22c55e'
  @State private creatingMoveCategory: boolean = false
  @State private drawerOpen: boolean = false
  @State private filterOpen: boolean = false
  @State private showShortcuts: boolean = false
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
  private readonly timeline: TimelineController = new TimelineController()
  private readonly discover: DiscoverController = new DiscoverController()
  private active: boolean = true

  aboutToAppear(): void {
    this.controller.back = () => this.back()
    this.controller.hide = () => {
      audioPlayer.pause()
      this.editor.background()
    }
    try {
      const saved = JSON.parse(readPreference('filter.' + this.user.uid)) as MemoFilter
      if (saved && Array.isArray(saved.tagNames) && Array.isArray(saved.tagIds)) this.filter = saved
    } catch (_) {}
    this.refreshCards()
    this.findDraft()
    this.syncPending()
    this.loadCategories()
    this.consumePush()
  }

  aboutToDisappear(): void {
    this.active = false
    this.controller.back = () => false
    this.controller.hide = () => {}
  }

  private onForeground(): void {
    this.refreshCards(false)
    this.syncPending()
  }

  private async syncPending(): Promise<void> {
    if (!this.active || !offline.pending().some((entry) => entry.state === 'waiting')) return
    const session = memCache.epoch()
    try {
      const count = await offline.sync()
      if (!this.active || session !== memCache.epoch()) return
      this.timeline.refreshPending()
      if (count) this.synced()
    } catch (_) {
      if (this.active && session === memCache.epoch()) this.timeline.refreshPending()
    }
  }

  private synced(): void {
    memCache.invalidate('activity')
    memCache.invalidate('categories')
    memCache.invalidate('tags')
    memCache.invalidate('reviews.')
    memCache.invalidate('highlights.')
    this.revision++
    this.loadCategories(true)
    this.refreshCards(true)
  }

  private refreshCards(force: boolean = false): void {
    if (this.active) refreshWidgets(this.getUIContext().getHostContext() as common.UIAbilityContext, this.user.uid, force)
  }

  private findDraft(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.draft = latestDraft(context.filesDir, this.user.uid)
  }

  private resumeDraft(): void {
    if (this.draft === undefined || this.editing || this.busy) return
    if (this.draft) this.edit(this.draft, true)
    else this.openEditor('text')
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
      if (this.active) this.openEditor('text')
    })
  }

  private measure(): void {
    this.layout = panes(this.areaWidth, this.areaHeight, this.folds)
    if (this.layout.rail > 0 && this.drawerOpen) this.drawerOpen = false
  }

  private narrowSearch(): boolean {
    const width = this.layout.split && !this.layout.stacked ? this.layout.list : this.areaWidth
    return width > 0 && width < 320
  }

  private toast(message: string): void {
    if (!this.active) return
    try { this.getUIContext().getPromptAction().showToast({ message: message }) } catch (_) {}
  }

  private async loadCategories(force: boolean = false): Promise<void> {
    if (!force) {
      const cached = memCache.get<Category[]>('categories')
      if (cached) {
        this.categories = cached
        return
      }
    }
    try {
      const session = memCache.epoch()
      const categories = (await api.get<CategoryResult>('/categories')).categories
      if (!this.active || session !== memCache.epoch()) return
      memCache.set<Category[]>('categories', categories, 300000)
      if (this.active) this.categories = categories
    } catch (_) {}
  }

  private selected(): string {
    return this.history[this.history.length - 1] || ''
  }

  private open(id: string, follow: boolean = false, clearRoute: boolean = false): void {
    if (!validMemoId(id) || this.editing) return
    if (id === this.selected()) {
      if (clearRoute) this.route = ''
      return
    }
    this.drawerOpen = false
    this.filterOpen = false
    if (clearRoute || (this.route && this.route !== 'search' && this.route !== 'reviews' && this.route !== 'insights')) {
      this.route = ''
    }
    this.history = follow ? this.history.concat([id]) : [id]
  }

  private show(route: string): void {
    if (this.editing || this.busy) return
    this.timeline.closeActions()
    this.drawerOpen = false
    this.filterOpen = false
    if (route === 'reset') {
      this.apply(new MemoFilter())
      return
    }
    if (route === 'filter') {
      this.filterOpen = true
      return
    }
    this.history = []
    this.route = route
  }

  private blocked(): boolean {
    return !this.active || this.busy || this.media.length > 0 || !!this.moving ||
      this.drawerOpen || this.filterOpen || this.showShortcuts || this.route === 'settings'
  }

  private shortcut(action: string): void {
    if (this.blocked()) return
    if (action === 'save') {
      if (this.editing) this.editor.save()
    } else if (this.editing) {
      this.toast('请先保存或退出当前编辑')
    } else if (action === 'new') {
      this.openEditor('text')
    } else {
      const refocus = this.route === 'search'
      this.show('search')
      if (!refocus) return
      setTimeout(() => {
        if (this.blocked() || this.route !== 'search' || this.editing || this.selected()) return
        try {
          this.getUIContext().getFocusController().requestFocus('aimo-search')
        } catch (_) {
          // The search field is disabled while editing filters.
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
      this.openEditor('text')
    }
    if (item.skipped) this.toast('部分附件无法读取，请重新选择')
    finishImport(item, true)
  }

  private consumePush(): void {
    if (!this.active || this.busy || this.media.length > 0 || !!this.moving || this.editing || this.route === 'settings') return
    const item = peekImport()
    if (item) {
      this.drawerOpen = false
      this.filterOpen = false
      this.showShortcuts = false
      this.acceptShare(item, false)
      return
    }
    if (!this.pending) return
    const target = this.pending
    this.pending = ''
    this.drawerOpen = false
    this.filterOpen = false
    this.showShortcuts = false
    if (target === '@home') this.show('')
    else if (target === '@compose') this.openEditor('text')
    else if (target === '@insights') this.show('insights')
    else if (target === '@review') this.show('reviews')
    else this.open(target, false, true)
  }

  private closeCategoryPicker(): void {
    this.moving = undefined
    this.creatingMoveCategory = false
    this.newCategoryName = ''
    this.newCategoryColor = CATEGORY_COLORS[0]
  }

  private back(): boolean {
    if (this.busy) return true
    if (this.media.length) this.viewer.back()
    else if (this.showShortcuts) this.showShortcuts = false
    else if (this.filterOpen) this.filterOpen = false
    else if (this.drawerOpen) this.drawerOpen = false
    else if (this.moving) this.closeCategoryPicker()
    else if (this.editing) this.editor.back()
    else if (this.history.length) this.history = this.history.slice(0, -1)
    else if (this.route === 'settings') this.settings.back()
    else if ((this.route === 'search' || this.route === 'reviews') && this.discover.closeFilter()) return true
    else if (this.route) this.route = ''
    else return this.timeline.closeActions()
    this.consumePush()
    return true
  }

  private apply(filter: MemoFilter): void {
    this.filter = filter
    this.filterOpen = false
    if (this.route === 'filter') this.route = ''
    this.history = []
    this.revision++
    this.loadCategories()
    writePreference('filter.' + this.user.uid, JSON.stringify(filter)).catch(() => this.toast('筛选只在本次登录生效'))
  }

  private openEditor(mode: string): void {
    if (!this.editing) {
      if (mode === 'voice') audioPlayer.pause()
      this.drawerOpen = false
      this.filterOpen = false
      this.editing = mode
    }
  }

  private closeEditor(saved?: Memo): void {
    this.editing = ''
    this.original = undefined
    this.quote = undefined
    this.recoverId = ''
    this.initialShareText = ''
    this.initialShareFiles = []
    this.findDraft()
    if (saved?.pending) {
      this.history = []
      this.route = ''
      this.timeline.refreshPending()
      this.toast('已存本机，待同步')
      this.syncPending()
    } else if (saved) {
      this.synced()
      if (saved.memoId !== this.selected()) this.open(saved.memoId, !!this.selected())
      else this.detailRevision++
      this.discover.patch(saved)
    }
    // Allow ArkUI to remove the closed editor before mounting the next share.
    setTimeout(() => this.consumePush(), 50)
  }

  private view(files: Attachment[], index: number): void {
    if (!files[index]) return
    audioPlayer.pause()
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
            memCache.invalidate('activity')
            memCache.invalidate('reviews.')
            memCache.invalidate('highlights.')
            this.history = this.history.filter((id: string) => id !== item.memoId)
            this.timeline.remove(item.memoId)
            this.discover.remove(item.memoId)
            this.refreshCards(true)
            this.toast('笔记已删除')
          })
        } }
      })
    } else if (name === 'category') {
      this.creatingMoveCategory = false
      this.newCategoryName = ''
      this.newCategoryColor = CATEGORY_COLORS[0]
      this.moving = item
      this.loadCategories()
    } else if (name === 'visibility') {
      this.run(async () => {
        const path = '/memos/' + encodeURIComponent(item.memoId)
        const current = await api.get<Memo>(path)
        const nextPublic = !current.isPublic
        const request: VisibilityRequest = { expectedUpdatedAt: current.updatedAt, content: current.content, isPublic: nextPublic }
        const reply = await api.put<MemoUpdateReply>(path, request)
        const updated: Memo = reply?.memo && reply.memo.memoId ? reply.memo : {
          memoId: current.memoId,
          uid: current.uid,
          content: current.content,
          type: current.type,
          categoryId: current.categoryId,
          isPublic: nextPublic,
          source: current.source,
          attachments: current.attachments,
          relations: current.relations,
          tags: current.tags,
          createdAt: current.createdAt,
          updatedAt: Date.now()
        }
        offline.remember([updated])
        this.timeline.patch(updated)
        this.discover.patch(updated)
        memCache.invalidate('reviews.')
        if (this.selected() === item.memoId) this.detailRevision++
        this.toast(updated.isPublic ? '已设为公开' : '已设为私密')
      })
    } else if (name === 'quote') {
      this.quote = item
      this.openEditor('text')
    } else if (name === 'edit') {
      this.edit(item.memoId)
    }
  }

  private async applyCategoryMove(item: Memo, categoryId: string | null): Promise<void> {
    // The controller requires content on PUT. Refetch first so a stale card cannot overwrite the latest body.
    const path = '/memos/' + encodeURIComponent(item.memoId)
    const current = await api.get<Memo>(path)
    const request: MoveRequest = { expectedUpdatedAt: current.updatedAt, content: current.content, categoryId: categoryId }
    const reply = await api.put<MemoUpdateReply>(path, request)
    const updated: Memo = reply?.memo && reply.memo.memoId ? reply.memo : {
      memoId: current.memoId,
      uid: current.uid,
      content: current.content,
      type: current.type,
      categoryId: categoryId || undefined,
      isPublic: current.isPublic,
      source: current.source,
      attachments: current.attachments,
      relations: current.relations,
      tags: current.tags,
      createdAt: current.createdAt,
      updatedAt: Date.now()
    }
    offline.remember([updated])
    this.timeline.patch(updated)
    this.discover.patch(updated)
    memCache.invalidate('reviews.')
    if (this.selected() === item.memoId) this.detailRevision++
    this.closeCategoryPicker()
  }

  private move(categoryId: string | null): void {
    const item = this.moving
    if (!item) return
    this.run(async () => {
      await this.applyCategoryMove(item, categoryId)
      this.toast('分类已更新')
    })
  }

  private createAndMoveCategory(): void {
    const item = this.moving
    const name = this.newCategoryName.trim()
    if (!item || !name) return
    this.run(async () => {
      const body: CreateCategoryRequest = { name: name, color: this.newCategoryColor }
      const created = (await api.post<CreatedCategoryReply>('/categories', body)).category
      memCache.invalidate('categories')
      if (this.active) {
        this.categories = this.categories.concat([created])
        this.creatingMoveCategory = false
        this.newCategoryName = ''
      }
      await this.applyCategoryMove(item, created.categoryId)
      this.toast('分类已更新')
    })
  }

  private isContentRoute(): boolean {
    return this.route === 'settings' || this.route === 'reviews' || this.route === 'insights'
  }

  @Builder
  categoryRow(label: string, active: boolean, dotColor: ResourceColor, onPick: () => void) {
    Row({ space: 10 }) {
      Row().width(9).height(9).borderRadius(5).backgroundColor(dotColor)
      Text(label)
        .fontSize(15)
        .fontWeight(active ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(active ? $r('app.color.link') : $r('app.color.ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (active) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(15).fontColor([$r('app.color.accent')])
      }
    }
    .width('100%')
    .height(46)
    .padding({ left: 14, right: 14 })
    .borderRadius(ARadius.md)
    .backgroundColor(active ? $r('app.color.tint') : Color.Transparent)
    .stateStyles({
      pressed: {
        .backgroundColor($r('app.color.surface_muted'))
      }
    })
    .onClick(onPick)
  }

  @Builder
  categoryPicker() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .onClick(() => this.back())

      Column({ space: 10 }) {
        Row() {
          Text('选择分类')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          Blank()
          IconBtn({
            glyph: $r('sys.symbol.xmark'),
            label: '关闭',
            tint: $r('app.color.muted'),
            iconSize: 16,
            btnSize: 34,
            tap: () => this.back()
          })
        }.width('100%').padding({ left: 4, right: 0 })

        Divider().color($r('app.color.line'))

        List({ space: 2 }) {
          ListItem() {
            this.categoryRow('无分类', !this.moving?.categoryId, $r('app.color.muted'), () => this.move(null))
          }
          ForEach(this.categories, (category: Category) => {
            ListItem() {
              this.categoryRow(
                category.name,
                category.categoryId === this.moving?.categoryId,
                category.color || $r('app.color.category_fg'),
                () => this.move(category.categoryId)
              )
            }
          }, (category: Category) => category.categoryId)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(AScroll.edge, AScroll.nested)

        Divider().color($r('app.color.line'))

        if (this.creatingMoveCategory) {
          Column({ space: 10 }) {
            TextInput({ text: this.newCategoryName, placeholder: '输入新分类名称' })
              .maxLength(20)
              .height(40)
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .placeholderColor($r('app.color.muted'))
              .backgroundColor($r('app.color.surface_muted'))
              .borderRadius(ARadius.sm + 2)
              .enterKeyType(EnterKeyType.Done)
              .enabled(!this.busy)
              .onChange((value: string) => { this.newCategoryName = value })
              .onSubmit(() => this.createAndMoveCategory())

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(CATEGORY_COLORS, (value: string) => {
                Button(this.newCategoryColor === value ? '✓' : '', { type: ButtonType.Circle })
                  .width(26)
                  .height(26)
                  .fontSize(13)
                  .fontColor(Color.White)
                  .backgroundColor(value)
                  .margin({ right: 8, bottom: 4 })
                  .accessibilityText('分类颜色 ' + value)
                  .enabled(!this.busy)
                  .onClick(() => { this.newCategoryColor = value })
              }, (value: string) => value)
            }

            Row({ space: 8 }) {
              Blank()
              Button('取消', { type: ButtonType.Capsule })
                .fontSize(13)
                .height(32)
                .backgroundColor($r('app.color.surface_muted'))
                .fontColor($r('app.color.ink_secondary'))
                .enabled(!this.busy)
                .onClick(() => {
                  this.creatingMoveCategory = false
                  this.newCategoryName = ''
                })
              Button('创建并移入', { type: ButtonType.Capsule })
                .fontSize(13)
                .height(32)
                .padding({ left: 14, right: 14 })
                .fontColor(Color.White)
                .backgroundColor($r('app.color.accent'))
                .enabled(!this.busy && this.newCategoryName.trim().length > 0)
                .onClick(() => this.createAndMoveCategory())
            }.width('100%')
          }
          .width('100%')
          .padding({ top: 2 })
        } else {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(15).fontColor([$r('app.color.link')])
            Text('新建分类')
              .fontSize(14.5)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.link'))
          }
          .width('100%')
          .height(42)
          .padding({ left: 12, right: 12 })
          .borderRadius(ARadius.md)
          .backgroundColor($r('app.color.tint'))
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .onClick(() => { this.creatingMoveCategory = true })
        }
      }
      .width('86%')
      .height('72%')
      .constraintSize({ maxWidth: 380, maxHeight: 540 })
      .padding(16)
      .borderRadius(ARadius.xl)
      .backgroundColor($r('app.color.panel'))
      .border({ width: 0.8, color: $r('app.color.line') })
      .shadow({ radius: 28, color: $r('app.color.shadow'), offsetY: 10 })
    }.width('100%').height('100%')
  }

  @Builder
  shortcutRow(keys: string, label: string) {
    Row({ space: 12 }) {
      Text(label).fontSize(14.5).fontColor($r('app.color.ink')).layoutWeight(1)
      Text(keys)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_secondary'))
        .padding({ left: 9, right: 9, top: 4, bottom: 4 })
        .backgroundColor($r('app.color.surface_muted'))
        .borderRadius(ARadius.xs)
        .border({ width: 0.6, color: $r('app.color.line') })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  shortcutsSheet() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .onClick(() => { this.showShortcuts = false })

      Column({ space: 6 }) {
        Row() {
          Text('外接键盘快捷键')
            .fontSize(16.5)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          Blank()
          IconBtn({
            glyph: $r('sys.symbol.xmark'),
            label: '关闭',
            tint: $r('app.color.muted'),
            iconSize: 16,
            btnSize: 34,
            tap: () => { this.showShortcuts = false }
          })
        }.width('100%').padding({ bottom: 4 })

        Divider().color($r('app.color.line'))

        this.shortcutRow('Ctrl + N', '新建笔记')
        Divider().color($r('app.color.line'))
        this.shortcutRow('Ctrl + F', '语义搜索')
        Divider().color($r('app.color.line'))
        this.shortcutRow('Ctrl + S', '保存当前编辑')
      }
      .width('86%')
      .constraintSize({ maxWidth: 340 })
      .padding({ left: 18, right: 16, top: 14, bottom: 14 })
      .borderRadius(ARadius.xl)
      .backgroundColor($r('app.color.panel'))
      .border({ width: 0.8, color: $r('app.color.line') })
      .shadow({ radius: 28, color: $r('app.color.shadow'), offsetY: 10 })
    }.width('100%').height('100%')
  }

  @Builder
  drawerOverlay() {
    Stack({ alignContent: Alignment.Start }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200 }))
        .onClick(() => { this.drawerOpen = false })

      Column() {
        SidebarContent({
          user: this.user,
          activeRoute: this.route,
          pinned: false,
          onNavigate: (mode: string) => this.show(mode),
          onLogout: () => {
            this.drawerOpen = false
            this.onLogout()
          }
        })
      }
      .width('82%')
      .height('100%')
      .constraintSize({ maxWidth: 296 })
      .shadow({ radius: 24, color: $r('app.color.shadow'), offsetX: 4 })
      .transition(TransitionEffect.move(TransitionEdge.START).animation({ duration: 220, curve: Curve.EaseOut }))
    }.width('100%').height('100%')
    .gesture(PanGesture({ direction: PanDirection.Left, distance: 16 })
      .onActionEnd((event: GestureEvent) => {
        if (event.offsetX <= -56) this.drawerOpen = false
      }))
  }

  @Builder
  filterDrawerOverlay() {
    Stack({ alignContent: Alignment.End }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .transition(TransitionEffect.OPACITY.animation({ duration: 200 }))
        .onClick(() => { this.filterOpen = false })

      Column() {
        Row({ space: 4 }) {
          Text('筛选与排序')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          IconBtn({
            glyph: $r('sys.symbol.xmark'),
            label: '关闭筛选',
            tint: $r('app.color.ink_secondary'),
            iconSize: 18,
            btnSize: 38,
            tap: () => { this.filterOpen = false }
          })
        }
        .width('100%')
        .height(ASize.header)
        .padding({ left: 16, right: 8 })
        .backgroundColor($r('app.color.panel'))
        .alignItems(VerticalAlign.Center)

        Divider().color($r('app.color.line'))

        FilterOptions({
          initialFilter: this.filter,
          onApply: (filter: MemoFilter) => this.apply(filter)
        }).layoutWeight(1)
      }
      .width('86%')
      .height('100%')
      .constraintSize({ maxWidth: 348 })
      .backgroundColor($r('app.color.paper'))
      .shadow({ radius: 24, color: $r('app.color.shadow'), offsetX: -4 })
      .transition(TransitionEffect.move(TransitionEdge.END).animation({ duration: 220, curve: Curve.EaseOut }))
    }.width('100%').height('100%')
  }

  @Builder
  sidebar() {
    Column() {
      SidebarContent({
        user: this.user,
        activeRoute: this.route,
        pinned: true,
        onNavigate: (mode: string) => this.show(mode),
        onShortcuts: () => { this.showShortcuts = true },
        onLogout: this.onLogout
      })
    }
    .width(this.layout.rail)
    .height('100%')
    .border({ width: { right: 0.8 }, color: $r('app.color.line') })
    .visibility(this.layout.rail ? Visibility.Visible : Visibility.None)
    .enabled(!this.editing)
  }

  @Builder
  master() {
    Column() {
      if (this.draft !== undefined && !this.editing && (!this.route || this.isContentRoute())) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.pencil_line')).fontSize(15).fontColor([$r('app.color.link')])
          Text('继续上次未保存的草稿')
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.link'))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([$r('app.color.link')])
        }
        .padding({ left: 14, right: 12, top: 9, bottom: 9 })
        .margin({ left: 12, right: 12, top: 8, bottom: 2 })
        .backgroundColor($r('app.color.tint'))
        .borderRadius(ARadius.md)
        .onClick(() => this.resumeDraft())
      }
      Timeline({
        uid: this.user.uid,
        onQueued: () => {
          this.timeline.refreshPending()
          this.syncPending()
        },
        controller: this.timeline,
        onSynced: () => this.synced(),
        onRefreshed: () => this.refreshCards(true),
        compact: !this.layout.split,
        narrowSearch: this.narrowSearch(),
        onMenu: () => {
          this.timeline.closeActions()
          this.drawerOpen = true
        },
        onFilter: () => this.show('filter'),
        selected: this.selected(), categories: this.categories, filter: this.filter, revision: this.revision,
        rail: this.layout.rail > 0, onOpen: (id: string) => this.open(id), onRoute: (mode: string) => this.show(mode),
        onCreate: (mode: string) => this.openEditor(mode), onAction: (name: string, item: Memo) => this.action(name, item),
        onMedia: (files: Attachment[], index: number) => this.view(files, index)
      }).layoutWeight(1)
        .visibility(!this.route || this.isContentRoute() ? Visibility.Visible : Visibility.None)

      if (this.route === 'search') {
        ForEach([this.route], (value: string) => {
          Discover({
            rail: this.layout.rail > 0, narrowSearch: this.narrowSearch(),
            mode: value, uid: this.user.uid, categories: this.categories, initialFilter: this.filter,
            controller: this.discover,
            onApply: (filter: MemoFilter) => this.apply(filter), onOpen: (id: string) => this.open(id),
            onAction: (name: string, item: Memo) => this.action(name, item),
            onMedia: (files: Attachment[], index: number) => this.view(files, index),
            onBack: () => this.show('')
          })
        }, (value: string) => value)
      }
    }
    .width(this.layout.split && !this.layout.stacked ? this.layout.list : '100%')
    .height(this.layout.stacked ? this.layout.list : '100%')
    .visibility(this.layout.split || (!this.editing && !this.selected() && !this.isContentRoute()) ? Visibility.Visible : Visibility.None)
    .enabled(!this.editing)
  }

  @Builder
  content() {
    Stack() {
      if (this.editing) {
        Column() {
          if (this.incomingCount > 0) {
            Row({ space: 8 }) {
              Text('收到外部系统分享')
                .fontSize(13.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
              Button('忽略', { type: ButtonType.Capsule })
                .fontSize(12.5)
                .height(30)
                .fontColor($r('app.color.muted'))
                .backgroundColor(Color.Transparent)
                .onClick(() => {
                  const item = peekImport()
                  if (item) finishImport(item, false)
                })
              Button('加入当前笔记', { type: ButtonType.Capsule })
                .fontSize(12.5)
                .height(30)
                .padding({ left: 12, right: 12 })
                .fontColor(Color.White)
                .backgroundColor($r('app.color.accent'))
                .onClick(() => {
                  const item = peekImport()
                  if (item) this.acceptShare(item, true)
                })
            }
            .width('100%')
            .padding({ left: 14, right: 12, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.tint'))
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
        }, (id: string) => id + ':' + this.detailRevision)
      } else if (this.route === 'settings') {
        Settings({
          user: this.user, controller: this.settings, onUpdated: this.onProfile, onLogout: this.onLogout,
          onBack: () => {
            this.route = ''
            this.consumePush()
          }
        })
      } else if (this.route === 'reviews' || this.route === 'insights') {
        ForEach([this.route], (value: string) => {
          Discover({
            onGraded: () => this.refreshCards(true),
            mode: value, uid: this.user.uid, categories: this.categories, initialFilter: this.filter,
            controller: this.discover,
            onApply: (filter: MemoFilter) => this.apply(filter), onOpen: (id: string) => this.open(id),
            onAction: (name: string, item: Memo) => this.action(name, item),
            onMedia: (files: Attachment[], index: number) => this.view(files, index),
            onBack: () => this.show('')
          })
        }, (value: string) => value)
      } else if (this.layout.split) {
        EmptyState({
          glyph: $r('sys.symbol.doc_text'),
          title: '选择一条笔记阅读',
          subtitle: '点选左侧列表查看详情与语义关联，或开始记录新想法。',
          actionLabel: '写笔记',
          onAction: () => this.openEditor('text')
        })
      }
    }
    .layoutWeight(1)
    .align(Alignment.Center)
    .backgroundColor($r('app.color.panel'))
    .keyboardShortcut('s', [ModifierKey.CTRL], () => this.shortcut('save'))
    .visibility(this.layout.split || this.editing || !!this.selected() || this.isContentRoute() ? Visibility.Visible : Visibility.None)
  }

  build() {
    Stack() {
      // Stable children across folds. Resizing changes constraints, never the editor's identity.
      Flex({ direction: this.layout.stacked ? FlexDirection.Column : FlexDirection.Row, alignItems: ItemAlign.Stretch }) {
        this.sidebar()
        this.master()
        Blank()
          .width(this.layout.stacked ? '100%' : this.layout.gap)
          .height(this.layout.stacked ? this.layout.gap : '100%')
          .flexGrow(0)
          .flexShrink(0)
          .backgroundColor($r('app.color.line'))
        this.content()
      }
      .height('100%')
      .width('100%')
      .visibility(this.media.length ? Visibility.None : Visibility.Visible)
      .enabled(!this.moving && !this.drawerOpen && !this.filterOpen && !this.showShortcuts && !this.busy)
      .keyboardShortcut('f', [ModifierKey.CTRL], () => this.shortcut('search'))

      if (this.drawerOpen && !this.layout.rail) {
        this.drawerOverlay()
      }
      if (this.filterOpen) {
        this.filterDrawerOverlay()
      }
      if (this.moving) {
        this.categoryPicker()
      }
      if (this.showShortcuts) {
        this.shortcutsSheet()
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
        BusyHud({ label: '处理中…' })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.paper'))
    .keyboardShortcut('n', [ModifierKey.CTRL], () => this.shortcut('new'))
    .onAreaChange((oldArea: Area, area: Area) => {
      this.areaWidth = Number(area.width)
      this.areaHeight = Number(area.height)
      this.measure()
    })
  }
}
