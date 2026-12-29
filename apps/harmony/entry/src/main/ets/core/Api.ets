import { rcp } from '@kit.RemoteCommunicationKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { asset } from '@kit.AssetStoreKit'
import { BusinessError } from '@kit.BasicServicesKit'
import type { User } from './Models'
import { BASE_URL, decode } from './Protocol'

export class Unreachable extends Error {
  constructor() { super('无法连接 Aimo，请检查网络后重试') }
}

export class RequestCanceled extends Error {
  constructor() { super('已取消') }
}

export interface DownloadHandle {
  promise: Promise<number>
  cancel: () => void
}

const NETWORK_RCP_CODES: number[] = [
  1007900005, 1007900006, 1007900007, 1007900028, 1007900052,
  1007900055, 1007900056, 1007900065, 1007900092, 1007900986
]

const TLS_RCP_CODES: number[] = [
  1007900035, 1007900058, 1007900059, 1007900060, 1007900077, 1007900090
]

export function classifyRcpError(err: Object): Error {
  const code = err ? (err as BusinessError).code : undefined
  if (code === 1007900992) return new RequestCanceled()
  if (typeof code !== 'number' || NETWORK_RCP_CODES.includes(code)) return new Unreachable()
  if (TLS_RCP_CODES.includes(code)) return new Error('安全连接校验失败，请检查网络或系统时间')
  return new Error('网络请求失败，请稍后重试')
}

interface BoundSession {
  token: string
  user: User
}

export interface StoredSession {
  token: string
  uid: string
}

export type StoredSessionState = 'authenticated' | 'signed_out' | 'unavailable'

export interface StoredSessionResult {
  state: StoredSessionState
  session?: StoredSession
}

const SIGNED_OUT_FILE = 'session-signed-out'

function key(): asset.AssetMap {
  const attrs: asset.AssetMap = new Map()
  // An ASCII-only alias avoids depending on the text codec before we have a session.
  const name = 'aimo.session'
  const alias = new Uint8Array(name.length)
  for (let i = 0; i < name.length; i++) alias[i] = name.charCodeAt(i)
  attrs.set(asset.Tag.ALIAS, alias)
  return attrs
}

export function isSessionSignedOut(filesDir: string): boolean {
  if (!filesDir) return false
  try {
    return fs.accessSync(filesDir + '/' + SIGNED_OUT_FILE)
  } catch (_) {
    return false
  }
}

function storedIdentity(records: asset.AssetMap[]): StoredSessionResult {
  if (!Array.isArray(records) || !records.length || !(records[0] instanceof Map)) return { state: 'signed_out' }
  const secret = records[0].get(asset.Tag.SECRET)
  if (!(secret instanceof Uint8Array) || !secret.length) return { state: 'signed_out' }
  const saved = util.TextDecoder.create().decodeToString(secret)
  if (saved.startsWith('{')) {
    const parsed = JSON.parse(saved) as BoundSession
    if (!parsed.token || !parsed.user?.uid) return { state: 'signed_out' }
    return { state: 'authenticated', session: { token: parsed.token, uid: parsed.user.uid } }
  }
  return saved ? { state: 'authenticated', session: { token: saved, uid: '' } } : { state: 'signed_out' }
}

function lookup(): asset.AssetMap {
  const query = key()
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  return query
}

// Form creation must return its first frame synchronously. Never show a cached
// preview when the key store cannot verify the current account.
export function readStoredSessionSync(filesDir: string): StoredSessionResult {
  if (isSessionSignedOut(filesDir)) return { state: 'signed_out' }
  try {
    return storedIdentity(asset.querySync(lookup()))
  } catch (err) {
    if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) return { state: 'signed_out' }
    return { state: 'unavailable' }
  }
}

export async function readStoredSession(filesDir: string): Promise<StoredSessionResult> {
  if (isSessionSignedOut(filesDir)) return { state: 'signed_out' }
  try {
    const records = await asset.query(lookup())
    if (isSessionSignedOut(filesDir)) return { state: 'signed_out' }
    return storedIdentity(records)
  } catch (err) {
    if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) return { state: 'signed_out' }
    return { state: 'unavailable' }
  }
}

