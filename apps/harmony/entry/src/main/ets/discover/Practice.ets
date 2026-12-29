import { api } from '../core/Api'
import { memCache } from '../core/Cache'
import { Memo, Attachment } from '../core/Models'
import { AttachmentView } from '../components/AttachmentView'
import { audioPlayer } from '../core/AudioPlayer'
import { ARadius } from '../design/Tokens'

interface DueCard {
  cardId: string
  memoId: string
  nextReviewAt: string
}

interface DueList {
  cards: DueCard[]
  totalDue: number
}

interface Grade {
  quality: string
  expectedNextReviewAt: string
}

interface ReviewReply {
  card: DueCard
}

// Never use the server's truncated preview as an answer.
export function recallPrompt(note: Memo): string {
  const text = note.content.trim()
  const first = text.split('\n')[0].trim()
  if (first && first.length < text.length && first.length <= 60) return first
  const tag = note.tags?.[0]?.name
  if (tag) return '关于「' + tag + '」，当时记下了什么？'
  if (!text) return '还记得这份附件里的内容吗？'
  if (text.length < 5) return '试着想起当天的这条短记'
  return '「' + text.slice(0, Math.min(16, Math.floor(text.length / 3))) + '…」后面写了什么？'
}

@Component
export struct Practice {
  uid: string = ''
  onClose: () => void = () => {}
  onMedia?: (files: Attachment[], index: number) => void
  onGraded: () => void = () => {}
  @State private cards: DueCard[] = []
  @State private index: number = 0
  @State private done: number = 0
  @State private more: number = 0
  @State private revealed: boolean = false
  @State private loading: boolean = true
  @State private submitting: boolean = false
  @State private failure: string = ''
  @State private note: Memo | undefined = undefined
  private session: number = -1
  private request: number = 0
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.session = memCache.epoch()
    this.load(true)
  }

  aboutToDisappear(): void {
    this.request++
    this.session = -1
    audioPlayer.pause()
  }

  private active(request: number): boolean {
    return this.session === memCache.epoch() && memCache.isOwner(this.uid) && request === this.request
  }

  private async load(reset: boolean): Promise<void> {
    const request = ++this.request
    if (!this.active(request)) return
    this.failure = ''
    this.loading = true
    this.note = undefined
    this.revealed = false
    audioPlayer.pause()
    try {
      if (reset) {
        const result = await api.get<DueList>('/spaced-repetition/due')
        if (!this.active(request)) return
        this.cards = result.cards
        this.more = Math.max(0, result.totalDue - result.cards.length)
        this.index = 0
        this.done = 0
      }
      if (this.index < this.cards.length) {
        const id = this.cards[this.index].memoId
        const memo = await api.get<Memo>('/memos/' + encodeURIComponent(id))
        if (!this.active(request)) return
        if (memo.uid !== this.uid || memo.memoId !== id) throw new Error('笔记不匹配')
        this.note = memo
      }
    } catch (_) {
      if (this.active(request)) this.failure = '暂时无法读取待复习笔记，请检查网络后重试。'
    } finally {
      if (this.active(request)) this.loading = false
    }
  }

  private async grade(quality: string): Promise<void> {
    const request = this.request
    if (!this.active(request) || this.loading || this.submitting || this.failure ||
      !this.note || (!this.revealed && quality !== 'skip')) return
    const current = this.cards[this.index]
    if (!current || current.memoId !== this.note.memoId) return
    this.submitting = true
    try {
      if (quality !== 'skip') {
        const grade: Grade = { quality: quality, expectedNextReviewAt: current.nextReviewAt }
        const result = await api.post<ReviewReply>(
          '/spaced-repetition/cards/' + encodeURIComponent(current.cardId) + '/review', grade)
        if (!this.active(request)) return
        if (result.card?.cardId !== current.cardId) throw new Error('复习结果不匹配')
        this.done++
        memCache.invalidate('reviews.')
        this.onGraded()
      }
      this.submitting = false
      this.index++
      this.load(false)
    } catch (_) {
      if (!this.active(request)) return
      this.submitting = false
      memCache.invalidate('reviews.')
      this.failure = '评分结果未确认。请重新获取到期卡片，避免重复评分。'
    }
  }

  private flip(): void {
    if (this.revealed || this.submitting) return
    this.revealed = true
    this.scroller.scrollEdge(Edge.Top)
  }

  @Builder
  private rating(label: string, quality: string) {
    Button(label, { type: ButtonType.Capsule })
      .layoutWeight(1).height(44).fontSize(14).padding({ left: 3, right: 3 })
      .fontColor(quality === 'forgot' ? $r('app.color.danger') : $r('app.color.ink'))
      .backgroundColor(quality === 'mastered' ? $r('app.color.tint') : $r('app.color.panel'))
      .enabled(!this.submitting)
      .onClick(() => this.grade(quality))
  }

  @Builder
  private reader(memo: Memo) {
    Row() {
      Text('第 ' + (this.index + 1) + ' / ' + this.cards.length + ' 张')
        .fontSize(14).fontColor($r('app.color.muted'))
      Blank()
      Button('跳过', { type: ButtonType.Normal }).backgroundColor(Color.Transparent)
        .fontColor($r('app.color.ink_secondary')).height(38).fontSize(14)
        .enabled(!this.submitting).onClick(() => this.grade('skip'))
    }.width('100%')
    Progress({ value: this.index, total: this.cards.length, type: ProgressType.Linear })
      .width('100%').color($r('app.color.accent'))
    Scroll(this.scroller) {
      Column({ space: 18 }) {
        Text(new Date(memo.createdAt).toLocaleDateString() + (this.revealed ? '  ·  原笔记' : '  ·  回想一下'))
          .fontSize(13).fontColor($r('app.color.muted'))
        Text(this.revealed ? memo.content || '附件笔记' : recallPrompt(memo))
          .width('100%').fontSize(this.revealed ? 17 : 22).lineHeight(this.revealed ? 29 : 34)
          .fontWeight(this.revealed ? FontWeight.Regular : FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        if (this.revealed && memo.attachments && memo.attachments.length) {
          AttachmentView({ files: memo.attachments, compact: false,
            onSelect: (files: Attachment[], i: number) => this.onMedia?.(files, i) })
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(22)
    }
    .layoutWeight(1).width('100%').align(Alignment.TopStart)
    .borderRadius(ARadius.lg).backgroundColor($r('app.color.panel'))
    .onClick(() => this.flip())
    .parallelGesture(PanGesture({ direction: PanDirection.Horizontal, distance: 32 })
      .onActionEnd((event: GestureEvent) => {
        if (this.revealed && Math.abs(event.offsetX) > 80 && Math.abs(event.offsetX) > 2 * Math.abs(event.offsetY)) {
          this.grade(event.offsetX > 0 ? 'remembered' : 'forgot')
        }
      }))
    if (this.revealed) {
      Text(this.submitting ? '正在同步评分…' : '左滑忘记，右滑记住')
        .fontSize(12).fontColor($r('app.color.muted'))
      Row({ space: 6 }) {
        this.rating('忘记', 'forgot')
        this.rating('模糊', 'fuzzy')
        this.rating('记住', 'remembered')
        this.rating('掌握', 'mastered')
      }.width('100%')
    } else {
      Button('翻面看原文').width('100%').height(46)
        .backgroundColor($r('app.color.accent')).onClick(() => this.flip())
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.loading) {
        LoadingProgress().width(32).height(32).color($r('app.color.accent'))
      } else if (this.failure) {
        Text(this.failure).fontSize(16).fontColor($r('app.color.ink'))
        Button('重新获取').backgroundColor($r('app.color.accent')).onClick(() => this.load(true))
      } else if (this.note) {
        this.reader(this.note)
      } else {
        Text(this.cards.length ? '本轮已复习 ' + this.done + ' 张' : '暂无到期卡片')
          .fontWeight(FontWeight.Medium).fontSize(22).fontColor($r('app.color.ink'))
        if (this.index > this.done) {
          Text('跳过的 ' + (this.index - this.done) + ' 张将保留原计划').fontColor($r('app.color.muted'))
        }
        if (this.more && this.done) {
          Button('继续复习').backgroundColor($r('app.color.accent')).onClick(() => this.load(true))
        }
        Button('返回复习记录').backgroundColor($r('app.color.panel')).fontColor($r('app.color.ink'))
          .onClick(() => this.onClose())
      }
    }.width('100%').height('100%').padding(16).justifyContent(FlexAlign.Center)
  }
}
