import { fileIo as fs } from '@kit.CoreFileKit'
import { Want } from '@kit.AbilityKit'
import { systemShare } from '@kit.ShareKit'
import { DraftFile, PICK_BATCH } from '../editor/EditorData'
import { importFile, disposeImport, storagePath, isManaged } from '../editor/ImportFiles'

export class Incoming {
  text: string = ''
  files: DraftFile[] = []
  skipped: number = 0
}

// A share is only handed over to an editor. No API calls or account data here.
const queue: Incoming[] = []
let epoch = 0
let chain: Promise<void> = Promise.resolve()

export function peekImport(): Incoming | undefined {
  return queue[0]
}

// Unclaimed shares stay in the OS cache. Only accepted files become durable draft assets.
export function claimFiles(item: Incoming, filesDir: string): void {
  const accepted: DraftFile[] = []
  for (const file of item.files) {
    if (!file.owned || !isManaged(file.uri)) {
      ++item.skipped
      continue
    }
    if (file.uri.startsWith(filesDir + '/')) {
      accepted.push(file)
      continue
    }
    try {
      const destination = storagePath(filesDir, file.name)
      fs.renameSync(file.uri, destination)
      accepted.push(new DraftFile(destination, file.name, file.mime, '', true))
    } catch (_) {
      disposeImport(file)
      ++item.skipped
    }
  }
  item.files = accepted
}

export function finishImport(item: Incoming, accepted: boolean): void {
  if (item !== queue[0]) return
  queue.shift()
  if (!accepted) item.files.forEach(disposeImport)
  AppStorage.setOrCreate('incomingCount', queue.length)
}

export function discardImports(): void {
  ++epoch
  for (const item of queue) item.files.forEach(disposeImport)
  queue.length = 0
  AppStorage.setOrCreate('incomingCount', 0)
}

function value(text?: string): string {
  return typeof text === 'string' ? text.trim() : ''
}

async function readRecords(want: Want): Promise<systemShare.SharedRecord[]> {
  try {
    const records = (await systemShare.getSharedData(want)).getRecords()
    if (records.length) return records
  } catch (_) {
    // Some sendData senders use the basic Want fields instead of ShareKit.
  }
  const content = want.parameters?.['ohos.extra.param.key.content']
  return [{ utd: 'general.plain-text', content: typeof content === 'string' ? content : '', uri: want.uri }]
}

async function receive(want: Want, cacheDir: string, generation: number): Promise<void> {
  const batch = new Incoming()
  const lines: string[] = []
  const uris: string[] = []
  try {
    for (const record of await readRecords(want)) {
      if (generation !== epoch) break
      const content = value(record.content)
      const uri = value(record.uri)
      const url = /^https?:\/\//i.test(uri) ? uri : ''
      const title = value(record.title)
      if (title && (url || content) && title !== content && title !== url) lines.push(title)
      if (content) lines.push(content)
      if (url && url !== content) lines.push(url)
      if (!uri || url || uris.includes(uri)) continue
      if (uris.length >= PICK_BATCH) ++batch.skipped
      else uris.push(uri)
    }
    // Open grants in the same event turn, but keep the sender's attachment order.
    if (generation !== epoch) return
    const copies = await Promise.all(uris.map((uri: string) =>
      importFile(cacheDir, uri).catch((): undefined => undefined)))
    for (const file of copies) {
      if (file) batch.files.push(file)
      else ++batch.skipped
    }
  } catch (_) {
    ++batch.skipped
  }
  if (generation !== epoch) {
    batch.files.forEach(disposeImport)
    return
  }
  batch.text = lines.join('\n')
  queue.push(batch)
  AppStorage.setOrCreate('incomingCount', queue.length)
}

export function receiveShare(want: Want, cacheDir: string): Promise<void> {
  const generation = epoch
  chain = chain.catch(() => {}).then(async () => {
    if (generation === epoch) await receive(want, cacheDir, generation)
  })
  return chain
}
