import { api } from '../core/Api';
import { memCache } from '../core/Cache';
import { Category, Memo, MemoLocation, MemoPage, Tag } from '../core/Models';
import { ARadius } from '../design/Tokens';
import {
  cloneLocation,
  formatCoordinates,
  formatLocationLabel,
  formatLocationSubtitle,
  LOCATION_ADDRESS_MAX,
  LOCATION_NAME_MAX,
  normalizeLocation
} from './LocationData';
import { loadRecentLocations } from './LocationService';

const COLORS: string[] = [
  '#22c55e', '#3b82f6', '#f59e0b', '#ef4444', '#8b5cf6', '#ec4899', '#14b8a6', '#6366f1'
];

interface CategoryList {
  categories: Category[];
}

interface CategoryWrite {
  name: string;
  color: string;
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
  @Link @Watch('onLocationPropChange') location: MemoLocation | undefined;
  @Prop isPublic: boolean = false;
  @Link dirty: boolean;
  @Link creatingCategory: boolean;
  @Prop locating: boolean = false;
  onLocate: () => void = () => {};
  onPickMap: () => void = () => {};
  onOverrideLocation: () => void = () => {};
  onClearLocation: () => void = () => {};
  @State private categories: Category[] = [];
  @State private tags: Tag[] = [];
  @State private recentLocations: MemoLocation[] = [];
  @State private locationNameDraft: string = '';
  @State private locationAddressDraft: string = '';
  @State private panel: string = '';
  @State private tagInput: string = '';
  @State private categoryInput: string = '';
  @State private categoryColor: string = COLORS[0];
  @State private search: string = '';
  @State private results: Memo[] = [];
  @State private categoryError: string = '';
  @State private tagError: string = '';
  @State private searchStatus: string = '';
  private requestId: number = 0;
  private categoryRequest: number = 0;
  private editingLocationFields: boolean = false;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.syncLocationDrafts();
    this.loadCategories();
    this.loadTags();
    this.loadRecent();
  }

  private onLocationPropChange(): void {
    if (this.editingLocationFields) return;
    this.syncLocationDrafts();
  }

  private syncLocationDrafts(): void {
    this.locationNameDraft = this.location?.name || '';
    this.locationAddressDraft = this.location?.address || '';
  }

  private async loadRecent(): Promise<void> {
    const list = await loadRecentLocations(8);
    if (!this.disposed && list.length > 0) {
      this.recentLocations = list;
    }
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
      const data: CategoryWrite = { name: name, color: this.categoryColor };
      const created = await api.post<CreatedCategory>('/categories', data);
      memCache.invalidate('categories');
      if (!this.disposed) {
        this.categoryRequest++;
        this.categories = [created.category].concat(this.categories);
        this.categoryInput = '';
        this.categoryColor = COLORS[0];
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
    if (name && !this.selectedTags.some((t: string) => t.toLowerCase() === name.toLowerCase())) {
      this.selectedTags = this.selectedTags.concat([name]);
      this.dirty = true;
    }
    this.tagInput = '';
  }

  private availableTags(): Tag[] {
    const query = this.tagInput.trim().toLowerCase();
    return this.tags.filter((tag: Tag) =>
      !this.selectedTags.some((t: string) => t.toLowerCase() === tag.name.toLowerCase()) &&
      tag.name.toLowerCase().includes(query)
    ).slice(0, 24);
  }

  private categoryName(): string {
    if (!this.categoryId) {
      return '未分类';
    }
    return this.categories.find((item: Category) => item.categoryId === this.categoryId)?.name || '原分类';
  }

  @Builder
  private chip(label: string, selected: boolean, action: () => void) {
    Button(label, { type: ButtonType.Normal })
      .height(30)
      .fontSize(12.5)
      .fontWeight(selected ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(selected ? Color.White : $r('app.color.ink_secondary'))
      .backgroundColor(selected ? $r('app.color.accent') : $r('app.color.surface_muted'))
      .borderRadius(ARadius.sm)
      .padding({ left: 10, right: 10 })
      .margin({ right: 6, bottom: 7 })
      .constraintSize({ maxWidth: '100%' })
      .onClick(action)
  }

  @Builder
  private heading(label: string, value: string, key: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(14.5)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text(value)
        .fontSize(13.5)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.End)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.panel === key ? '收起 ▴' : '选择 ▾')
        .fontSize(13)
        .fontColor($r('app.color.link'))
    }
    .height(46)
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.panel = this.panel === key ? '' : key;
      });
      if (this.panel === 'relations') {
        this.findMemos();
      }
    })
  }

  @Builder
  private categoryPicker() {
    Column({ space: 8 }) {
      if (this.categoryError) {
        Text(this.categoryError)
          .fontSize(12.5)
          .fontColor($r('app.color.danger'))
          .onClick(() => this.loadCategories())
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        this.chip('未分类', !this.categoryId, () => this.chooseCategory(''))
        ForEach(this.categories, (item: Category) => {
          this.chip(item.name, item.categoryId === this.categoryId, () => this.chooseCategory(item.categoryId))
        }, (item: Category) => item.categoryId)
      }.width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.categoryInput, placeholder: '输入新分类名称' })
          .layoutWeight(1)
          .height(38)
          .fontSize(13.5)
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.muted'))
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(ARadius.sm + 2)
          .maxLength(20)
          .enterKeyType(EnterKeyType.Done)
          .onChange((text: string) => this.categoryInput = text)
          .onSubmit(() => this.createCategory())
        Button(this.creatingCategory ? '创建中' : '新建', { type: ButtonType.Normal })
          .fontSize(13)
          .height(38)
          .padding({ left: 14, right: 14 })
          .borderRadius(ARadius.sm + 2)
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .enabled(!!this.categoryInput.trim())
          .onClick(() => this.createCategory())
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(COLORS, (value: string) => {
          Button(this.categoryColor === value ? '✓' : '', { type: ButtonType.Circle })
            .width(26)
            .height(26)
            .fontSize(13)
            .fontColor(Color.White)
            .backgroundColor(value)
            .margin({ right: 8, bottom: 4 })
            .accessibilityText('分类颜色 ' + value)
            .onClick(() => { this.categoryColor = value; })
        }, (value: string) => value)
      }.width('100%').padding({ bottom: 10 })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private tagPicker() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        TextInput({ text: this.tagInput, placeholder: '查找或输入新标签' })
          .fontSize(13.5)
          .height(38)
          .layoutWeight(1)
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.muted'))
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(ARadius.sm + 2)
          .maxLength(50)
          .enterKeyType(EnterKeyType.Done)
          .onChange((text: string) => this.tagInput = text)
          .onSubmit(() => this.selectTag(this.tagInput))
        Button('添加', { type: ButtonType.Normal })
          .fontSize(13)
          .height(38)
          .padding({ left: 14, right: 14 })
          .borderRadius(ARadius.sm + 2)
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .enabled(!!this.tagInput.trim())
          .onClick(() => this.selectTag(this.tagInput))
      }.width('100%')
      if (this.tagError) {
        Text(this.tagError).fontSize(12.5).fontColor($r('app.color.danger')).onClick(() => this.loadTags())
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.availableTags(), (tag: Tag) => {
          this.chip('#' + tag.name, false, () => this.selectTag(tag.name))
        }, (tag: Tag) => tag.tagId)
      }.width('100%').padding({ bottom: 6 })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private applyLocationFieldEdits(nameText: string, addressText: string): void {
    this.onOverrideLocation();
    this.editingLocationFields = true;
    try {
      const current = this.location;
      const next: MemoLocation = {};
      const trimmedName = nameText.trim();
      const trimmedAddress = addressText.trim();
      if (trimmedName) next.name = trimmedName;
      if (trimmedAddress) next.address = trimmedAddress;
      if (current?.country) next.country = current.country;
      if (current?.province) next.province = current.province;
      if (current?.city) next.city = current.city;
      if (current?.district) next.district = current.district;
      if (current?.latitude !== undefined && current?.longitude !== undefined) {
        next.latitude = current.latitude;
        next.longitude = current.longitude;
        if (current.coordinateType) next.coordinateType = current.coordinateType;
      }
      next.source = current?.source || 'manual';
      this.location = normalizeLocation(next);
      this.dirty = true;
    } finally {
      this.editingLocationFields = false;
    }
  }

  private selectRecentLocation(loc: MemoLocation): void {
    const cloned = cloneLocation(loc);
    if (!cloned) return;
    this.onOverrideLocation();
    this.location = cloned;
    this.syncLocationDrafts();
    this.dirty = true;
  }

  @Builder
  private locationPicker() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 6 }) {
            if (this.locating) {
              LoadingProgress().width(15).height(15).color($r('app.color.link'))
            } else {
              SymbolGlyph($r('sys.symbol.local')).fontSize(15).fontColor([$r('app.color.link')])
            }
            Text(this.locating ? '定位中…' : '当前定位')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.link'))
          }
        }
        .layoutWeight(1)
        .height(38)
        .borderRadius(ARadius.sm + 2)
        .backgroundColor($r('app.color.tint'))
        .enabled(!this.locating)
        .onClick(() => this.onLocate())

        Button({ type: ButtonType.Normal }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.map')).fontSize(15).fontColor([$r('app.color.link')])
            Text('地图选点')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.link'))
          }
        }
        .layoutWeight(1)
        .height(38)
        .borderRadius(ARadius.sm + 2)
        .backgroundColor($r('app.color.tint'))
        .enabled(!this.locating)
        .onClick(() => this.onPickMap())
      }.width('100%')

      if (this.recentLocations.length > 0) {
        Column({ space: 4 }) {
          Text('常用地点')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.recentLocations, (item: MemoLocation, idx: number) => {
              this.chip(
                formatLocationLabel(item),
                formatLocationLabel(this.location) === formatLocationLabel(item),
                () => this.selectRecentLocation(item)
              )
            }, (item: MemoLocation, idx: number) => (item.name || '') + '|' + (item.latitude ?? '') + '|' + idx)
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
      }

      TextInput({ text: this.locationNameDraft, placeholder: '地点名称（可手动填写或修改）' })
        .width('100%')
        .height(38)
        .fontSize(13.5)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.surface_muted'))
        .borderRadius(ARadius.sm + 2)
        .maxLength(LOCATION_NAME_MAX)
        .onChange((text: string) => {
          this.locationNameDraft = text;
          this.applyLocationFieldEdits(text, this.locationAddressDraft);
        })

      TextInput({ text: this.locationAddressDraft, placeholder: '详细地址（可选）' })
        .width('100%')
        .height(38)
        .fontSize(13.5)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.surface_muted'))
        .borderRadius(ARadius.sm + 2)
        .maxLength(LOCATION_ADDRESS_MAX)
        .onChange((text: string) => {
          this.locationAddressDraft = text;
          this.applyLocationFieldEdits(this.locationNameDraft, text);
        })

      if (this.location) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            if (formatLocationSubtitle(this.location)) {
              Text(formatLocationSubtitle(this.location))
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.location.latitude !== undefined && this.location.longitude !== undefined) {
              Text(formatCoordinates(this.location.latitude, this.location.longitude))
                .fontSize(11.5)
                .fontColor($r('app.color.muted'))
                .maxLines(1)
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)

          Button('清除位置', { type: ButtonType.Capsule })
            .fontSize(12)
            .height(28)
            .padding({ left: 10, right: 10 })
            .fontColor($r('app.color.danger'))
            .backgroundColor($r('app.color.danger_bg'))
            .onClick(() => {
              this.locationNameDraft = '';
              this.locationAddressDraft = '';
              this.onClearLocation();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 10 })
  }

  @Builder
  private relationPicker() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        TextInput({ text: this.search, placeholder: '查找要引用的笔记' })
          .fontSize(13.5)
          .height(38)
          .layoutWeight(1)
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.muted'))
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(ARadius.sm + 2)
          .enterKeyType(EnterKeyType.Search)
          .onChange((text: string) => {
            this.search = text;
            this.requestId++;
            this.results = [];
            this.searchStatus = '';
          })
          .onSubmit(() => this.findMemos())
        Button('搜索', { type: ButtonType.Normal })
          .fontSize(13)
          .height(38)
          .padding({ left: 14, right: 14 })
          .borderRadius(ARadius.sm + 2)
          .backgroundColor($r('app.color.accent'))
          .fontColor(Color.White)
          .onClick(() => this.findMemos())
      }.width('100%')
      if (this.searchStatus) {
        Text(this.searchStatus).fontSize(12.5).fontColor($r('app.color.muted')).margin({ bottom: 6 })
      }
      ForEach(this.results, (item: Memo) => {
        Text(item.content)
          .fontColor($r('app.color.ink'))
          .fontSize(13.5)
          .lineHeight(20)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding(11)
          .backgroundColor($r('app.color.paper'))
          .borderRadius(ARadius.md)
          .border({ width: 0.8, color: $r('app.color.line') })
          .onClick(() => {
            this.relations = this.relations.concat([item]);
            this.dirty = true;
            this.panel = '';
          })
      }, (item: Memo) => item.memoId)
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 10 })
  }

  build() {
    Column() {
      this.heading('分类', this.categoryName(), 'category')
      if (this.panel === 'category') {
        this.categoryPicker()
      }
      Divider().color($r('app.color.line'))

      this.heading('标签', this.selectedTags.length ? this.selectedTags.length + ' 个' : '未添加', 'tags')
      if (this.selectedTags.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.selectedTags, (tag: string) => {
            Row({ space: 4 }) {
              Text('#' + tag).fontSize(12.5).fontWeight(FontWeight.Medium).fontColor($r('app.color.link'))
              Text('×').fontSize(14).fontColor($r('app.color.link')).opacity(0.7)
            }
            .height(28)
            .padding({ left: 10, right: 8 })
            .backgroundColor($r('app.color.tint'))
            .borderRadius(ARadius.sm)
            .margin({ right: 6, bottom: 8 })
            .onClick(() => {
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

      this.heading('引用', this.relations.length ? this.relations.length + ' 篇' : '无', 'relations')
      ForEach(this.relations, (item: Memo) => {
        Row({ space: 8 }) {
          Row().width(2.5).height(26).borderRadius(2).backgroundColor($r('app.color.accent'))
          Text(item.content)
            .fontSize(13.5)
            .lineHeight(19)
            .fontColor($r('app.color.ink'))
            .maxLines(2)
            .layoutWeight(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button('×', { type: ButtonType.Circle })
            .width(28)
            .height(28)
            .fontColor($r('app.color.muted'))
            .fontSize(16)
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.relations = this.relations.filter((entry: Memo) => entry.memoId !== item.memoId);
              this.dirty = true;
              this.panel = '';
            })
        }
        .width('100%')
        .padding({ left: 10, right: 6, top: 7, bottom: 7 })
        .backgroundColor($r('app.color.tint'))
        .borderRadius(ARadius.md)
        .margin({ bottom: 8 })
      }, (item: Memo) => item.memoId)
      if (this.panel === 'relations') {
        this.relationPicker()
      }
      Divider().color($r('app.color.line'))

      this.heading('位置', formatLocationLabel(this.location) || '未添加', 'location')
      if (this.panel === 'location') {
        this.locationPicker()
      }
      Divider().color($r('app.color.line'))

      Row({ space: 12 }) {
        Text('来源')
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        TextInput({ text: this.source, placeholder: '可选，粘贴网页链接' })
          .layoutWeight(1)
          .height(38)
          .fontSize(13.5)
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.muted'))
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(ARadius.sm + 2)
          .maxLength(500)
          .type(InputType.URL)
          .onChange((text: string) => {
            this.source = text;
            this.dirty = true;
          })
      }.width('100%').padding({ top: 10, bottom: 10 }).alignItems(VerticalAlign.Center)
      if (this.isPublic) {
        Divider().color($r('app.color.line'))
        Text('这条笔记已公开，持有链接的人也能看到保存后的内容。')
          .fontSize(13)
          .fontColor($r('app.color.amber_fg'))
          .padding({ top: 12, bottom: 14 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14 })
    .width('100%')
    .borderRadius(ARadius.lg)
    .backgroundColor($r('app.color.panel'))
    .border({ width: 0.8, color: $r('app.color.line') })
    .shadow({ radius: 6, color: $r('app.color.shadow'), offsetY: 1.5 })
    .enabled(!this.creatingCategory)
  }
}
