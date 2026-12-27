interface CacheEntry {
  value: Object
  expiresAt: number
}

export class MemCache {
  private owner: string = ''
  private store: Map<string, CacheEntry> = new Map()

  setOwner(uid: string): void {
    if (uid !== this.owner) {
      this.store.clear()
      this.owner = uid
    }
  }

  get<T>(key: string): T | undefined {
    const entry = this.store.get(key)
    if (!entry) return undefined
    if (Date.now() < entry.expiresAt) return entry.value as T
    this.store.delete(key)
    return undefined
  }

  set<T>(key: string, value: T, ttlMs: number): void {
    if (ttlMs <= 0 || value === undefined || value === null) {
      this.store.delete(key)
      return
    }
    this.store.set(key, { value: value as Object, expiresAt: Date.now() + ttlMs })
  }

  invalidate(prefix: string): void {
    const keys: string[] = []
    this.store.forEach((_value: CacheEntry, key: string) => {
      if (key.startsWith(prefix)) keys.push(key)
    })
    for (const key of keys) this.store.delete(key)
  }

  clear(): void {
    this.store.clear()
    this.owner = ''
  }
}

export const memCache = new MemCache()
