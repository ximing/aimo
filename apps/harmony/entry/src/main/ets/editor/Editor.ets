import { common } from '@kit.AbilityKit';
import { Attachment, Memo, MemoLocation, Tag } from '../core/Models';
import { appendRecognized, checkDraft, DraftFile, EditorValues, PICK_BATCH } from './EditorData';
import { discardRecording, pickFiles, VoiceCapture } from './EditorMedia';
import { recognizeImage, saveDraft, transcribe } from './EditorRequests';
import { copySelection, disposeImport, thumbnail } from './ImportFiles';
import { DraftStore } from './DraftStore';
import { droppable, dropFiles } from './FileDrop';
import { cloneLocation, formatLocationLabel, formatLocationSubtitle } from './LocationData';
import { locateCurrentPosition, pickLocationOnMap } from './LocationService';
import { Metadata } from './Metadata';
import { ARadius, ASize, fileBadge } from '../design/Tokens';
import { AScroll } from '../design/Scrolling';

export class EditorController {
  save: () => void = () => {};
  appendShare: (text: string, files: DraftFile[]) => boolean = () => false;
  back: () => void = () => {};
  background: () => void = () => {};
}

@Component
export struct Editor {
  uid: string = '';
  recoverId: string = '';
  initialShareText: string = '';
  initialShareFiles: DraftFile[] = [];
  memo?: Memo;
  quote?: Memo;
  mode: string = 'text';
  controller: EditorController = new EditorController();
  onSaved: (memo: Memo) => void = () => {};
  onCancel: () => void = () => {};

  @State @Watch('changed') private content: string = '';
  @State @Watch('changed') private source: string = '';
  @State @Watch('changed') private location: MemoLocation | undefined = undefined;
  @State @Watch('changed') private categoryId: string = '';
  @State @Watch('changed') private tags: string[] = [];
  @State @Watch('changed') private relations: Memo[] = [];
  @State @Watch('changed') private files: DraftFile[] = [];
  @State private error: string = '';
  @State private progress: string = '';
  @State private dirty: boolean = false;
  @State private saving: boolean = false;
  @State private locating: boolean = false;
  @State private recording: boolean = false;
  @State private seconds: number = 0;
  @State private recognizing: boolean = false;
  @State private recognizingKey: string = '';
  @State private creatingCategory: boolean = false;

  @State private localState: string = '';
  @State private dragging: boolean = false;
  @State private conflict: boolean = false;
  @State private loadFailed: boolean = false;
  private store?: DraftStore;
  private closing?: EditorValues;
  private finalizing: boolean = false;
  private timer: number = -1;
  private maxWaitTimer: number = -1;
  private tracking: boolean = false;
  private disposed: boolean = false;
  private confirming: boolean = false;
  private capture: VoiceCapture = new VoiceCapture();
  private starting: boolean = false;
  private clock: number = -1;
  private generation: number = 0;
  private recognizeGeneration: number = 0;
  private locationSeq: number = 0;
  private recognizeLabel: string = '';
  private flushSeq: number = 0;

