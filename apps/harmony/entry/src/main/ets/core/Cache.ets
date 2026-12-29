interface CacheEntry {
  value: Object
  expiresAt: number
}

// Includes short-lived promises shared between consumers of the same endpoint.
const MAX_CACHE_ENTRIES = 48

export class MemCache {
  private owner: string = ''
  private generation: number = 0
  private store: Map<string, CacheEntry> = new Map()

  setOwner(uid: string): void {
    if (uid !== this.owner) {
      this.clear()
      this.owner = uid
    }
  }

  isOwner(uid: string): boolean {
    return !!uid && this.owner === uid
  }

  // A logout followed by login to the same account must also invalidate old work.
  epoch(): number {
    return this.generation
  }

  get<T>(key: string): T | undefined {
    const entry = this.store.get(key)
    if (!entry) return undefined
    this.store.delete(key)
    if (Date.now() >= entry.expiresAt) return undefined
    this.store.set(key, entry)
    return entry.value as T
  }

  set<T>(key: string, value: T, ttlMs: number, epoch: number = this.generation): void {
    if (epoch !== this.generation) return
    this.store.delete(key)
    if (ttlMs <= 0 || value === undefined || value === null) return
    const now = Date.now()
    this.store.forEach((item: CacheEntry, name: string) => {
      if (item.expiresAt <= now) this.store.delete(name)
    })
    if (this.store.size >= MAX_CACHE_ENTRIES) {
      for (const oldest of this.store.keys()) {
        this.store.delete(oldest)
        break
      }
    }
    this.store.set(key, { value: value as Object, expiresAt: now + ttlMs })
  }

  invalidate(prefix: string): void {
    this.store.forEach((_value: CacheEntry, key: string) => {
      if (key.startsWith(prefix)) this.store.delete(key)
    })
  }

  clear(): void {
    this.generation++
    this.store.clear()
    this.owner = ''
  }
}

export const memCache = new MemCache()
