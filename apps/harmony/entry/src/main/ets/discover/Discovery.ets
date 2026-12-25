// The server uses three time bases: local day bounds as timestamps for vector
// search, an ISO half-open interval for reviews, and UTC dates for activity.
export function dayKey(date: Date = new Date()): string {
  return date.getFullYear() + '-' + String(date.getMonth() + 1).padStart(2, '0') +
    '-' + String(date.getDate()).padStart(2, '0')
}

export function midnight(day: string, offset: number = 0): Date {
  const parts = day.split('-')
  return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]) + offset)
}

export function shiftDay(day: string, days: number): string {
  return dayKey(midnight(day, days))
}

export function reviewPath(day: string, today: string): string {
  const value = day > today ? today : day
  return '/spaced-repetition/history?from=' + encodeURIComponent(midnight(value).toISOString()) +
    '&to=' + encodeURIComponent(midnight(value, 1).toISOString()) +
    '&includeDue=' + (value === today ? '1' : '0')
}

export function reviewTime(iso: string): string {
  const time = new Date(iso)
  if (Number.isNaN(time.getTime())) {
    return ''
  }
  return String(time.getHours()).padStart(2, '0') + ':' + String(time.getMinutes()).padStart(2, '0')
}

export function remember(history: string[], value: string): string[] {
  const term = value.trim()
  if (!term) {
    return history
  }
  return [term].concat(history.filter((item: string) => item !== term)).slice(0, 10)
}

export interface VectorRequest {
  query: string
  page: number
  limit: number
  categoryId?: string
  startDate?: number
  endDate?: number
}

export function vectorRequest(term: string, page: number, category: string, start: string, end: string): VectorRequest {
  const body: VectorRequest = { query: term.trim(), page: page, limit: 20 }
  if (category) {
    body.categoryId = category
  }
  if (start) {
    body.startDate = midnight(start).getTime()
  }
  if (end) {
    body.endDate = midnight(end, 1).getTime() - 1
  }
  return body
}

export interface ActivityDay {
  date: string
  count: number
}

export interface ActivityData {
  items: ActivityDay[]
  endDate: string
}

export interface ActivityGrid {
  weeks: ActivityDay[][]
  total: number
  active: number
  maximum: number
}

// Align to the server's last UTC day, even when local time has passed midnight.
export function activityGrid(data: ActivityData): ActivityGrid {
  const end = new Date(data.endDate + 'T00:00:00Z')
  const cursor = new Date(end.getTime())
  cursor.setUTCDate(end.getUTCDate() - 77 - ((end.getUTCDay() + 6) % 7))
  const counts = new Map<string, number>()
  data.items.forEach((item: ActivityDay) => {
    counts.set(item.date, item.count)
  })
  const grid: ActivityGrid = { weeks: [], total: 0, active: 0, maximum: 0 }
  for (let i = 0; i < 12; i++) {
    const week: ActivityDay[] = []
    for (let j = 0; j < 7; j++) {
      const date = cursor > end ? '' : cursor.toISOString().slice(0, 10)
      const count = counts.get(date) ?? 0
      week.push({ date: date, count: count })
      grid.total += count
      grid.active += count > 0 ? 1 : 0
      grid.maximum = Math.max(grid.maximum, count)
      cursor.setUTCDate(cursor.getUTCDate() + 1)
    }
    grid.weeks.push(week)
  }
  return grid
}