  aboutToAppear(): void {
    const existing = this.memo;
    if (existing) {
      this.content = existing.content;
      this.source = existing.source || '';
      this.location = cloneLocation(existing.location);
      this.categoryId = existing.categoryId || '';
      this.tags = (existing.tags || []).map((tag: Tag) => tag.name);
      this.relations = (existing.relations || []).slice();
      this.files = (existing.attachments || []).map((file: Attachment) => DraftFile.existing(file));
    } else if (this.quote) {
      this.relations = [this.quote];
    }
    this.controller.back = () => this.requestExit();
    this.controller.save = () => this.save();
    this.controller.background = () => {
      this.flush();
      this.interruptVoice();
    };
    this.controller.appendShare = (text: string, files: DraftFile[]): boolean => this.accept(text, files);
    let restored = false;
    try {
      this.store = new DraftStore(this.context().filesDir, this.uid, this.memo, this.recoverId);
      const recovered = this.store.read(this.memo);
      this.store.claimRecording((clip: DraftFile): boolean => {
        if (this.disposed) return this.store?.appendToClosedDraft(clip) ?? false;
        if (!this.tracking || this.saving) return false;
        this.files = this.files.concat([clip]);
        this.dirty = true;
        this.flush();
        return true;
      });
      if (!recovered && !existing && this.recoverId) throw new Error('未找到可恢复的草稿');
      if (recovered) {
        const draft = recovered.values;
        this.content = draft.content;
        this.source = draft.source;
        this.location = cloneLocation(draft.location);
        this.categoryId = draft.categoryId;
        this.tags = draft.tags;
        this.relations = draft.relations;
        this.files = draft.files;
        this.dirty = true;
        this.localState = !existing && this.recoverId ? '已恢复为私密新笔记' : '已恢复本机草稿';
        this.conflict = recovered.conflict;
        if (recovered.missing) this.error = recovered.missing + ' 个本机附件缺失，请重新添加';
        if (this.quote && !this.relations.some((memo: Memo) => memo.memoId === this.quote?.memoId)) {
          this.relations = this.relations.concat([this.quote]);
        }
        restored = true;
      }
    } catch {
      this.loadFailed = true;
      this.initialShareFiles.forEach((file: DraftFile) => disposeImport(file));
      this.localState = '无法读取本机草稿，请返回重试';
      return;
    }
    this.tracking = true;
    if (this.quote) {
      this.dirty = true;
      this.flush();
    }
    if (this.initialShareText || this.initialShareFiles.length) {
      if (restored) {
        this.confirming = true;
        setTimeout(() => this.confirmShare(), 0);
      } else {
        this.accept(this.initialShareText, this.initialShareFiles);
      }
    } else if (this.mode !== 'text') {
      setTimeout(() => {
        if (!this.disposed) this.useTool(this.mode);
      }, 0);
    }
  }

  aboutToDisappear(): void {
    this.flush();
    if (this.tracking && (this.recording || this.finalizing)) {
      this.closing = this.values();
      this.store?.deferRecording();
    }
    if (this.recording) this.stopVoice(this.tracking, false);
    this.tracking = false;
    this.disposed = true;
    this.generation++;
    this.recognizeGeneration++;
    this.locationSeq++;
    this.controller.back = () => {};
    this.controller.save = () => {};
    this.controller.background = () => {};
    this.controller.appendShare = () => false;
    clearInterval(this.clock);
  }

  private values(): EditorValues {
    const out: EditorValues = {
      content: this.content, source: this.source, isPublic: this.memo?.isPublic === true, categoryId: this.categoryId,
      tags: this.tags, relations: this.relations, files: this.files
    };
    const loc = cloneLocation(this.location);
    if (loc) out.location = loc;
    return out;
  }

  private changed(): void {
    if (!this.tracking || this.disposed || this.saving) return;
    // Invalidate any in-flight acknowledgement immediately, even while debouncing.
    this.flushSeq++;
    if (this.timer !== -1) clearTimeout(this.timer);
    this.localState = '正在保存草稿…';
    if (this.maxWaitTimer === -1) {
      this.maxWaitTimer = setTimeout(() => {
        this.flushAsync();
      }, 2000);
    }
    this.timer = setTimeout(() => {
      this.flushAsync();
    }, 500);
  }

