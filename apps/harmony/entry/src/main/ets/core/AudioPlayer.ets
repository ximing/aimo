import { media } from '@kit.MediaKit'
import { audio } from '@kit.AudioKit'
import { api } from './Api'
import { mediaUrl } from './Protocol'
import type { Attachment } from './Models'

export type AudioState = 'idle' | 'loading' | 'playing' | 'paused' | 'error'

class InlineAudioPlayer {
  private player?: media.AVPlayer = undefined
  private creating?: Promise<media.AVPlayer | undefined> = undefined
  private activeId: string = ''
  private state: AudioState = 'idle'
  private token: number = 0
  private retried: boolean = false
  private retrying: boolean = false

  private publish(id: string, state: AudioState): void {
    this.activeId = id
    this.state = state
    AppStorage.setOrCreate('audio.activeId', id)
    AppStorage.setOrCreate('audio.state', state)
  }

  private async ensurePlayer(): Promise<media.AVPlayer | undefined> {
    if (this.player && this.player.state !== 'released') return this.player
    if (this.creating) return this.creating
    if (typeof canIUse === 'function' && !canIUse('SystemCapability.Multimedia.Media.AVPlayer')) {
      return undefined
    }
    const create = (async (): Promise<media.AVPlayer | undefined> => {
      const player = await media.createAVPlayer()
      this.player = player
      player.on('stateChange', (avState: media.AVPlayerState) => {
        if (this.player !== player) return
        const token = this.token
        const id = this.activeId
        if (avState === 'initialized') {
          if (id) player.prepare().catch(() => this.handlePlaybackError(token, id))
        } else if (avState === 'prepared') {
          if (token === this.token && this.activeId === id && id) {
            player.play().catch(() => this.handlePlaybackError(token, id))
          }
        } else if (avState === 'playing') {
          if (token === this.token && this.activeId === id && id) {
            this.publish(id, 'playing')
          }
        } else if (avState === 'paused') {
          if (token === this.token && this.activeId === id && id) {
            this.publish(id, 'paused')
          }
        } else if (avState === 'completed') {
          if (token === this.token && this.activeId === id) {
            this.publish('', 'idle')
          }
        } else if (avState === 'error') {
          this.handlePlaybackError(token, id)
        }
      })
      player.on('error', () => {
        if (this.player !== player) return
        this.handlePlaybackError(this.token, this.activeId)
      })
      player.on('audioInterrupt', (info: audio.InterruptEvent) => {
        if (this.player !== player) return
        if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
          info.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
          this.pause()
        }
      })
      return player
    })()
    this.creating = create
    try {
      return await create
    } finally {
      if (this.creating === create) this.creating = undefined
    }
  }

  private handlePlaybackError(token: number, id: string): void {
    if (token !== this.token || !id || this.activeId !== id || this.retrying || this.state === 'error') {
      return
    }
    if (!this.retried) {
      this.retried = true
      this.retrying = true
      this.publish(id, 'loading')
      this.retryWithFreshUrl(token, id)
    } else {
      this.publish(id, 'error')
    }
  }

  private async retryWithFreshUrl(token: number, id: string): Promise<void> {
    try {
      const current = await api.get<Attachment>('/attachments/' + encodeURIComponent(id))
      if (token !== this.token) return
      const fresh = current?.url ? mediaUrl(current.url) : ''
      if (!fresh) {
        this.retrying = false
        this.publish(id, 'error')
        return
      }
      const player = await this.ensurePlayer()
      if (token !== this.token || !player) return
      if (player.state !== 'idle' && player.state !== 'released') {
        await player.reset()
      }
      if (token !== this.token || this.player !== player) return
      this.retrying = false
      player.url = fresh
    } catch (_) {
      if (token === this.token) {
        this.retrying = false
        this.publish(id, 'error')
      }
    }
  }

  async toggle(id: string, url: string): Promise<void> {
    if (!id) return
    const current = this.player
    if (id === this.activeId && this.state === 'playing') {
      this.pause()
      return
    }
    if (id === this.activeId && current &&
      (this.state === 'paused' || current.state === 'paused' || current.state === 'completed')) {
      try {
        await current.play()
        this.publish(id, 'playing')
      } catch (_) {
        this.handlePlaybackError(this.token, id)
      }
      return
    }
    const token = ++this.token
    this.retried = false
    this.retrying = false
    this.publish(id, 'loading')
    try {
      const player = await this.ensurePlayer()
      if (token !== this.token) return
      if (!player) {
        this.publish(id, 'error')
        return
      }
      if (player.state !== 'idle' && player.state !== 'released') {
        await player.reset()
      }
      if (token !== this.token || this.player !== player) return
      const resolved = mediaUrl(url)
      if (!resolved) {
        this.handlePlaybackError(token, id)
        return
      }
      player.url = resolved
    } catch (_) {
      if (token === this.token) this.handlePlaybackError(token, id)
    }
  }

  pause(): void {
    const player = this.player
    if (!player) return
    if (this.state === 'playing' || player.state === 'playing') {
      player.pause().catch(() => {})
      if (this.activeId) this.publish(this.activeId, 'paused')
    }
  }

  stop(): void {
    this.token++
    this.retried = false
    this.retrying = false
    this.publish('', 'idle')
    const player = this.player
    if (player && player.state !== 'idle' && player.state !== 'released') {
      player.reset().catch(() => {})
    }
  }

  release(): void {
    this.token++
    this.retried = false
    this.retrying = false
    this.publish('', 'idle')
    const player = this.player
    this.player = undefined
    this.creating = undefined
    if (player && player.state !== 'released') {
      player.release().catch(() => {})
    }
  }
}

export const audioPlayer = new InlineAudioPlayer()