class Client {
  private token: string = ''
  private profile?: User = undefined
  private assetChange: Promise<void> = Promise.resolve()

  private serialize(action: () => Promise<void>): Promise<void> {
    const result = this.assetChange.then(action)
    this.assetChange = result.catch(() => {})
    return result
  }

  restoredUser(): User | undefined { return this.profile }

  private generation: number = 0
  private cache: string = ''
  private signedOut: string = ''
  private expired: () => void = () => {}
  private session?: rcp.Session = undefined
  private consecutiveTimeouts: number = 0
  private downloadSession?: rcp.Session = undefined
  private downloadConsecutiveTimeouts: number = 0

  private getSession(): rcp.Session {
    if (!this.session) {
      try {
        this.session = rcp.createSession()
      } catch (err) {
        throw classifyRcpError(err as Object)
      }
      this.consecutiveTimeouts = 0
    }
    return this.session
  }

  private resetSession(): void {
    const current = this.session
    this.session = undefined
    this.consecutiveTimeouts = 0
    if (current) {
      try { current.close() } catch (_) {}
    }
  }

  private getDownloadSession(): rcp.Session {
    if (!this.downloadSession) {
      try {
        this.downloadSession = rcp.createSession()
      } catch (err) {
        throw classifyRcpError(err as Object)
      }
      this.downloadConsecutiveTimeouts = 0
    }
    return this.downloadSession
  }

  private resetDownloadSession(): void {
    const current = this.downloadSession
    this.downloadSession = undefined
    this.downloadConsecutiveTimeouts = 0
    if (current) {
      try { current.close() } catch (_) {}
    }
  }

  closeSession(): void {
    this.resetSession()
    this.resetDownloadSession()
  }

  private handleFetchError(err: Object, session: rcp.Session): void {
    const code = err ? (err as BusinessError).code : undefined
    if (code === 1007900993) {
      if (this.session === session) this.resetSession()
    } else if (code === 1007900028) {
      if (this.session === session) {
        this.consecutiveTimeouts++
        if (this.consecutiveTimeouts >= 2) this.resetSession()
      }
    } else if (this.session === session) {
      this.consecutiveTimeouts = 0
    }
  }

  private handleDownloadError(err: Object, session: rcp.Session): void {
    const code = err ? (err as BusinessError).code : undefined
    if (code === 1007900993) {
      if (this.downloadSession === session) this.resetDownloadSession()
    } else if (code === 1007900028) {
      if (this.downloadSession === session) {
        this.downloadConsecutiveTimeouts++
        if (this.downloadConsecutiveTimeouts >= 2) this.resetDownloadSession()
      }
    } else if (this.downloadSession === session) {
      this.downloadConsecutiveTimeouts = 0
    }
  }

  init(cache: string, expired: () => void, files: string = ''): void {
    this.cache = cache
    this.signedOut = files ? files + '/' + SIGNED_OUT_FILE : ''
    this.expired = expired
  }

