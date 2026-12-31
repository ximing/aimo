import { api } from '../core/Api'
import { memCache } from '../core/Cache'
import { Category, MemoFilter, Tag } from '../core/Models'
import { dayKey, midnight, shiftDay } from './Discovery'
import { SegmentControl } from '../design/UiKit'
import { SkeletonBar } from '../design/Skeleton'
import { ARadius } from '../design/Tokens'
import { AScroll } from '../design/Scrolling'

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
  private disposed: boolean = false
  private loadGen: number = 0

  aboutToAppear(): void {
    this.disposed = false
    this.draft = copyFilter(this.initialFilter, this.searchOnly)
    this.load(false)
  }

  aboutToDisappear(): void {
    this.disposed = true
    this.loadGen++
  }

  private async load(force: boolean = false): Promise<void> {
    const gen = ++this.loadGen
    this.loading = true
    this.failed = false
    await Promise.all([this.loadCategories(gen, force), this.loadTags(gen, force)])
    if (!this.disposed && gen === this.loadGen) {
      this.loading = false
    }
  }

  private async loadCategories(gen: number, force: boolean): Promise<void> {
    if (!force) {
      const cached = memCache.get<Category[]>('categories')
      if (cached) {
        if (!this.disposed && gen === this.loadGen) {
          this.categories = cached
        }
        return
      }
    }
    const epoch = memCache.epoch()
    try {
      const categories = (await api.get<Categories>('/categories')).categories
      if (this.disposed || gen !== this.loadGen || epoch !== memCache.epoch()) return
      memCache.set<Category[]>('categories', categories, 2 * 60 * 1000, epoch)
      this.categories = categories
    } catch {
      if (!this.disposed && gen === this.loadGen) {
        this.failed = true
      }
    }
  }

  private async loadTags(gen: number, force: boolean): Promise<void> {
    if (this.searchOnly) {
      return
    }
    if (!force) {
      const cached = memCache.get<Tag[]>('tags')
      if (cached) {
        if (!this.disposed && gen === this.loadGen) {
          this.tags = cached
          const selected = this.tags.filter((tag: Tag) => this.draft.tagIds.includes(tag.tagId))
          this.draft.tagIds = selected.map((tag: Tag) => tag.tagId)
          this.draft.tagNames = selected.map((tag: Tag) => tag.name)
        }
        return
      }
    }
    const epoch = memCache.epoch()
    try {
      const tags = (await api.get<Tags>('/tags')).tags
        .sort((a: Tag, b: Tag) => a.name.localeCompare(b.name, 'zh-CN'))
      if (this.disposed || gen !== this.loadGen || epoch !== memCache.epoch()) return
      memCache.set<Tag[]>('tags', tags, 2 * 60 * 1000, epoch)
      this.tags = tags
      // The list endpoint resolves names, so don't submit outdated names after a rename or deletion.
      const selected = this.tags.filter((tag: Tag) => this.draft.tagIds.includes(tag.tagId))
      this.draft.tagIds = selected.map((tag: Tag) => tag.tagId)
      this.draft.tagNames = selected.map((tag: Tag) => tag.name)
    } catch {
      if (!this.disposed && gen === this.loadGen) {
        this.failed = true
      }
    }
  }

  private async submitCategory(): Promise<void> {
    const name = this.name.trim()
    if (!name || this.saving || this.loading) {
      return
    }
    this.saving = true
    this.createError = ''
    try {
      const body: CreateCategory = { name: name, color: this.color }
      const item = (await api.post<CreatedCategory>('/categories', body)).category
      memCache.invalidate('categories')
      if (this.disposed) return
      this.categories = this.categories.concat([item])
      this.selectCategory(item.categoryId, item.name)
      this.name = ''
      this.creating = false
    } catch (error) {
      if (this.disposed) return
      this.createError = (error as Error).message || '未能新建分类，请重试'
    } finally {
      if (!this.disposed) {
        this.saving = false
      }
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
  private chip(label: string, selected: () => boolean, action: () => void, dotColor?: string) {
    Row({ space: 5 }) {
      if (dotColor) {
        Row().width(7).height(7).borderRadius(4).backgroundColor(dotColor)
      }
      Text(label)
        .fontSize(13)
        .fontColor(selected() ? $r('app.color.link') : $r('app.color.ink_secondary'))
        .fontWeight(selected() ? FontWeight.Medium : FontWeight.Regular)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .padding({ left: 11, right: 11, top: 7, bottom: 7 })
    .backgroundColor(selected() ? $r('app.color.tint') : $r('app.color.panel'))
    .border({
      width: selected() ? 1 : 0.8,
      color: selected() ? $r('app.color.accent') : $r('app.color.line'),
      radius: ARadius.pill
    })
    .margin({ right: 7, bottom: 8 })
    .constraintSize({ maxWidth: '96%' })
    .focusable(true)
    .accessibilityText(label + (selected() ? ' 已选中' : ''))
    .onClick(action)
  }

  @Builder
  private label(title: string) {
    Text(title)
      .fontColor($r('app.color.muted'))
      .fontSize(12.5)
      .fontWeight(FontWeight.Medium)
      .margin({ top: 16, bottom: 9 })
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
      Button(this.draft.startDate || '开始日期', { type: ButtonType.Normal })
        .fontSize(13.5)
        .height(38)
        .borderRadius(ARadius.md)
        .fontColor(this.draft.startDate ? $r('app.color.ink') : $r('app.color.muted'))
        .backgroundColor($r('app.color.panel'))
        .border({ width: 0.8, color: $r('app.color.line') })
        .labelStyle({ minFontSize: 10, maxFontSize: 13.5, maxLines: 1 })
        .layoutWeight(1)
        .onClick(() => this.chooseDate(true))
      Text('至').fontSize(12.5).fontColor($r('app.color.muted'))
      Button(this.draft.endDate || '结束日期', { type: ButtonType.Normal })
        .fontSize(13.5)
        .height(38)
        .borderRadius(ARadius.md)
        .fontColor(this.draft.endDate ? $r('app.color.ink') : $r('app.color.muted'))
        .backgroundColor($r('app.color.panel'))
        .border({ width: 0.8, color: $r('app.color.line') })
        .labelStyle({ minFontSize: 10, maxFontSize: 13.5, maxLines: 1 })
        .layoutWeight(1)
        .onClick(() => this.chooseDate(false))
    }.width('100%').margin({ top: 2 })
  }

  @Builder
  private createForm() {
    Column({ space: 10 }) {
      TextInput({ text: this.name, placeholder: '输入新分类名称' })
        .maxLength(20)
        .height(40)
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.surface_muted'))
        .borderRadius(ARadius.sm + 2)
        .enabled(!this.saving)
        .onChange((value: string) => {
          this.name = value
          this.createError = ''
        })
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(COLORS, (value: string) => {
          Button(this.color === value ? '✓' : '', { type: ButtonType.Circle })
            .width(28)
            .height(28)
            .fontSize(14)
            .fontColor(Color.White)
            .backgroundColor(value)
            .margin({ right: 8, bottom: 6 })
            .accessibilityText('分类颜色 ' + value)
            .onClick(() => { this.color = value })
        }, (value: string) => value)
      }
      if (this.createError) {
        Text(this.createError).fontSize(12.5).fontColor($r('app.color.danger'))
      }
      Row({ space: 8 }) {
        Blank()
        Button('取消', { type: ButtonType.Capsule })
          .fontSize(13)
          .height(34)
          .backgroundColor($r('app.color.surface_muted'))
          .fontColor($r('app.color.ink_secondary'))
          .enabled(!this.saving)
          .onClick(() => { this.creating = false })
        Button(this.saving ? '创建中…' : '创建并选择', { type: ButtonType.Capsule })
          .fontSize(13)
          .height(34)
          .padding({ left: 14, right: 14 })
          .fontColor(Color.White)
          .backgroundColor($r('app.color.accent'))
          .enabled(!this.saving && !this.loading && this.name.trim().length > 0)
          .onClick(() => { this.submitCategory() })
      }.width('100%')
    }
    .width('100%')
    .padding(14)
    .margin({ top: 4 })
    .backgroundColor($r('app.color.panel'))
    .borderRadius(ARadius.lg)
    .border({ width: 0.8, color: $r('app.color.line') })
  }

  @Builder
  private tagChoices() {
    Row() {
      this.label('标签 · 可多选')
      Blank()
      if (this.draft.tagIds.length > 0) {
        Button('清除 ' + this.draft.tagIds.length + ' 个', { type: ButtonType.Normal })
          .fontSize(12.5)
          .height(28)
          .backgroundColor(Color.Transparent)
          .fontColor($r('app.color.link'))
          .onClick(() => {
            this.draft.tagIds = []
            this.draft.tagNames = []
          })
      }
    }.width('100%').alignItems(VerticalAlign.Center)

    if (this.tags.length > 12) {
      TextInput({ text: this.tagQuery, placeholder: '筛选标签…' })
        .fontSize(13.5)
        .height(38)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.panel'))
        .borderRadius(ARadius.md)
        .border({ width: 0.8, color: $r('app.color.line') })
        .margin({ bottom: 10 })
        .onChange((value: string) => { this.tagQuery = value })
    }
    if (!this.loading && !this.failed && this.tags.length === 0) {
      Text('暂无标签').fontColor($r('app.color.muted')).fontSize(13.5)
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
            Column({ space: 8 }) {
              SegmentControl({
                labels: ['按创建时间', '按编辑时间'],
                selected: this.draft.sortBy === 'updatedAt' ? 1 : 0,
                onSelect: (idx: number) => {
                  this.draft.sortBy = idx === 1 ? 'updatedAt' : 'createdAt'
                }
              })
              SegmentControl({
                labels: ['从新到旧', '从旧到新'],
                selected: this.draft.sortOrder === 'asc' ? 1 : 0,
                onSelect: (idx: number) => {
                  this.draft.sortOrder = idx === 1 ? 'asc' : 'desc'
                }
              })
            }.width('100%')
          }

          this.dates()
          this.label('分类')
          Flex({ wrap: FlexWrap.Wrap }) {
            this.chip('全部分类', () => !this.draft.categoryId, () => this.selectCategory('', ''))
            this.chip('无分类', () => this.draft.categoryId === '__uncategorized__',
              () => this.selectCategory('__uncategorized__', '无分类'))
            ForEach(this.categories, (item: Category) => {
              this.chip(item.name, () => this.draft.categoryId === item.categoryId,
                () => this.selectCategory(item.categoryId, item.name), item.color)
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
            Row({ space: 8 }) {
              SkeletonBar({ barWidth: 68, barHeight: 28, radius: 14 })
              SkeletonBar({ barWidth: 82, barHeight: 28, radius: 14 })
              SkeletonBar({ barWidth: 60, barHeight: 28, radius: 14 })
            }.margin({ top: 10 })
          } else if (this.failed) {
            Button('部分选项加载失败，点此重试', { type: ButtonType.Normal })
              .fontSize(13)
              .backgroundColor(Color.Transparent)
              .fontColor($r('app.color.danger'))
              .onClick(() => { this.load(true) })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(AScroll.edge, AScroll.page)

      Divider().color($r('app.color.line'))

      Row({ space: 10 }) {
        Button('重置', { type: ButtonType.Normal })
          .layoutWeight(1)
          .height(42)
          .fontSize(14.5)
          .borderRadius(ARadius.md)
          .backgroundColor($r('app.color.surface_muted'))
          .fontColor($r('app.color.ink'))
          .onClick(() => {
            this.draft = new MemoFilter()
            this.tagQuery = ''
          })
        Button(this.searchOnly ? '应用条件' : '查看笔记', { type: ButtonType.Normal })
          .layoutWeight(2)
          .height(42)
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .borderRadius(ARadius.md)
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .enabled(!this.loading || this.draft.tagIds.length === 0)
          .onClick(() => this.onApply(copyFilter(this.draft, this.searchOnly)))
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 14 })
      .backgroundColor($r('app.color.panel'))
      .enabled(!this.saving)
    }.width('100%').height('100%')
  }
}
