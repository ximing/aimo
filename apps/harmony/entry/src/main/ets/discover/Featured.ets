import { api } from '../core/Api'
import { memCache } from '../core/Cache'
import { dayKey } from './Discovery'

export interface FeaturedNote {
  memoId: string
  content: string
  createdAt: number
  year?: number
}

interface FeaturedList {
  dueCount?: number
  items: FeaturedNote[]
}

// The workspace pre-warms widgets before Highlights appears. Share both the
// pending request and its short-lived result, including when no card is pinned.
export async function featuredNotes(old: boolean, force: boolean = false): Promise<FeaturedNote[]> {
  const epoch = memCache.epoch()
  const day = dayKey()
  const cacheKey = (old ? 'highlights.history' : 'highlights.picks') + '.' + day
  const pendingKey = cacheKey + '.pending'
  const pending = memCache.get<Promise<FeaturedNote[]>>(pendingKey)
  if (pending) return pending
  if (!force) {
    const cached = memCache.get<FeaturedNote[]>(cacheKey)
    if (cached) return cached
  }
  const path = old ? '/insights/on-this-day' : '/insights/daily-recommendations'
  const task = api.get<FeaturedList>(path).then((reply: FeaturedList): FeaturedNote[] => {
    if (!Array.isArray(reply?.items)) throw new Error('推荐数据格式异常')
    if (old && epoch === memCache.epoch() && day === dayKey()) {
      const count = reply.dueCount
      memCache.set<number>('highlights.due.' + day,
        count !== undefined && Number.isSafeInteger(count) && count > 0 ? count : 0, 300000, epoch)
    }
    return reply.items
  })
  memCache.set<Promise<FeaturedNote[]>>(pendingKey, task, 90000, epoch)
  try {
    const notes = await task
    if (epoch === memCache.epoch() && day === dayKey() &&
      memCache.get<Promise<FeaturedNote[]>>(pendingKey) === task) {
      memCache.set<FeaturedNote[]>(cacheKey, notes, 300000, epoch)
    }
    return notes
  } finally {
    if (memCache.get<Promise<FeaturedNote[]>>(pendingKey) === task) {
      memCache.invalidate(pendingKey)
    }
  }
}
