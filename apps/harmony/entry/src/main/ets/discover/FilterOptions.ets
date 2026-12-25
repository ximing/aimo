import { api } from '../core/Api'
import { Category, MemoFilter, Tag } from '../core/Models'
import { dayKey, midnight, shiftDay } from './Discovery'

interface Categories {
  categories: Category[]
}

interface Tags {
  tags: Tag[]
}

interface CreateCategory {
  name: string
  color: string
}

interface CreatedCategory {
  category: Category
}

const COLORS: string[] = [
  '#22c55e', '#3b82f6', '#f59e0b', '#ef4444', '#8b5cf6', '#ec4899', '#14b8a6', '#6366f1'
]

// Keep cancellable UI changes and in-flight metadata updates separate from the active list filter.
export function copyFilter(value: MemoFilter, searchOnly: boolean): MemoFilter {
  const draft = new MemoFilter()
  draft.categoryId = value.categoryId
  draft.categoryName = value.categoryName
  draft.startDate = value.startDate
  draft.endDate = value.endDate
  if (!searchOnly) {
    draft.tagIds = value.tagIds.slice()
    draft.tagNames = value.tagNames.slice()
    draft.sortBy = value.sortBy
    draft.sortOrder = value.sortOrder
  }
  return draft
}

@Component
export struct FilterOptions {
  initialFilter: MemoFilter = new MemoFilter()
  searchOnly: boolean = false
  onApply: (value: MemoFilter) => void = () => {}
  @State private draft: MemoFilter = new MemoFilter()
  @State private categories: Category[] = []
  @State private tags: Tag[] = []
  @State private loading: boolean = false
  @State private failed: boolean = false
  @State private creating: boolean = false
  @State private saving: boolean = false
  @State private name: string = ''
  @State private color: string = COLORS[0]
  @State private createError: string = ''
  @State private tagQuery: string = ''

  aboutToAppear(): void {
    this.draft = copyFilter(this.initialFilter, this.searchOnly)
    this.load()
  }

  private async load(): Promise<void> {
    this.loading = true
    this.failed = false
    await Promise.all([this.loadCategories(), this.loadTags()])
    this.loading = false
  }

  private async loadCategories(): Promise<void> {
    try {
      this.categories = (await api.get<Categories>('/categories')).categories
    } catch {
      this.failed = true
    }
  }

  private async loadTags(): Promise<void> {
    if (this.searchOnly) {
      return
    }
    try {
      this.tags = (await api.get<Tags>('/tags')).tags
        .sort((a: Tag, b: Tag) => a.name.localeCompare(b.name, 'zh-CN'))
      // The list endpoint resolves names, so don't submit outdated names after a rename or deletion.
      const selected = this.tags.filter((tag: Tag) => this.draft.tagIds.includes(tag.tagId))
      this.draft.tagIds = selected.map((tag: Tag) => tag.tagId)
      this.draft.tagNames = selected.map((tag: Tag) => tag.name)
    } catch {
      this.failed = true
    }
  }

  private async create(): Promise<void> {
    const name = this.name.trim()
    if (!name || this.saving || this.loading) {
      return
    }
    this.saving = true
    this.createError = ''
    try {
      const body: CreateCategory = { name: name, color: this.color }
      const item = (await api.post<CreatedCategory>('/categories', body)).category
      this.categories = this.categories.concat([item])
      this.selectCategory(item.categoryId, item.name)
      this.name = ''
      this.creating = false
    } catch (error) {
      this.createError = (error as Error).message || '未能新建分类，请重试'
    } finally {
      this.saving = false
    }
  }

  private selectCategory(id: string, name: string): void {
    this.draft.categoryId = id
    this.draft.categoryName = name
  }

  private toggle(tag: Tag): void {
    const ids = this.draft.tagIds.slice()
    const names = this.draft.tagNames.slice()
    const index = ids.indexOf(tag.tagId)
    if (index === -1) {
      ids.push(tag.tagId)
      names.push(tag.name)
    } else {
      ids.splice(index, 1)
      names.splice(index, 1)
    }
    this.draft.tagIds = ids
    this.draft.tagNames = names
  }

  private setPeriod(days: number): void {
    const today = dayKey()
    this.draft.startDate = days ? shiftDay(today, 1 - days) : ''
    this.draft.endDate = days ? today : ''
  }

