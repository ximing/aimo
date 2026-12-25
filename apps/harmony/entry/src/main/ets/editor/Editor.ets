import { common } from '@kit.AbilityKit';
import { Attachment, Memo, Tag } from '../core/Models';
import { appendRecognized, checkDraft, DraftFile, EditorValues, MAX_FILES } from './EditorData';
import { discardRecording, pickFiles, VoiceCapture } from './EditorMedia';
import { recognizeImage, saveDraft, transcribe } from './EditorRequests';
import { Metadata } from './Metadata';

export class EditorController {
  back: () => void = () => {};
  background: () => void = () => {};
}

@Component
export struct Editor {
  memo?: Memo;
  quote?: Memo;
  mode: string = 'text';
  controller: EditorController = new EditorController();
  onSaved: (memo: Memo) => void = () => {};
  onCancel: () => void = () => {};

  @State private content: string = '';
  @State private isPublic: boolean = false;
  @State private source: string = '';
  @State private categoryId: string = '';
  @State private tags: string[] = [];
  @State private relations: Memo[] = [];
  @State private files: DraftFile[] = [];
  @State private error: string = '';
  @State private progress: string = '';
  @State private dirty: boolean = false;
  @State private saving: boolean = false;
  @State private recording: boolean = false;
  @State private seconds: number = 0;
  @State private recognizing: boolean = false;
  @State private creatingCategory: boolean = false;

  private disposed: boolean = false;
  private confirming: boolean = false;
  private capture: VoiceCapture = new VoiceCapture();
  private starting: boolean = false;
  private clock: number = -1;
  private generation: number = 0;

  aboutToAppear(): void {
    const existing = this.memo;
    if (existing) {
      this.content = existing.content;
      this.isPublic = existing.isPublic || false;
      this.source = existing.source || '';
      this.categoryId = existing.categoryId || '';
      this.tags = (existing.tags || []).map((tag: Tag) => tag.name);
      this.relations = (existing.relations || []).slice();
      this.files = (existing.attachments || []).map((file: Attachment) => DraftFile.existing(file));
    } else if (this.quote) {
      this.relations = [this.quote];
    }
    this.controller.back = () => this.requestExit();
    this.controller.background = () => this.interruptVoice();
    if (this.mode !== 'text') {
      setTimeout(() => {
        if (!this.disposed) {
          this.useTool(this.mode);
        }
      }, 0);
    }
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.generation++;
    this.controller.back = () => {};
    this.controller.background = () => {};
    clearInterval(this.clock);
    if (this.recording) {
      this.capture.finish(false);
    }
    for (const file of this.files) {
      discardRecording(file);
    }
  }