  private cancelFlushTimers(): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    if (this.maxWaitTimer !== -1) clearTimeout(this.maxWaitTimer);
    this.timer = -1;
    this.maxWaitTimer = -1;
  }

  private async flushAsync(): Promise<void> {
    this.cancelFlushTimers();
    if (!this.tracking || !this.dirty || this.saving || this.disposed) return;
    const store = this.store;
    if (!store) {
      this.localState = '草稿未保存，请检查本机空间';
      return;
    }
    const seq = this.flushSeq;
    const snapshot = this.values();
    try {
      await store.writeAsync(snapshot);
      if (!this.disposed && this.tracking && !this.saving && seq === this.flushSeq) {
        this.localState = '草稿已存到本机';
      }
    } catch {
      if (!this.disposed && this.tracking && !this.saving && seq === this.flushSeq) {
        this.localState = '草稿未保存，请检查本机空间';
      }
    }
  }

  private flush(): boolean {
    this.cancelFlushTimers();
    this.flushSeq++;
    if (!this.tracking || !this.dirty || this.saving) return true;
    try {
      if (!this.store) throw new Error('无法保存草稿');
      this.store.write(this.values());
      this.localState = '草稿已存到本机';
      return true;
    } catch {
      this.localState = '草稿未保存，请检查本机空间';
      return false;
    }
  }

  private clearLocal(): void {
    if (!this.tracking) return;
    this.tracking = false;
    this.cancelFlushTimers();
    this.flushSeq++;
    try {
      if (this.store) this.store.clear(this.files);
      else this.files.forEach((file: DraftFile) => disposeImport(file));
    } catch {
      try { this.getUIContext().getPromptAction().showToast({ message: '旧草稿清除失败' }); } catch {}
    }
  }

  private accept(text: string, files: DraftFile[]): boolean {
    if (this.disposed || this.busy() || this.confirming || !this.tracking) return false;
    if (text) this.content += (this.content && !this.content.endsWith('\n') ? '\n' : '') + text;
    if (files.length) this.files = this.files.concat(files);
    this.dirty = true;
    this.flush();
    return true;
  }

  private async confirmShare(): Promise<void> {
    let accepted = false;
    try {
      if (this.disposed) return;
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: '已有一份本机草稿',
        message: '是否把分享内容追加到这份草稿？选择仅恢复时，本次分享内容不会保留。',
        buttons: [
          { text: '仅恢复草稿', color: $r('app.color.muted') },
          { text: '合并到草稿', color: $r('app.color.accent') }
        ]
      });
      this.confirming = false;
      if (result.index === 1) accepted = this.accept(this.initialShareText, this.initialShareFiles);
    } catch {
      // Keep the existing draft on dismissal.
    } finally {
      this.confirming = false;
      if (!accepted) this.initialShareFiles.forEach((file: DraftFile) => disposeImport(file));
    }
  }

  private async handleDrop(event: DragEvent): Promise<void> {
    this.dragging = false;
    if (this.busy() || this.disposed || this.confirming) {
      this.error = '请等待当前操作结束再拖入文件';
      return;
    }
    this.progress = '正在导入文件…';
    try {
      const files = await dropFiles(this.context().filesDir, event);
      this.progress = this.recognizing ? this.recognizeLabel : '';
      if (!this.accept('', files)) files.forEach((file: DraftFile) => disposeImport(file));
    } catch (error) {
      if (!this.disposed) this.error = (error as Error).message || '拖入失败，请改用文件选择器';
    } finally {
      if (!this.disposed) this.progress = this.recognizing ? this.recognizeLabel : '';
    }
  }

  private busy(): boolean {
    return this.loadFailed || this.saving || this.creatingCategory || this.recording || this.locating ||
      (!!this.progress && (!this.recognizing || this.progress !== this.recognizeLabel));
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async requestExit(): Promise<void> {
    if (this.saving || this.creatingCategory || this.disposed || this.confirming) {
      return;
    }
    if (this.loadFailed || (!this.dirty && !this.busy() && !this.recognizing)) {
      this.onCancel();
      return;
    }
    this.confirming = true;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '退出编辑？',
        message: '保留后可在本机继续编辑。正在录制的内容需先结束录音。',
        buttons: [
          { text: '继续编辑', color: $r('app.color.accent') },
          { text: '保留草稿', color: $r('app.color.link') },
          { text: '放弃', color: $r('app.color.danger') }
        ]
      });
      if (!this.disposed && choice.index === 1) {
        if (this.recording || this.starting) {
          this.error = '请先结束录音';
        } else if (this.flush()) {
          this.onCancel();
        }
      } else if (!this.disposed && choice.index === 2) {
        this.clearLocal();
        this.onCancel();
      }
    } catch {
      // Dismissing the dialog keeps the editor open.
    } finally {
      this.confirming = false;
    }
  }

  private async save(): Promise<void> {
    if (this.recognizing) {
      this.error = '正在识别文字，请等待完成或点停止等待后保存';
      return;
    }
    if (this.busy() || this.confirming || this.disposed) {
      return;
    }
    if (this.conflict) {
      this.confirming = true;
      try {
        const result = await this.getUIContext().getPromptAction().showDialog({
          title: '原笔记已更新',
          message: '恢复的草稿基于旧版本。继续保存会覆盖更新后的笔记。',
          buttons: [
            { text: '返回检查', color: $r('app.color.muted') },
            { text: '继续保存', color: $r('app.color.accent') }
          ]
        });
        if (this.disposed || result.index !== 1) return;
      } catch {
        return;
      } finally {
        this.confirming = false;
      }
    }
    const draft = this.values();
    this.flush();
    this.saving = true;
    this.error = '';
    try {
      checkDraft(draft);
      const saved = await saveDraft(draft, this.memo, () => !this.disposed, this.uid,
        () => this.clearLocal(), this.store?.draftId);
      if (!this.disposed) {
        this.clearLocal();
        this.onSaved(saved);
      }
    } catch (error) {
      if (!this.disposed) {
        this.saving = false;
        this.flush();
        this.error = (error as Error).message || '保存失败，内容已保留，请重试';
      }
    } finally {
      if (!this.disposed) {
        this.saving = false;
      }
    }
  }

  private async useTool(mode: string): Promise<void> {
    if (this.busy() || this.disposed || (mode === 'ocr' && this.recognizing)) {
      return;
    }
    this.error = '';
    if (mode === 'voice') {
      await this.startVoice();
      return;
    }
    if (mode === 'location') {
      await this.chooseLocationMode();
      return;
    }
    const generation = ++this.generation;
    this.progress = '正在选择附件…';
    try {
      let source = mode;
      if (source === 'ocr') {
        let index = -1;
        try {
          const choice = await this.getUIContext().getPromptAction().showActionMenu({
            title: '选择识别来源',
            buttons: [
              { text: '拍照', color: $r('app.color.accent') },
              { text: '从相册选择', color: $r('app.color.accent') },
              { text: '选择 PDF 文件', color: $r('app.color.accent') }
            ]
          });
          index = choice.index;
        } catch {
          return;
        }
        if (this.disposed || index < 0 || index > 2) {
          return;
        }
        source = index === 0 ? 'scan' : (index === 1 ? 'ocr' : 'ocr-pdf');
      }
      const selected = await pickFiles(this.context(), source, PICK_BATCH);
      if (this.disposed || !selected.length) {
        return;
      }
      this.progress = '正在保留本机附件…';
      const dir = this.context().filesDir;
      const copies = await Promise.all(selected.map((item: DraftFile) =>
        copySelection(dir, item.uri, item.name, item.mime).catch((): undefined => undefined)));
      const added: DraftFile[] = [];
      for (const copy of copies) {
        if (copy) added.push(copy);
      }
      if (this.disposed) {
        added.forEach((file: DraftFile) => disposeImport(file));
        return;
      }
      if (added.length !== selected.length) this.error = '部分附件无法读取，请检查授权和存储空间';
      if (added.length) {
        this.files = this.files.concat(added);
        this.dirty = true;
        this.flush();
      }
      if (mode === 'ocr') {
        const image = added[0];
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
        this.progress = this.recognizing ? this.recognizeLabel : '';
      }
    }
  }

  private cancelLocation(): void {
    if (!this.locating) return;
    this.locationSeq++;
    this.locating = false;
    this.progress = this.recognizing ? this.recognizeLabel : '';
  }

  private clearLocation(): void {
    if (this.saving || this.disposed) return;
    this.cancelLocation();
    this.location = undefined;
    this.dirty = true;
    this.flush();
  }

  private async chooseLocationMode(): Promise<void> {
    if (this.busy() || this.disposed) {
      return;
    }
    try {
      const choice = this.location ?
        await this.getUIContext().getPromptAction().showActionMenu({
          title: '位置信息',
          buttons: [
            { text: '获取当前位置', color: $r('app.color.accent') },
            { text: '地图选点', color: $r('app.color.accent') },
            { text: '清除位置', color: $r('app.color.danger') }
          ]
        }) :
        await this.getUIContext().getPromptAction().showActionMenu({
          title: '添加位置',
          buttons: [
            { text: '获取当前位置', color: $r('app.color.accent') },
            { text: '地图选点', color: $r('app.color.accent') }
          ]
        });
      if (this.disposed) return;
      if (choice.index === 0) {
        await this.locateCurrent();
      } else if (choice.index === 1) {
        await this.pickOnMap();
      } else if (choice.index === 2 && this.location) {
        this.clearLocation();
      }
    } catch {
      // User dismissed the action menu.
    }
  }

  private async locateCurrent(): Promise<void> {
    if (this.busy() || this.disposed) {
      return;
    }
    const seq = ++this.locationSeq;
    this.locating = true;
    this.error = '';
    this.progress = '正在获取当前位置…';
    try {
      const loc = await locateCurrentPosition(this.context(), () => !this.disposed && seq === this.locationSeq);
      if (!this.disposed && seq === this.locationSeq) {
        this.location = loc;
        this.dirty = true;
        this.flush();
      }
    } catch (error) {
      if (!this.disposed && seq === this.locationSeq) {
        this.error = (error as Error).message || '定位失败，请检查位置权限和定位开关';
      }
    } finally {
      if (!this.disposed && seq === this.locationSeq) {
        this.locating = false;
        this.progress = this.recognizing ? this.recognizeLabel : '';
      }
    }
  }

  private async pickOnMap(): Promise<void> {
    if (this.busy() || this.disposed) {
      return;
    }
    const seq = ++this.locationSeq;
    this.locating = true;
    this.error = '';
    this.progress = '正在打开地图选点…';
    try {
      const picked = await pickLocationOnMap(this.context(), this.location, () => !this.disposed && seq === this.locationSeq);
      if (!this.disposed && seq === this.locationSeq && picked) {
        this.location = picked;
        this.dirty = true;
        this.flush();
      }
    } catch (error) {
      if (!this.disposed && seq === this.locationSeq) {
        this.error = (error as Error).message || '无法打开地图选点，请稍后重试';
      }
    } finally {
      if (!this.disposed && seq === this.locationSeq) {
        this.locating = false;
        this.progress = this.recognizing ? this.recognizeLabel : '';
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
        this.progress = this.recognizing ? this.recognizeLabel : '';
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
    this.finalizing = true;
    const clip = await this.capture.finish(keep);
    this.finalizing = false;
    if (this.disposed) {
      // A reopened editor may now own this draft. Never restore a stale snapshot over it.
      if (this.closing && this.store) {
        try {
          if (this.store.finishRecording(clip, this.closing)) return;
        } catch {}
      }
      if (clip) await discardRecording(clip);
      return;
    }
    this.progress = this.recognizing ? this.recognizeLabel : '';
    if (clip) {
      this.files = this.files.concat([clip]);
      this.dirty = true;
      this.flush();
      if (convert) {
        await this.recognize(clip);
      }
    } else if (keep) {
      this.error = '录音中断，未能保存本段音频，请重试';
    }
  }

  private async recognize(file: DraftFile): Promise<void> {
    if (this.busy() || this.recognizing || this.disposed) {
      return;
    }
    const audio = file.mime.startsWith('audio/');
    const pdf = file.mime === 'application/pdf';
    const current = ++this.recognizeGeneration;
    const active = (): boolean => !this.disposed && current === this.recognizeGeneration;
    const label = audio ? '正在上传并转写…' : (pdf ? '正在提取 PDF 文字…' : '正在提取图片文字…');
    this.recognizing = true;
    this.recognizingKey = file.key;
    this.recognizeLabel = label;
    this.error = '';
    this.progress = label;
    try {
      const text = audio ? await transcribe(file, active) : await recognizeImage(file, active);
      if (active() && this.files.some((entry: DraftFile) => entry.key === file.key)) {
        this.content = appendRecognized(this.content, text);
        this.dirty = true;
      }
    } catch (error) {
      if (active()) {
        this.error = (error as Error).message || '识别失败，原附件已保留';
      }
    } finally {
      if (active()) {
        this.recognizing = false;
        this.recognizingKey = '';
        this.recognizeLabel = '';
        if (this.progress === label) {
          this.progress = '';
        }
        this.flush();
      }
    }
  }

  private removeFile(file: DraftFile): void {
    if (this.recognizing && this.recognizingKey === file.key) {
      this.recognizeGeneration++;
      this.recognizing = false;
      this.recognizingKey = '';
      this.recognizeLabel = '';
      this.progress = '';
    }
    this.files = this.files.filter((entry: DraftFile) => entry.key !== file.key);
    this.dirty = true;
    if (this.flush()) disposeImport(file);
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      Button('取消', { type: ButtonType.Normal })
        .fontColor($r('app.color.ink_secondary'))
        .fontSize(15)
        .height(38)
        .padding({ left: 8, right: 8 })
        .borderRadius(ARadius.sm)
        .backgroundColor(Color.Transparent)
        .enabled(!this.saving && !this.creatingCategory)
        .onClick(() => this.requestExit())

      Column({ space: 1 }) {
        Text(this.memo ? '编辑笔记' : '新建笔记')
          .fontSize(16.5)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        if (this.dragging || this.conflict || this.localState) {
          Text(this.dragging ? '松开即可添加文件' : this.conflict ? '原笔记已有更新，请核对草稿' : this.localState)
            .fontSize(11)
            .fontColor(this.dragging ? $r('app.color.link') :
              this.conflict || this.loadFailed || this.localState.includes('未保存')
                ? $r('app.color.danger') : $r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Center)

      Button({ type: ButtonType.Capsule }) {
        Row({ space: 5 }) {
          if (this.saving) {
            LoadingProgress().width(15).height(15).color(Color.White)
          }
          Text(this.saving ? '保存中' : '保存')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
        }
      }
      .height(34)
      .padding({ left: 15, right: 15 })
      .backgroundColor($r('app.color.accent'))
      .enabled(!this.busy())
      .onClick(() => this.save())
    }
    .width('100%')
    .height(ASize.header)
    .padding({ left: 8, right: 14 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private action(glyph: Resource, label: string, mode: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        SymbolGlyph(glyph).fontSize(16).fontColor([$r('app.color.ink_secondary')])
        Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink_secondary'))
      }
    }
    .height(34)
    .padding({ left: 11, right: 12 })
    .borderRadius(ARadius.sm + 2)
    .backgroundColor($r('app.color.surface_muted'))
    .stateStyles({
      pressed: {
        .backgroundColor($r('app.color.tint'))
      }
    })
    .onClick(() => this.useTool(mode))
    .enabled(!(mode === 'ocr' && this.recognizing))
  }

  @Builder
  private statusBar() {
    if (this.error) {
      Row({ space: 8 }) {
        Text(this.error)
          .fontColor($r('app.color.danger'))
          .fontSize(13)
          .lineHeight(19)
          .layoutWeight(1)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('×', { type: ButtonType.Circle })
          .width(28)
          .height(28)
          .fontSize(16)
          .backgroundColor(Color.Transparent)
          .fontColor($r('app.color.danger'))
          .onClick(() => this.error = '')
      }
      .width('100%')
      .padding({ left: 12, right: 6, top: 8, bottom: 8 })
      .margin({ bottom: 10 })
      .backgroundColor($r('app.color.danger_bg'))
      .borderRadius(ARadius.md)
    }
    if (this.recording) {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Row()
            .width(10)
            .height(10)
            .borderRadius(5)
            .backgroundColor($r('app.color.danger'))
          Text('正在录音')
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.danger'))
          Blank()
          Text(String(Math.floor(this.seconds / 60)).padStart(2, '0') + ':' + String(this.seconds % 60).padStart(2, '0'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
        }.width('100%').alignItems(VerticalAlign.Center)

        Row({ space: 8 }) {
          Button('结束并转写', { type: ButtonType.Capsule })
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .height(36)
            .layoutWeight(1)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent'))
            .onClick(() => this.stopVoice(true, true))
          Button('仅保留', { type: ButtonType.Capsule })
            .fontSize(13.5)
            .height(36)
            .padding({ left: 14, right: 14 })
            .fontColor($r('app.color.link'))
            .backgroundColor($r('app.color.tint'))
            .onClick(() => this.stopVoice(true, false))
          Button('丢弃', { type: ButtonType.Capsule })
            .fontSize(13.5)
            .height(36)
            .padding({ left: 12, right: 12 })
            .fontColor($r('app.color.danger'))
            .backgroundColor($r('app.color.danger_bg'))
            .onClick(() => this.stopVoice(false, false))
        }.width('100%')
      }
      .width('100%')
      .padding(14)
      .margin({ bottom: 10 })
      .backgroundColor($r('app.color.panel'))
      .borderRadius(ARadius.lg)
      .border({ width: 1, color: $r('app.color.danger') })
      .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 2 })
    } else if (this.progress) {
      Row({ space: 10 }) {
        LoadingProgress().width(18).height(18).color($r('app.color.accent'))
        Text(this.progress).fontSize(13.5).fontColor($r('app.color.ink_secondary')).layoutWeight(1)
        if (this.locating) {
          Button('取消定位', { type: ButtonType.Capsule })
            .fontSize(12.5)
            .height(28)
            .padding({ left: 11, right: 11 })
            .fontColor($r('app.color.link'))
            .backgroundColor($r('app.color.panel'))
            .onClick(() => this.cancelLocation())
        } else if (this.recognizing && this.progress === this.recognizeLabel) {
          Button('停止等待', { type: ButtonType.Capsule })
            .fontSize(12.5)
            .height(28)
            .padding({ left: 11, right: 11 })
            .fontColor($r('app.color.link'))
            .backgroundColor($r('app.color.panel'))
            .onClick(() => {
              this.recognizeGeneration++;
              this.recognizing = false;
              this.recognizingKey = '';
              this.recognizeLabel = '';
              this.progress = '';
            })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 10, top: 9, bottom: 9 })
      .margin({ bottom: 10 })
      .backgroundColor($r('app.color.tint'))
      .borderRadius(ARadius.md)
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  private attachmentRow(file: DraftFile) {
    Row({ space: 10 }) {
      if (file.mime.startsWith('image/')) {
        Image(thumbnail(file))
          .width(44)
          .height(44)
          .objectFit(ImageFit.Cover)
          .borderRadius(ARadius.sm)
          .backgroundColor($r('app.color.surface_muted'))
      } else if (file.mime.startsWith('audio/')) {
        Stack() {
          SymbolGlyph($r('sys.symbol.mic')).fontSize(18).fontColor([$r('app.color.link')])
        }
        .width(44)
        .height(44)
        .borderRadius(ARadius.sm)
        .backgroundColor($r('app.color.tint'))
      } else if (file.mime.startsWith('video/')) {
        Stack() {
          SymbolGlyph($r('sys.symbol.play_fill')).fontSize(18).fontColor([$r('app.color.link')])
        }
        .width(44)
        .height(44)
        .borderRadius(ARadius.sm)
        .backgroundColor($r('app.color.tint'))
      } else {
        Stack() {
          Text(fileBadge(file.mime, file.name))
            .fontSize(10.5)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.link'))
        }
        .width(44)
        .height(44)
        .borderRadius(ARadius.sm)
        .backgroundColor($r('app.color.surface_muted'))
      }

      Text(file.name)
        .fontColor($r('app.color.ink'))
        .fontSize(13.5)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (file.mime.startsWith('image/') || file.mime === 'application/pdf' || file.mime.startsWith('audio/')) {
        Button(file.mime.startsWith('audio/') ? '转写' : '识字', { type: ButtonType.Capsule })
          .fontColor($r('app.color.link'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .height(28)
          .padding({ left: 11, right: 11 })
          .backgroundColor($r('app.color.tint'))
          .enabled(!this.busy() && !this.recognizing)
          .onClick(() => this.recognize(file))
      }
      Button('×', { type: ButtonType.Circle })
        .width(30)
        .height(30)
        .fontSize(17)
        .fontColor($r('app.color.muted'))
        .backgroundColor(Color.Transparent)
        .accessibilityText('移除 ' + file.name)
        .enabled(!file.uploading)
        .onClick(() => this.removeFile(file))
    }
    .width('100%')
    .padding({ left: 8, right: 6, top: 6, bottom: 6 })
    .backgroundColor($r('app.color.paper'))
    .borderRadius(ARadius.md)
    .enabled(!this.busy())
  }

  build() {
    Column() {
      this.header()
      Divider().color($r('app.color.line'))
      Scroll() {
        Column({ space: 12 }) {
          this.statusBar()
          Column({ space: 10 }) {
            TextArea({ text: this.content, placeholder: '记下此刻的想法…' })
              .width('100%')
              .constraintSize({ minHeight: 168, maxHeight: 380 })
              .padding({ left: 2, right: 2, top: 6, bottom: 8 })
              .fontSize(16)
              .lineHeight(26)
              .fontColor($r('app.color.ink'))
              .placeholderColor($r('app.color.muted'))
              .caretColor($r('app.color.accent'))
              .backgroundColor(Color.Transparent)
              .enabled(!this.saving)
              .onChange((text: string) => {
                this.content = text;
                this.dirty = true;
              })

            if (this.files.length > 0) {
              Column({ space: 6 }) {
                ForEach(this.files, (file: DraftFile) => {
                  this.attachmentRow(file)
                }, (file: DraftFile) => file.key)
              }.width('100%')
            }

            if (this.location) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.local'))
                  .fontSize(16)
                  .fontColor([$r('app.color.accent')])
                Column({ space: 2 }) {
                  Text(formatLocationLabel(this.location))
                    .fontSize(13.5)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (formatLocationSubtitle(this.location)) {
                    Text(formatLocationSubtitle(this.location))
                      .fontSize(11.5)
                      .fontColor($r('app.color.muted'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .onClick(() => this.pickOnMap())
                Button('×', { type: ButtonType.Circle })
                  .width(28)
                  .height(28)
                  .fontSize(16)
                  .fontColor($r('app.color.muted'))
                  .backgroundColor(Color.Transparent)
                  .accessibilityText('清除位置')
                  .enabled(!this.saving)
                  .onClick(() => this.clearLocation())
              }
              .width('100%')
              .padding({ left: 10, right: 6, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.tint'))
              .borderRadius(ARadius.md)
              .alignItems(VerticalAlign.Center)
            }

            Divider().color($r('app.color.line'))

            Scroll() {
              Row({ space: 8 }) {
                this.action($r('sys.symbol.picture'), '相册', 'image')
                this.action($r('sys.symbol.camera'), '拍摄', 'camera')
                this.action($r('sys.symbol.paperclip'), '文件', 'file')
                this.action($r('sys.symbol.mic'), '录音', 'voice')
                this.action($r('sys.symbol.character_viewfinder'), '识字', 'ocr')
                this.action($r('sys.symbol.local'), this.location ? '改位置' : '位置', 'location')
              }.padding({ top: 2, bottom: 2 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .edgeEffect(AScroll.edge, AScroll.nested)
            .width('100%')
            .enabled(!this.busy())
          }
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .width('100%')
          .backgroundColor($r('app.color.panel'))
          .borderRadius(ARadius.lg)
          .border({
            width: this.dragging ? 1.5 : 0.8,
            color: this.dragging ? $r('app.color.accent') : $r('app.color.line')
          })
          .shadow({ radius: 6, color: $r('app.color.shadow'), offsetY: 1.5 })

          Metadata({
            memoId: this.memo?.memoId || '',
            selectedTags: $tags,
            categoryId: $categoryId,
            relations: $relations,
            source: $source,
            location: $location,
            isPublic: this.memo?.isPublic === true,
            dirty: $dirty,
            creatingCategory: $creatingCategory,
            locating: this.locating,
            onLocate: () => this.locateCurrent(),
            onPickMap: () => this.pickOnMap(),
            onOverrideLocation: () => this.cancelLocation(),
            onClearLocation: () => this.clearLocation()
          }).enabled(!this.saving)
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .padding({ left: 14, right: 14, top: 12, bottom: 32 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(AScroll.edge, AScroll.page)
      .enabled(!this.loadFailed)
    }
    .backgroundColor($r('app.color.paper'))
    .width('100%')
    .height('100%')
    .allowDrop(droppable)
    .onDragEnter(() => { this.dragging = true; })
    .onDragLeave(() => { this.dragging = false; })
    .onDrop((event: DragEvent) => this.handleDrop(event))
  }
}
