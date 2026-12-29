import type { media } from '@kit.MediaKit'
import type { audio } from '@kit.AudioKit'
import { api } from './Api'
import { mediaUrl } from './Protocol'
import type { Attachment } from './Models'

export type AudioState = 'idle' | 'loading' | 'playing' | 'paused' | 'error'

export async function createAudioPlayer(): Promise<media.AVPlayer | undefined> {
  if (!canIUse('SystemCapability.Multimedia.Media.Core') ||
    !canIUse('SystemCapability.Multimedia.Media.AVPlayer')) return undefined
  try {
    const kit = await import('@ohos.multimedia.media')
    return await kit.default.createAVPlayer()
  } catch (_) {
    // A native allocation failure cannot be fixed by retrying the attachment URL.
    return undefined
  }
}

async function pauseHints(): Promise<audio.InterruptHint[] | undefined> {
  if (!canIUse('SystemCapability.Multimedia.Audio.Core') ||
    !canIUse('SystemCapability.Multimedia.Audio.Renderer')) return undefined
  try {
    const kit = await import('@ohos.multimedia.audio')
    return [kit.default.InterruptHint.INTERRUPT_HINT_PAUSE, kit.default.InterruptHint.INTERRUPT_HINT_STOP]
  } catch (_) {
    return undefined
  }
}

class InlineAudioPlayer {
  private player?: media.AVPlayer = undefined
  private opQueue: Promise<void> = Promise.resolve()
  private activeId: string = ''
  private state: AudioState = 'idle'
  private token: number = 0
  private boundToken: number = 0
  private boundId: string = ''
  private disposed: boolean = false
  private instanceGen: number = 0
  private retried: boolean = false
  private retrying: boolean = false
  private wantsPlayback: boolean = false

  private background(): boolean {
    return typeof AppStorage.get === 'function' && AppStorage.get<boolean>('appInBackground') === true
  }

  private enqueue(task: () => Promise<void>): Promise<void> {
    const next = this.opQueue.then(task)
    this.opQueue = next.catch(() => {})
    return next
  }

  private publish(id: string, state: AudioState): void {
    this.activeId = id
    this.state = state
    AppStorage.setOrCreate('audio.activeId', id)
    AppStorage.setOrCreate('audio.state', state)
  }

  private async ensurePlayer(): Promise<media.AVPlayer | undefined> {
    if (this.disposed) return undefined
    if (this.player && this.player.state !== 'released') return this.player
    const gen = this.instanceGen
    const player = await createAudioPlayer()
    if (!player) return undefined
    const hints = await pauseHints()
    if (this.disposed || gen !== this.instanceGen) {
      await player.release().catch(() => {})
      return undefined
    }
    this.player = player
    player.on('stateChange', (avState: media.AVPlayerState) => {
      if (this.player !== player) return
      const token = this.boundToken
      const id = this.boundId
      if (token === 0 || token !== this.token || !id || id !== this.activeId) return
      if (avState === 'initialized') {
        this.enqueue(async () => {
          if (this.player !== player || token !== this.token || this.boundToken !== token || this.activeId !== id) return
          if (player.state !== 'initialized') return
          await player.prepare().catch(() => this.handlePlaybackError(token, id))
        }).catch(() => {})
      } else if (avState === 'prepared') {
        this.enqueue(async () => {
          if (this.player !== player || token !== this.token || this.boundToken !== token || this.activeId !== id) return
          if (player.state !== 'prepared' || !this.wantsPlayback || this.background()) return
          await player.play().catch(() => this.handlePlaybackError(token, id))
        }).catch(() => {})
      } else if (avState === 'playing') {
        if (this.wantsPlayback && !this.background()) this.publish(id, 'playing')
        else this.pause()
      } else if (avState === 'paused') {
        this.publish(id, 'paused')
      } else if (avState === 'completed') {
        this.wantsPlayback = false
        this.boundToken = 0
        this.boundId = ''
        this.publish('', 'idle')
        const completedToken = this.token
        this.enqueue(async () => {
          if (this.player !== player || completedToken !== this.token) return
          if (player.state === 'idle' || player.state === 'released') return
          let resetFailed = false
          try {
            await player.reset()
          } catch (_) {
            resetFailed = true
          }
          if (resetFailed || player.state === 'error') {
            await player.release().catch(() => {})
            if (this.player === player) this.player = undefined
          }
        }).catch(() => {})
      } else if (avState === 'error') {
        this.handlePlaybackError(token, id)
      }
    })
    player.on('error', () => {
      if (this.player !== player) return
      const token = this.boundToken
      const id = this.boundId
      if (token === 0 || token !== this.token || !id || id !== this.activeId) return
      this.handlePlaybackError(token, id)
    })
    player.on('audioInterrupt', (info: audio.InterruptEvent) => {
      if (this.player !== player) return
      // Respect the interruption even when its hint enum is unavailable.
      if (!hints || hints.includes(info.hintType)) {
        this.pause()
      }
    })
    return player
  }

