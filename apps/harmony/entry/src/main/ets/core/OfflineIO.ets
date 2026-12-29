import { fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import type { Memo } from './Models'

// These functions only run through TaskPool. No UI state or session data is shared.
@Concurrent
export function readLocalData(path: string): Object | undefined {
  try {
    if (!fs.accessSync(path)) return undefined
    const text = fs.readTextSync(path)
    const limit = path.endsWith('/queue.json') ? 4500000 : 1500102
    if (text.length > limit) throw new Error('超出本机存储上限')
    return JSON.parse(text) as Object
  } catch (_) {
    throw new Error('无法读取本机数据')
  }
}

@Concurrent
export function encodeJournal(data: Object, admitting: boolean): ArrayBuffer {
  const json = JSON.stringify(data)
  // Leave space for receipts, upload IDs and longer status messages on a full legacy queue.
  if (json.length > (admitting ? 4000000 : 4500000)) throw new Error('本机待同步内容过多，请先同步已有笔记')
  return util.TextEncoder.create().encodeInto(json).buffer
}

@Concurrent
export function encodeRecent(rows: Memo[]): ArrayBuffer {
  const serialized: string[] = []
  let length = 2
  for (const row of rows) {
    const json = JSON.stringify(row)
    if (length + json.length + 1 > 1500000) continue
    length += json.length + 1
    serialized.push(json)
  }
  return util.TextEncoder.create().encodeInto('[' + serialized.join(',') + ']').buffer
}
