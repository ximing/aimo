import { api } from '../core/Api';
import { Category, Memo, MemoPage, Tag } from '../core/Models';

interface CategoryList {
  categories: Category[];
}

interface CategoryWrite {
  name: string;
}

interface CreatedCategory {
  category: Category;
}

interface TagList {
  tags: Tag[];
}

@Component
export struct Metadata {
  memoId: string = '';
  @Link categoryId: string;
  @Link selectedTags: string[];
  @Link relations: Memo[];
  @Link source: string;
  @Link isPublic: boolean;
  @Link dirty: boolean;
  @Link creatingCategory: boolean;
  @State private categories: Category[] = [];
  @State private tags: Tag[] = [];
  @State private panel: string = '';
  @State private tagInput: string = '';
  @State private categoryInput: string = '';
  @State private search: string = '';
  @State private results: Memo[] = [];
  @State private categoryError: string = '';
  @State private tagError: string = '';
  @State private searchStatus: string = '';
  private requestId: number = 0;
  private categoryRequest: number = 0;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.loadCategories();
    this.loadTags();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.requestId++;
  }

  private async loadTags(): Promise<void> {
    this.tagError = '';
    try {
      const data = await api.get<TagList>('/tags');
      if (!this.disposed) {
        this.tags = data.tags;
      }
    } catch {
      this.tagError = '标签加载失败，点此重试';
    }
  }

  private async loadCategories(): Promise<void> {
    const id = ++this.categoryRequest;
    this.categoryError = '';
    try {
      const data = await api.get<CategoryList>('/categories');
      if (!this.disposed && id === this.categoryRequest) {
        this.categories = data.categories;
      }
    } catch {
      if (!this.disposed && id === this.categoryRequest) {
        this.categoryError = '分类加载失败，点此重试';
      }
    }
  }

  private chooseCategory(id: string): void {
    this.categoryId = id;
    this.panel = '';
    this.dirty = true;
  }

  private async createCategory(): Promise<void> {
    const name = this.categoryInput.trim();
    if (!name || this.creatingCategory) {
      return;
    }
    const existing = this.categories.find((item: Category) => item.name === name);
    if (existing) {
      this.chooseCategory(existing.categoryId);
      return;
    }
    this.creatingCategory = true;
    this.categoryError = '';
    try {
      const data: CategoryWrite = { name: name };
      const created = await api.post<CreatedCategory>('/categories', data);
      if (!this.disposed) {
        this.categoryRequest++;
        this.categories = [created.category].concat(this.categories);
        this.categoryInput = '';
        this.chooseCategory(created.category.categoryId);
        this.loadCategories();
      }
    } catch {
      this.categoryError = '新建失败，请检查名称或点此刷新分类';
    } finally {
      if (!this.disposed) {
        this.creatingCategory = false;
      }
    }
  }

  private async findMemos(): Promise<void> {
    const id = ++this.requestId;
    this.results = [];
    this.searchStatus = '正在查找…';
    try {
      const query = encodeURIComponent(this.search.trim());
      const response = await api.get<MemoPage>('/memos?limit=20&search=' + query);
      if (id !== this.requestId) {
        return;
      }
      this.results = response.items.filter((memo: Memo) => memo.memoId !== this.memoId &&
        !this.relations.some((item: Memo) => item.memoId === memo.memoId));
      this.searchStatus = this.results.length > 0 ? '' : '暂无可引用的笔记';
    } catch {
      if (id === this.requestId) {
        this.searchStatus = '查找失败，请重新搜索';
      }
    }
  }

  private selectTag(input: string): void {
    const name = input.trim().replace(/^#+/, '').trim();
    if (name && !this.selectedTags.includes(name)) {
      this.selectedTags = this.selectedTags.concat([name]);
      this.dirty = true;
    }
    this.tagInput = '';
  }

  private availableTags(): Tag[] {
    const query = this.tagInput.trim().toLowerCase();
    return this.tags.filter((tag: Tag) => !this.selectedTags.includes(tag.name) &&
      tag.name.toLowerCase().includes(query)).slice(0, 24);
  }

  private categoryName(): string {
    if (!this.categoryId) {
      return '未分类';
    }
    return this.categories.find((item: Category) => item.categoryId === this.categoryId)?.name || '原分类';
  }

  @Builder
  private chip(label: string, selected: boolean, action: () => void) {
    Button(label)
      .height(34)
      .fontSize(13)
      .fontColor(selected ? Color.White : $r('app.color.link'))
      .backgroundColor(selected ? $r('app.color.accent') : $r('app.color.tint'))
      .padding({ left: 12, right: 12 })
      .margin({ right: 7, bottom: 7 })
      .constraintSize({ maxWidth: '100%' })
      .onClick(action)
  }

  @Builder
  private heading(label: string, value: string, key: string) {
    Row({ space: 8 }) {
      Text(label).fontSize(15).fontColor($r('app.color.ink'))
      Text(value).fontSize(14).fontColor($r('app.color.muted')).textAlign(TextAlign.End)
        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.panel === key ? '收起' : '选择').fontSize(14).fontColor($r('app.color.link'))
    }
    .height(46)
    .width('100%')
    .onClick(() => {
      this.panel = this.panel === key ? '' : key;
      if (this.panel === 'relations') {
        this.findMemos();
      }
    })
  }

  @Builder
  private categoryPicker() {
    if (this.categoryError) {
      Text(this.categoryError).fontSize(13).fontColor($r('app.color.danger')).onClick(() => this.loadCategories())
    }
    Flex({ wrap: FlexWrap.Wrap }) {
      this.chip('未分类', !this.categoryId, () => this.chooseCategory(''))
      ForEach(this.categories, (item: Category) => {
        this.chip(item.name, item.categoryId === this.categoryId, () => this.chooseCategory(item.categoryId))
      }, (item: Category) => item.categoryId)
    }.width('100%')
    Row({ space: 8 }) {
      TextInput({ text: this.categoryInput, placeholder: '新分类名称' }).layoutWeight(1)
        .fontSize(14).maxLength(20).enterKeyType(EnterKeyType.Done)
        .onChange((text: string) => this.categoryInput = text)
        .onSubmit(() => this.createCategory())
      Button(this.creatingCategory ? '创建中' : '新建').fontSize(14).backgroundColor($r('app.color.accent'))
        .fontColor(Color.White).enabled(!!this.categoryInput.trim()).onClick(() => this.createCategory())
    }.width('100%').margin({ bottom: 10 })
  }

  @Builder
  private tagPicker() {
    Row({ space: 8 }) {
      TextInput({ text: this.tagInput, placeholder: '查找或输入新标签' }).fontSize(14).layoutWeight(1)
        .maxLength(50).enterKeyType(EnterKeyType.Done)
        .onChange((text: string) => this.tagInput = text)
        .onSubmit(() => this.selectTag(this.tagInput))
      Button('添加').fontSize(14).backgroundColor($r('app.color.accent')).fontColor(Color.White)
        .enabled(!!this.tagInput.trim()).onClick(() => this.selectTag(this.tagInput))
    }.width('100%').margin({ bottom: 10 })
    if (this.tagError) {
      Text(this.tagError).fontSize(13).fontColor($r('app.color.danger')).onClick(() => this.loadTags())
    }
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.availableTags(), (tag: Tag) => {
        this.chip('#' + tag.name, false, () => this.selectTag(tag.name))
      }, (tag: Tag) => tag.tagId)
    }.width('100%')
  }

  @Builder
  private relationPicker() {
    Row({ space: 8 }) {
      TextInput({ text: this.search, placeholder: '查找要引用的笔记' }).fontSize(14).layoutWeight(1)
        .enterKeyType(EnterKeyType.Search)
        .onChange((text: string) => {
          this.search = text;
          this.requestId++;
          this.results = [];
          this.searchStatus = '';
        })
        .onSubmit(() => this.findMemos())
      Button('搜索').fontSize(14).backgroundColor($r('app.color.accent')).fontColor(Color.White)
        .onClick(() => this.findMemos())
    }.width('100%').margin({ bottom: 10 })
    if (this.searchStatus) {
      Text(this.searchStatus).fontSize(13).fontColor($r('app.color.muted')).margin({ bottom: 8 })
    }
    ForEach(this.results, (item: Memo) => {
      Text(item.content).fontColor($r('app.color.ink')).fontSize(14).maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%').padding(12).backgroundColor($r('app.color.paper'))
        .borderRadius(12).margin({ bottom: 6 })
        .onClick(() => {
          this.relations = this.relations.concat([item]);
          this.dirty = true;
          this.panel = '';
        })
    }, (item: Memo) => item.memoId)
  }

  build() {
    Column() {
      this.heading('分类', this.categoryName(), 'category')
      if (this.panel === 'category') {
        this.categoryPicker()
      }
      Divider().color($r('app.color.line'))
      this.heading('标签', this.selectedTags.length ? this.selectedTags.length + ' 个' : '', 'tags')
      if (this.selectedTags.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.selectedTags, (tag: string) => {
            this.chip('#' + tag + '  ×', true, () => {
              this.selectedTags = this.selectedTags.filter((name: string) => name !== tag);
              this.dirty = true;
            })
          }, (tag: string) => tag)
        }.width('100%')
      }
      if (this.panel === 'tags') {
        this.tagPicker()
      }
      Divider().color($r('app.color.line'))
      this.heading('引用', this.relations.length ? this.relations.length + ' 篇' : '', 'relations')
      ForEach(this.relations, (item: Memo) => {
        Row({ space: 8 }) {
          Text(item.content).fontSize(14).fontColor($r('app.color.ink')).maxLines(2).layoutWeight(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button('移除').fontColor($r('app.color.muted')).fontSize(14).backgroundColor(Color.Transparent)
            .onClick(() => {
              this.relations = this.relations.filter((entry: Memo) => entry.memoId !== item.memoId);
              this.dirty = true;
              this.panel = '';
            })
        }.width('100%').padding({ left: 12, top: 5, bottom: 5 })
        .backgroundColor($r('app.color.tint')).borderRadius(12).margin({ bottom: 8 })
      }, (item: Memo) => item.memoId)
      if (this.panel === 'relations') {
        this.relationPicker()
      }
      Divider().color($r('app.color.line'))
      Row({ space: 12 }) {
        Text('来源').fontSize(15).fontColor($r('app.color.ink'))
        TextInput({ text: this.source, placeholder: '可选，粘贴网页链接' })
          .layoutWeight(1).fontSize(14).maxLength(500).type(InputType.URL)
          .onChange((text: string) => {
            this.source = text;
            this.dirty = true;
          })
      }.width('100%').padding({ top: 10, bottom: 10 })
      Divider().color($r('app.color.line'))
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text('公开笔记').fontSize(15).fontColor($r('app.color.ink'))
          Text(this.isPublic ? '获得链接的人可查看笔记和附件' : '仅自己可见')
            .fontSize(12).fontColor(this.isPublic ? $r('app.color.danger') : $r('app.color.muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.isPublic }).selectedColor($r('app.color.accent'))
          .accessibilityText('公开笔记')
          .onChange((checked: boolean) => {
            this.isPublic = checked;
            this.dirty = true;
          })
      }.width('100%').padding({ top: 12, bottom: 14 })
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14 })
    .width('100%')
    .borderRadius(16)
    .backgroundColor($r('app.color.panel'))
    .enabled(!this.creatingCategory)
  }
}