  private async prepareCleanPlayer(token: number): Promise<media.AVPlayer | undefined> {
    let player = await this.ensurePlayer()
    if (token !== this.token || !player) return undefined
    if (player.state === 'error') {
      this.boundToken = 0
      this.boundId = ''
      await player.release().catch(() => {})
      if (this.player === player) this.player = undefined
      if (token !== this.token) return undefined
      player = await this.ensurePlayer()
      if (token !== this.token || !player) return undefined
    }
    if (player.state !== 'idle' && player.state !== 'released') {
      this.boundToken = 0
      this.boundId = ''
      let resetFailed = false
      try {
        await player.reset()
      } catch (_) {
        resetFailed = true
      }
      const afterReset: string = player.state
      if (resetFailed || afterReset === 'error' || afterReset === 'released') {
        await player.release().catch(() => {})
        if (this.player === player) this.player = undefined
        if (token !== this.token) return undefined
        player = await this.ensurePlayer()
      }
    }
    if (token !== this.token || !player || this.player !== player) return undefined
    return player
  }

  private handlePlaybackError(token: number, id: string): void {
    if (token === 0 || token !== this.token || !id || this.activeId !== id || this.retrying || this.state === 'error') {
      return
    }
    if (!this.wantsPlayback || this.background()) {
      this.release()
      return
    }
    if (!this.retried) {
      this.retried = true
      this.retrying = true
      this.publish(id, 'loading')
      this.retryWithFreshUrl(token, id)
    } else {
      this.boundToken = 0
      this.boundId = ''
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
        this.boundToken = 0
        this.boundId = ''
        this.publish(id, 'error')
        return
      }
      await this.enqueue(async () => {
        if (token !== this.token) return
        const player = await this.prepareCleanPlayer(token)
        if (token !== this.token) return
        if (!player) {
          this.retrying = false
          this.boundToken = 0
          this.boundId = ''
          this.publish(id, 'error')
          return
        }
        this.retrying = false
        this.boundToken = token
        this.boundId = id
        player.url = fresh
      })
    } catch (_) {
      if (token === this.token) {
        this.retrying = false
        this.boundToken = 0
        this.boundId = ''
        this.publish(id, 'error')
      }
    }
  }

  async toggle(id: string, url: string): Promise<void> {
    if (!id || this.background()) return
    if (id === this.activeId && this.state === 'playing') {
      this.pause()
      return
    }
    if (id === this.activeId && this.state === 'loading') {
      this.stop()
      return
    }
    this.wantsPlayback = true
    if (id === this.activeId && this.state === 'paused') {
      const token = this.token
      await this.enqueue(async () => {
        const player = this.player
        if (!player || token !== this.token || this.boundToken !== token || this.activeId !== id ||
          !this.wantsPlayback || this.background()) return
        if (player.state === 'playing') {
          this.publish(id, 'playing')
          return
        }
        if (player.state === 'paused') {
          try {
            await player.play()
            if (token === this.token && this.activeId === id && this.wantsPlayback && !this.background()) {
              this.publish(id, 'playing')
            }
          } catch (_) {
            this.handlePlaybackError(token, id)
          }
        }
      })
      return
    }
    this.disposed = false
    const token = ++this.token
    this.boundToken = 0
    this.boundId = ''
    this.retried = false
    this.retrying = false
    this.publish(id, 'loading')
    await this.enqueue(async () => {
      if (token !== this.token) return
      try {
        const player = await this.prepareCleanPlayer(token)
        if (token !== this.token) return
        if (!player) {
          this.publish(id, 'error')
          return
        }
        const resolved = mediaUrl(url)
        if (!resolved) {
          this.handlePlaybackError(token, id)
          return
        }
        this.boundToken = token
        this.boundId = id
        player.url = resolved
      } catch (_) {
        if (token === this.token) this.handlePlaybackError(token, id)
      }
    })
  }

  pause(): void {
    this.wantsPlayback = false
    // Revoke creation, prepare and URL refresh work before their callbacks can play.
    if (this.state === 'loading') {
      this.release()
      return
    }
    if (this.state !== 'playing' && this.state !== 'paused' && this.player?.state !== 'playing') return
    const token = this.token
    const id = this.activeId
    if (id) this.publish(id, 'paused')
    this.enqueue(async () => {
      const player = this.player
      if (!player || token !== this.token || this.boundToken !== token) return
      if (player.state === 'playing') {
        await player.pause().catch(() => {})
      }
    }).catch(() => {})
  }

  stop(): void {
    this.wantsPlayback = false
    this.token++
    this.boundToken = 0
    this.boundId = ''
    this.retried = false
    this.retrying = false
    this.publish('', 'idle')
    const stopToken = this.token
    this.enqueue(async () => {
      if (stopToken !== this.token) return
      const player = this.player
      if (!player || player.state === 'idle' || player.state === 'released') return
      this.boundToken = 0
      this.boundId = ''
      let resetFailed = false
      try {
        await player.reset()
      } catch (_) {
        resetFailed = true
      }
      if (resetFailed || player.state === 'error') {
        await player.release().catch(() => {})
        if (this.player === player) this.player = undefined
      }
    }).catch(() => {})
  }

  release(): void {
    this.wantsPlayback = false
    this.token++
    this.instanceGen++
    this.disposed = true
    this.boundToken = 0
    this.boundId = ''
    this.retried = false
    this.retrying = false
    this.publish('', 'idle')
    this.enqueue(async () => {
      const player = this.player
      this.player = undefined
      if (player && player.state !== 'released') {
        await player.release().catch(() => {})
      }
    }).catch(() => {})
  }
}

export const audioPlayer = new InlineAudioPlayer()