  private chooseDate(start: boolean): void {
    const date = start ? this.draft.startDate : this.draft.endDate
    this.getUIContext().showDatePickerDialog({
      start: new Date(1900, 0, 1),
      end: new Date(),
      selected: date ? midnight(date) : new Date(),
      onDateAccept: (value: Date) => {
        const chosen = dayKey(value)
        if (start) {
          this.draft.startDate = chosen
          if (!this.draft.endDate || this.draft.endDate < chosen) {
            this.draft.endDate = dayKey()
          }
        } else {
          this.draft.endDate = chosen
          if (!this.draft.startDate || this.draft.startDate > chosen) {
            this.draft.startDate = chosen
          }
        }
      }
    })
  }

  @Builder
  private chip(label: string, selected: () => boolean, action: () => void) {
    Text(label)
      .fontSize(14).fontColor(selected() ? $r('app.color.link') : $r('app.color.ink'))
      .fontWeight(selected() ? FontWeight.Medium : FontWeight.Regular)
      .padding({ left: 13, right: 13, top: 10, bottom: 10 })
      .backgroundColor(selected() ? $r('app.color.tint') : $r('app.color.panel'))
      .border({ width: 1, color: selected() ? $r('app.color.accent') : $r('app.color.line'), radius: 20 })
      .margin({ right: 8, bottom: 8 }).constraintSize({ maxWidth: '96%' })
      .focusable(true).accessibilityText(label + (selected() ? ' 已选中' : ''))
      .onClick(action)
  }

  @Builder
  private label(title: string) {
    Text(title).fontColor($r('app.color.muted')).fontSize(13).fontWeight(FontWeight.Medium)
      .margin({ top: 16, bottom: 10 })
  }

  @Builder
  private dates() {
    this.label('创建日期')
    Flex({ wrap: FlexWrap.Wrap }) {
      this.chip('全部时间', () => !this.draft.startDate && !this.draft.endDate, () => this.setPeriod(0))
      ForEach([3, 7, 14, 30], (days: number) => {
        this.chip('近 ' + days + ' 天', () => this.draft.startDate === shiftDay(dayKey(), 1 - days) &&
          this.draft.endDate === dayKey(), () => this.setPeriod(days))
      }, (days: number) => String(days))
    }
    Row({ space: 8 }) {
      Button(this.draft.startDate || '开始日期')
        .fontSize(14).fontColor($r('app.color.ink')).backgroundColor($r('app.color.panel'))
        .labelStyle({ minFontSize: 10, maxFontSize: 14, maxLines: 1 })
        .layoutWeight(1).onClick(() => this.chooseDate(true))
      Text('至').fontSize(13).fontColor($r('app.color.muted'))
      Button(this.draft.endDate || '结束日期')
        .fontSize(14).fontColor($r('app.color.ink')).backgroundColor($r('app.color.panel'))
        .labelStyle({ minFontSize: 10, maxFontSize: 14, maxLines: 1 })
        .layoutWeight(1).onClick(() => this.chooseDate(false))
    }.width('100%')
  }

