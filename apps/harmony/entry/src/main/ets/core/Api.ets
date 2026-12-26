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

interface BoundSession {
  token: string
  user: User
}

function key(): asset.AssetMap {
  const attrs: asset.AssetMap = new Map()
  // An ASCII-only alias avoids depending on the text codec before we have a session.
  const name = 'aimo.session'
  const alias = new Uint8Array(name.length)
  for (let i = 0; i < name.length; i++) alias[i] = name.charCodeAt(i)
  attrs.set(asset.Tag.ALIAS, alias)
  return attrs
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

  init(cache: string, expired: () => void, files: string = ''): void {
    this.cache = cache
    this.signedOut = files ? files + '/session-signed-out' : ''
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
    const account: User = { uid: user.uid, nickname: user.nickname, email: user.email }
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
      attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED)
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
    let session: rcp.Session | undefined = undefined
    let response: rcp.Response
    try {
      session = rcp.createSession()
      response = await session.fetch(request)
    } catch (_) {
      if (generation !== this.generation) throw new Error('会话已切换')
      throw new Unreachable()
    } finally {
      session?.close()
    }
    // An old account's delayed response must not update or sign out a newer session.
    if (generation !== this.generation) throw new Error('会话已切换')
    return decode<T>(response.statusCode, response.toString() || '', () => {
      if (!auth) this.expired()
    })
  }

  get<T>(path: string): Promise<T> { return this.send<T>(path, 'GET') }
  post<T>(path: string, body?: Object): Promise<T> { return this.send<T>(path, 'POST', body) }
  put<T>(path: string, body?: Object): Promise<T> { return this.send<T>(path, 'PUT', body) }
  patch<T>(path: string, body?: Object): Promise<T> { return this.send<T>(path, 'PATCH', body) }
  delete<T>(path: string): Promise<T> { return this.send<T>(path, 'DELETE') }

  async upload<T>(path: string, uri: string, filename: string, mime: string, field: string = 'file'): Promise<T> {
    const generation = this.generation
    // Picker URIs are capabilities, not filesystem paths. Copy via the open descriptor and stream from disk.
    const copy = this.cache + '/aimo-upload-' + util.generateRandomUUID()
    try {
      try {
        const source = await fs.open(uri, fs.OpenMode.READ_ONLY)
        try {
          await fs.copyFile(source.fd, copy)
        } finally {
          await fs.close(source)
        }
      } catch (_) {
        throw new Error('无法读取附件，请确认可用空间并重新选择')
      }
      if (generation !== this.generation) throw new Error('会话已切换')
      const file: rcp.FormFieldFileValue = {
        contentOrPath: copy, contentType: mime || 'application/octet-stream',
        remoteFileName: filename.replace(/[\r\n"\\/]/g, '_')
      }
      const fields: rcp.MultipartFormFields = {}
      fields[field] = file
      return await this.send<T>(path, 'POST', undefined, new rcp.MultipartForm(fields))
    } finally {
      try {
        await fs.unlink(copy)
      } catch (_) {
        // A denied selection may not have produced a file.
      }
    }
  }
}

export const api = new Client()