  private busy(): boolean {
    return this.saving || this.creatingCategory || !!this.progress || this.recording;
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async requestExit(): Promise<void> {
    if (this.saving || this.creatingCategory || this.disposed || this.confirming) {
      return;
    }
    if (!this.dirty && !this.busy()) {
      this.onCancel();
      return;
    }
    this.confirming = true;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '放弃这次编辑？',
        message: '未保存的文字和录音将丢失。',
        buttons: [
          { text: '继续编辑', color: $r('app.color.accent') },
          { text: '放弃', color: $r('app.color.danger') }
        ]
      });
      if (!this.disposed && choice.index === 1) {
        this.onCancel();
      }
    } catch {
      // Dismissing the dialog keeps the editor open.
    } finally {
      this.confirming = false;
    }
  }

  private async save(): Promise<void> {
    if (this.busy() || this.confirming || this.disposed) {
      return;
    }
    const draft: EditorValues = {
      content: this.content,
      source: this.source,
      isPublic: this.isPublic,
      categoryId: this.categoryId,
      tags: this.tags,
      relations: this.relations,
      files: this.files
    };
    this.saving = true;
    this.error = '';
    try {
      checkDraft(draft);
      const saved = await saveDraft(draft, this.memo, () => !this.disposed);
      if (!this.disposed) {
        this.onSaved(saved);
      }
    } catch (error) {
      if (!this.disposed) {
        this.error = (error as Error).message || '保存失败，内容已保留，请重试';
      }
    } finally {
      if (!this.disposed) {
        this.saving = false;
      }
    }
  }

  private async useTool(mode: string): Promise<void> {
    if (this.busy() || this.disposed) {
      return;
    }
    const remaining = MAX_FILES - this.files.length;
    if (remaining < 1) {
      this.error = '一篇笔记最多可添加 9 个附件';
      return;
    }
    this.error = '';
    if (mode === 'voice') {
      await this.startVoice();
      return;
    }
    const generation = ++this.generation;
    this.progress = '正在选择附件…';
    try {
      let source = mode;
      if (source === 'ocr') {
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: '提取图片文字',
          message: '所选图片会上传至 Aimo 识别，并作为附件保留。',
          buttons: [
            { text: '拍照', color: $r('app.color.accent') },
            { text: '从相册选择', color: $r('app.color.accent') },
            { text: '取消', color: $r('app.color.muted') }
          ]
        });
        if (this.disposed || choice.index < 0 || choice.index > 1) {
          return;
        }
        source = choice.index === 0 ? 'scan' : 'ocr';
      }
      const selected = await pickFiles(this.context(), source, remaining);
      if (this.disposed || !selected.length) {
        return;
      }
      const added = selected.filter((file: DraftFile) => !this.files.some((old: DraftFile) => old.uri === file.uri));
      if (added.length) {
        this.files = this.files.concat(added);
        this.dirty = true;
      }
      if (mode === 'ocr') {
        const image = this.files.find((file: DraftFile) => file.uri === selected[0].uri);
        this.progress = '';
        if (image) {
          await this.recognize(image);
        }
      }
    } catch (error) {
      if (!this.disposed && !/cancel/i.test((error as Error).message || '')) {
        this.error = '无法读取所选附件，请重新选择或检查授权';
      }
    } finally {
      if (!this.disposed && this.generation === generation) {
        this.progress = '';
      }
    }
  }

  private async startVoice(): Promise<void> {
    this.progress = '准备录音…';
    this.capture = new VoiceCapture();
    this.starting = true;
    try {
      await this.capture.start(this.context(), () => this.starting && !this.disposed, () => this.interruptVoice());
      if (!this.starting || this.disposed) {
        await this.capture.finish(false);
        return;
      }
      this.recording = true;
      const start = Date.now();
      this.seconds = 0;
      this.clock = setInterval(() => {
        this.seconds = Math.floor((Date.now() - start) / 1000);
      }, 1000);
    } catch (error) {
      if (!this.disposed) {
        this.error = (error as Error).message || '无法录音，请检查麦克风权限';
      }
    } finally {
      this.starting = false;
      if (!this.disposed) {
        this.progress = '';
      }
    }
  }

  private interruptVoice(): void {
    this.starting = false;
    if (this.recording) {
      this.stopVoice(true, false);
    }
  }

  private async stopVoice(keep: boolean, convert: boolean): Promise<void> {
    if (!this.recording) {
      return;
    }
    this.recording = false;
    clearInterval(this.clock);
    this.progress = '正在结束录音…';
    const clip = await this.capture.finish(keep);
    if (this.disposed) {
      if (clip) {
        await discardRecording(clip);
      }
      return;
    }
    this.progress = '';
    if (clip) {
      this.files = this.files.concat([clip]);
      this.dirty = true;
      if (convert) {
        await this.recognize(clip);
      }
    } else if (keep) {
      this.error = '录音中断，未能保存本段音频，请重试';
    }
  }

  private async recognize(file: DraftFile): Promise<void> {
    if (this.busy() || this.disposed) {
      return;
    }
    const audio = file.mime.startsWith('audio/');
    const current = ++this.generation;
    const active = (): boolean => !this.disposed && current === this.generation;
    this.recognizing = true;
    this.error = '';
    this.progress = audio ? '正在上传并转写…' : '正在提取图片文字…';
    try {
      const text = audio ? await transcribe(file, active) : await recognizeImage(file, active);
      if (active()) {
        this.content = appendRecognized(this.content, text);
        this.dirty = true;
      }
    } catch (error) {
      if (active()) {
        this.error = (error as Error).message || '识别失败，原附件已保留';
      }
    } finally {
      if (active()) {
        this.progress = '';
        this.recognizing = false;
      }
    }
  }

  private removeFile(file: DraftFile): void {
    this.files = this.files.filter((entry: DraftFile) => entry.key !== file.key);
    this.dirty = true;
    discardRecording(file);
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      Button('取消').fontColor($r('app.color.muted')).fontSize(15).backgroundColor(Color.Transparent)
        .enabled(!this.saving && !this.creatingCategory)
        .onClick(() => this.requestExit())
      Text(this.memo ? '编辑笔记' : '新建笔记')
        .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        .textAlign(TextAlign.Center).layoutWeight(1).maxLines(1)
      Button(this.saving ? '保存中' : '保存').fontSize(15).fontColor(Color.White)
        .backgroundColor($r('app.color.accent')).enabled(!this.busy())
        .onClick(() => this.save())
    }.width('100%').height(58)
  }

  @Builder
  private action(label: string, mode: string) {
    Button(label).fontSize(14).fontColor($r('app.color.link')).backgroundColor($r('app.color.tint'))
      .height(38).padding({ left: 12, right: 12 }).margin({ right: 8, bottom: 8 })
      .onClick(() => this.useTool(mode))
  }

  @Builder
  private statusBar() {
    if (this.error) {
      Row({ space: 8 }) {
        Text(this.error).fontColor($r('app.color.danger')).fontSize(14).layoutWeight(1)
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('关闭').fontSize(13).backgroundColor(Color.Transparent).fontColor($r('app.color.muted'))
          .onClick(() => this.error = '')
      }.width('100%').padding({ left: 10 }).margin({ bottom: 10 })
    }
    if (this.recording) {
      Column({ space: 6 }) {
        Text('正在录音  ' + Math.floor(this.seconds / 60) + ':' + String(this.seconds % 60).padStart(2, '0'))
          .fontColor($r('app.color.danger')).fontSize(15).fontWeight(FontWeight.Medium)
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          Button('结束并转写').fontSize(14).fontColor(Color.White).backgroundColor($r('app.color.link'))
            .margin(4).onClick(() => this.stopVoice(true, true))
          Button('仅保留录音').fontSize(14).fontColor($r('app.color.link')).backgroundColor($r('app.color.tint'))
            .margin(4).onClick(() => this.stopVoice(true, false))
          Button('丢弃').fontSize(14).fontColor($r('app.color.danger')).backgroundColor(Color.Transparent)
            .margin(4).onClick(() => this.stopVoice(false, false))
        }.width('100%')
      }.width('100%').margin({ bottom: 8 })
    } else if (this.progress) {
      Row({ space: 8 }) {
        LoadingProgress().width(18).height(18).color($r('app.color.accent'))
        Text(this.progress).fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
        if (this.recognizing) {
          Button('停止等待').fontSize(14).fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
            .onClick(() => {
              this.generation++;
              this.recognizing = false;
              this.progress = '';
            })
        }
      }.width('100%').padding({ left: 10 }).margin({ bottom: 8 })
    }
  }

  @Builder
  private attachmentRow(file: DraftFile) {
    Row({ space: 6 }) {
      if (file.mime.startsWith('image/')) {
        Image(file.uri).width(46).height(46).objectFit(ImageFit.Cover).borderRadius(9)
      }
      Text(file.name).fontColor($r('app.color.ink')).fontSize(13).layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (file.mime.startsWith('image/') || file.mime.startsWith('audio/')) {
        Button(file.mime.startsWith('audio/') ? '转写' : '识字')
          .fontColor($r('app.color.link')).fontSize(13).backgroundColor($r('app.color.tint'))
          .onClick(() => this.recognize(file))
      }
      Button('移除').fontSize(13).fontColor($r('app.color.muted')).backgroundColor(Color.Transparent)
        .onClick(() => this.removeFile(file))
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .enabled(!this.busy())
  }

  build() {
    Column() {
      this.header()
      this.statusBar()
      Scroll() {
        Column({ space: 12 }) {
          Column() {
            TextArea({ text: this.content, placeholder: '记下此刻的想法…' })
              .width('100%').constraintSize({ minHeight: 164, maxHeight: 380 })
              .padding({ left: 0, right: 0, top: 5, bottom: 8 })
              .fontSize(17).fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted'))
              .backgroundColor(Color.Transparent).enabled(!this.saving)
              .onChange((text: string) => {
                this.content = text;
                this.dirty = true;
              })
            ForEach(this.files, (file: DraftFile) => {
              this.attachmentRow(file)
            }, (file: DraftFile) => file.key)
            Divider().color($r('app.color.line')).margin({ top: 8, bottom: 12 })
            Flex({ wrap: FlexWrap.Wrap }) {
              this.action('相册', 'image')
              this.action('拍摄', 'camera')
              this.action('文件', 'file')
              this.action('录音', 'voice')
              this.action('识字', 'ocr')
            }.width('100%').enabled(!this.busy())
          }.padding({ left: 14, right: 14, top: 12, bottom: 6 }).width('100%')
          .backgroundColor($r('app.color.panel')).borderRadius(16)
          Metadata({
            memoId: this.memo?.memoId || '',
            selectedTags: $tags,
            categoryId: $categoryId,
            relations: $relations,
            source: $source,
            isPublic: $isPublic,
            dirty: $dirty,
            creatingCategory: $creatingCategory
          }).enabled(!this.saving)
        }.width('100%').padding({ bottom: 24 })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
    }.padding({ left: 14, right: 14 })
    .backgroundColor($r('app.color.paper'))
    .width('100%').height('100%')
  }
}
