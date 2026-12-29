import { Memo } from './Models'

export class MemoDataSource implements IDataSource {
  private items: Memo[] = []
  private ids: Set<string> = new Set<string>()
  private listeners: DataChangeListener[] = []

  totalCount(): number {
    return this.items.length
  }

  getData(index: number): Memo {
    return this.items[index]
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener)
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const pos = this.listeners.indexOf(listener)
    if (pos >= 0) {
      this.listeners.splice(pos, 1)
    }
  }

  all(): Memo[] {
    return this.items.slice()
  }

  reload(next: Memo[]): void {
    this.ids.clear()
    this.items = []
    for (const item of next) {
      if (this.ids.has(item.memoId)) continue
      this.ids.add(item.memoId)
      this.items.push(item)
    }
    const snapshot = this.listeners.slice()
    snapshot.forEach((listener: DataChangeListener) => {
      listener.onDataReloaded()
    })
  }

  append(added: Memo[]): void {
    if (!added.length) return
    const snapshot = this.listeners.slice()
    for (const item of added) {
      if (this.ids.has(item.memoId)) continue
      this.ids.add(item.memoId)
      const index = this.items.length
      this.items.push(item)
      snapshot.forEach((listener: DataChangeListener) => {
        listener.onDataAdd(index)
      })
    }
  }

  update(updated: Memo): boolean {
    const index = this.items.findIndex((item: Memo) => item.memoId === updated.memoId)
    if (index < 0) return false
    this.items[index] = updated
    const snapshot = this.listeners.slice()
    snapshot.forEach((listener: DataChangeListener) => {
      listener.onDataChange(index)
    })
    return true
  }

  remove(memoId: string): boolean {
    const index = this.items.findIndex((item: Memo) => item.memoId === memoId)
    if (index < 0) return false
    this.items.splice(index, 1)
    this.ids.delete(memoId)
    const snapshot = this.listeners.slice()
    snapshot.forEach((listener: DataChangeListener) => {
      listener.onDataDelete(index)
    })
    return true
  }
}