  @Builder
  private createForm() {
    Column({ space: 10 }) {
      TextInput({ text: this.name, placeholder: '新分类名称' })
        .maxLength(20).fontSize(15).fontColor($r('app.color.ink')).backgroundColor($r('app.color.paper'))
        .enabled(!this.saving).onChange((value: string) => {
          this.name = value
          this.createError = ''
        })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(COLORS, (value: string) => {
          Button(this.color === value ? '✓' : '').type(ButtonType.Circle)
            .width(31).height(31).fontSize(16).fontColor(Color.White)
            .backgroundColor(value).margin({ right: 6, bottom: 6 }).accessibilityText('分类颜色 ' + value)
            .onClick(() => { this.color = value })
        }, (value: string) => value)
      }
      if (this.createError) {
        Text(this.createError).fontSize(13).fontColor($r('app.color.danger'))
      }
      Row({ space: 12 }) {
        Button('取消').backgroundColor(Color.Transparent).fontColor($r('app.color.muted'))
          .enabled(!this.saving).onClick(() => { this.creating = false })
        Button(this.saving ? '创建中' : '创建并选择').fontColor(Color.White).backgroundColor($r('app.color.link'))
          .enabled(!this.saving && !this.loading && this.name.trim().length > 0)
          .onClick(() => { this.create() })
      }
    }.width('100%').padding(12).backgroundColor($r('app.color.panel')).borderRadius(16)
  }

  @Builder
  private tagChoices() {
    Row() {
      this.label('标签 · 可多选')
      Blank()
      if (this.draft.tagIds.length > 0) {
        Button('清除 ' + this.draft.tagIds.length + ' 个标签')
          .fontSize(13).backgroundColor(Color.Transparent).fontColor($r('app.color.link'))
          .onClick(() => {
            this.draft.tagIds = []
            this.draft.tagNames = []
          })
      }
    }.width('100%')
    if (this.tags.length > 12) {
      TextInput({ text: this.tagQuery, placeholder: '查找标签' }).fontSize(14)
        .fontColor($r('app.color.ink')).backgroundColor($r('app.color.panel')).margin({ bottom: 10 })
        .onChange((value: string) => { this.tagQuery = value })
    }
    if (!this.loading && !this.failed && this.tags.length === 0) {
      Text('暂无标签').fontColor($r('app.color.muted')).fontSize(14)
    }
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.tags.filter((tag: Tag) => tag.name.toLowerCase().includes(this.tagQuery.trim().toLowerCase())),
        (tag: Tag) => {
          this.chip('#' + tag.name, () => this.draft.tagIds.includes(tag.tagId), () => this.toggle(tag))
        }, (tag: Tag) => tag.tagId)
    }
  }

  build() {
    Column() {
      Scroll() {
        Column() {
          if (!this.searchOnly) {
            this.label('排列方式')
            Flex({ wrap: FlexWrap.Wrap }) {
              this.chip('创建时间', () => this.draft.sortBy === 'createdAt', () => { this.draft.sortBy = 'createdAt' })
              this.chip('编辑时间', () => this.draft.sortBy === 'updatedAt', () => { this.draft.sortBy = 'updatedAt' })
            }
            Flex({ wrap: FlexWrap.Wrap }) {
              this.chip('从新到旧', () => this.draft.sortOrder === 'desc', () => { this.draft.sortOrder = 'desc' })
              this.chip('从旧到新', () => this.draft.sortOrder === 'asc', () => { this.draft.sortOrder = 'asc' })
            }
          }
          this.dates()
          this.label('分类')
          Flex({ wrap: FlexWrap.Wrap }) {
            this.chip('全部分类', () => !this.draft.categoryId, () => this.selectCategory('', ''))
            this.chip('无分类', () => this.draft.categoryId === '__uncategorized__',
              () => this.selectCategory('__uncategorized__', '无分类'))
            ForEach(this.categories, (item: Category) => {
              this.chip(item.name, () => this.draft.categoryId === item.categoryId,
                () => this.selectCategory(item.categoryId, item.name))
            }, (item: Category) => item.categoryId)
            if (!this.searchOnly && !this.creating) {
              this.chip('＋ 新建分类', () => false, () => { this.creating = true })
            }
          }
          if (this.creating) {
            this.createForm()
          }
          if (!this.searchOnly) {
            this.tagChoices()
          }
          if (this.loading) {
            LoadingProgress().width(24).height(24).color($r('app.color.accent'))
          } else if (this.failed) {
            Button('部分选项加载失败，重试').fontSize(14).backgroundColor(Color.Transparent)
              .fontColor($r('app.color.danger')).onClick(() => { this.load() })
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 18 })
      }.layoutWeight(1).align(Alignment.Top)
      Row({ space: 10 }) {
        Button('重置').layoutWeight(1).fontSize(15)
          .backgroundColor($r('app.color.panel')).fontColor($r('app.color.ink'))
          .onClick(() => {
            this.draft = new MemoFilter()
            this.tagQuery = ''
          })
        Button(this.searchOnly ? '应用条件' : '查看笔记').layoutWeight(2).fontSize(15)
          .backgroundColor($r('app.color.accent')).fontColor(Color.White)
          .enabled(!this.loading || this.draft.tagIds.length === 0)
          .onClick(() => this.onApply(copyFilter(this.draft, this.searchOnly)))
      }.width('100%').padding({ top: 10, bottom: 12 }).enabled(!this.saving)
    }.width('100%').height('100%').padding({ left: 16, right: 16 })
  }
}