  // Logout still needs the in-memory token for push deregistration. Commit the
  // barrier before any await, even if an earlier profile write is still running.
  blockRestore(): void {
    this.generation++
    this.profile = undefined
    try {
      const file = fs.openSync(this.signedOut, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE)
      try { fs.fsyncSync(file.fd) } finally { fs.closeSync(file) }
    } catch (_) {
      try {
        asset.removeSync(key())
      } catch (err) {
        if ((err as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('本机退出失败，请检查可用空间')
      }
    }
  }

  async restore(): Promise<boolean> {
    const generation = ++this.generation
    this.profile = undefined
    this.token = ''
    if (typeof asset.query !== 'function') return false
    try {
      if (this.signedOut && fs.accessSync(this.signedOut)) {
        try { await this.clear() } catch (_) {}
        return false
      }
      const query = key()
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
      const records = await asset.query(query)
      if (generation !== this.generation) return false
      if (!Array.isArray(records) || !records.length || !(records[0] instanceof Map)) return false
      const secret = records[0].get(asset.Tag.SECRET)
      if (!(secret instanceof Uint8Array) || !secret.length) return false
      const saved = util.TextDecoder.create().decodeToString(secret)
      if (saved.startsWith('{')) {
        const session = JSON.parse(saved) as BoundSession
        if (!session.token || !session.user?.uid) throw new Error('无效会话')
        this.profile = session.user
        this.token = session.token
      } else {
        // Sessions created by earlier releases contained only the token.
        this.token = saved
      }
      if (records[0].get(asset.Tag.ACCESSIBILITY) === asset.Accessibility.DEVICE_UNLOCKED) {
        // Upgrade older sessions so background widgets can read them after first unlock.
        this.serialize(async () => {
          if (generation === this.generation) await this.store(saved)
        }).catch(() => {})
      }
      return this.token.length > 0
    } catch (err) {
      if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) return false
      throw new Error('无法读取会话，请解锁后重试')
    }
  }

  async signIn(token: string): Promise<void> {
    const generation = this.generation
    await this.serialize(() => this.store(token))
    if (generation !== this.generation) throw new Error('会话已切换')
    try {
      if (this.signedOut && fs.accessSync(this.signedOut)) fs.unlinkSync(this.signedOut)
    } catch (_) {
      throw new Error('无法保存本机登录状态，请检查存储空间')
    }
    this.generation++
    this.profile = undefined
    this.token = token
  }

  // Bind the last verified identity to its token in the same secure record.
  // A plain preference such as 'last uid' can expose another account after an interrupted login.
  async bindProfile(user: User): Promise<void> {
    const generation = this.generation
    if (!user.uid || !this.token) throw new Error('登录信息不完整')
    const account: User = { uid: user.uid, nickname: user.nickname, email: user.email, avatar: user.avatar }
    const session: BoundSession = { token: this.token, user: account }
    await this.serialize(async () => {
      if (generation === this.generation) await this.store(JSON.stringify(session))
    })
    if (generation === this.generation) this.profile = account
  }

  private async store(token: string): Promise<void> {
    if (!token) throw new Error('登录未返回有效凭据')
    try {
      const attrs = key()
      attrs.set(asset.Tag.SECRET, util.TextEncoder.create().encodeInto(token))
      attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
      attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
      await asset.add(attrs)
    } catch (_) {
      throw new Error('无法安全保存登录状态，请解锁后重试')
    }
  }

  async clear(): Promise<void> {
    this.generation++
    this.token = ''
    this.profile = undefined
    this.closeSession()
    try {
      await this.serialize(() => asset.remove(key()))
    } catch (err) {
      if ((err as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
        throw new Error('无法移除本机登录凭据，请解锁后重试')
      }
    }
  }

  private async send<T>(path: string, method: rcp.HttpMethod, body?: Object, form?: rcp.MultipartForm): Promise<T> {
    const generation = this.generation
    const auth = path === '/auth/oidc/mobile-exchange' || path === '/auth/login' || path === '/auth/register'
    if (!auth && !this.token) throw new Error('请先登录')
    const headers: rcp.RequestHeaders = { 'accept': 'application/json' }
    if (!auth) headers['authorization'] = 'Bearer ' + this.token
    if (body !== undefined) headers['content-type'] = 'application/json'
    const request = new rcp.Request(BASE_URL + path, method, headers)
    if (form) request.content = form
    else if (body !== undefined) request.content = JSON.stringify(body)
    request.configuration = {
      transfer: { autoRedirect: false, timeout: { connectMs: 12000, transferMs: form ? 180000 : 60000 } }
    }
    let session = this.getSession()
    let response: rcp.Response
    try {
      response = await session.fetch(request)
      if (this.session === session) this.consecutiveTimeouts = 0
    } catch (err) {
      const code = err ? (err as BusinessError).code : undefined
      // A closed session cannot prove a mutation did not reach the server.
      if (code === 1007900993 && method === 'GET' && generation === this.generation) {
        if (this.session === session) this.resetSession()
        session = this.getSession()
        try {
          response = await session.fetch(request)
          if (this.session === session) this.consecutiveTimeouts = 0
        } catch (retryErr) {
          this.handleFetchError(retryErr as Object, session)
          if (generation !== this.generation) throw new Error('会话已切换')
          throw classifyRcpError(retryErr as Object)
        }
      } else {
        this.handleFetchError(err as Object, session)
        if (generation !== this.generation) throw new Error('会话已切换')
        throw classifyRcpError(err as Object)
      }
    }
    // An old account's delayed response must not update or sign out a newer session.
    if (generation !== this.generation) throw new Error('会话已切换')
    return decode<T>(response.statusCode, response.toString() || '', () => {
      if (!auth) this.expired()
    })
  }

  download(url: string, destPath: string, timeoutMs: number = 180000): DownloadHandle {
    const req = new rcp.Request(url, 'GET')
    const dest: rcp.DownloadToFile = { kind: 'file', file: destPath }
    req.destination = dest
    req.configuration = {
      transfer: { autoRedirect: true, timeout: { connectMs: 12000, transferMs: timeoutMs } }
    }
    let session = this.getDownloadSession()
    let canceled = false
    const run = async (): Promise<number> => {
      try {
        const response = await session.fetch(req)
        if (this.downloadSession === session) this.downloadConsecutiveTimeouts = 0
        return response.statusCode
      } catch (err) {
        const code = err ? (err as BusinessError).code : undefined
        if (code === 1007900993 && !canceled) {
          if (this.downloadSession === session) this.resetDownloadSession()
          session = this.getDownloadSession()
          try {
            const response = await session.fetch(req)
            if (this.downloadSession === session) this.downloadConsecutiveTimeouts = 0
            return response.statusCode
          } catch (retryErr) {
            this.handleDownloadError(retryErr as Object, session)
            throw classifyRcpError(retryErr as Object)
          }
        }
        this.handleDownloadError(err as Object, session)
        throw classifyRcpError(err as Object)
      }
    }
    return {
      promise: run(),
      cancel: () => {
        canceled = true
        try { session.cancel(req) } catch (_) {}
      }
    }
  }

  get<T>(path: string): Promise<T> { return this.send<T>(path, 'GET') }
  post<T>(path: string, body?: Object): Promise<T> { return this.send<T>(path, 'POST', body) }
  put<T>(path: string, body?: Object): Promise<T> { return this.send<T>(path, 'PUT', body) }
  patch<T>(path: string, body?: Object): Promise<T> { return this.send<T>(path, 'PATCH', body) }
  delete<T>(path: string): Promise<T> { return this.send<T>(path, 'DELETE') }

  async upload<T>(path: string, uri: string, filename: string, mime: string, field: string = 'file',
    clientRequestId?: string): Promise<T> {
    const generation = this.generation
    const isDirectPath = uri.startsWith('/')
    let uploadPath = uri
    let tempCopy = ''
    try {
      if (!isDirectPath) {
        // Picker URIs are capabilities, not filesystem paths. Copy via the open descriptor and stream from disk.
        tempCopy = this.cache + '/aimo-upload-' + util.generateRandomUUID()
        try {
          const source = await fs.open(uri, fs.OpenMode.READ_ONLY)
          try {
            await fs.copyFile(source.fd, tempCopy)
          } finally {
            await fs.close(source)
          }
        } catch (_) {
          throw new Error('无法读取附件，请确认可用空间并重新选择')
        }
        uploadPath = tempCopy
      }
      if (generation !== this.generation) throw new Error('会话已切换')
      const file: rcp.FormFieldFileValue = {
        contentOrPath: uploadPath, contentType: mime || 'application/octet-stream',
        remoteFileName: filename.replace(/[\r\n"\\/]/g, '_')
      }
      const fields: rcp.MultipartFormFields = {}
      fields[field] = file
      if (clientRequestId && /^[A-Za-z0-9_.:-]{1,128}$/.test(clientRequestId)) fields['clientRequestId'] = clientRequestId
      return await this.send<T>(path, 'POST', undefined, new rcp.MultipartForm(fields))
    } finally {
      if (tempCopy) {
        try {
          await fs.unlink(tempCopy)
        } catch (_) {
          // A denied selection may not have produced a file.
        }
      }
    }
  }
}

export const api = new Client()
