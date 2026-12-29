export const HOST = 'https://m.aimo.plus'
export const BASE_URL = HOST + '/api/v1'

interface Envelope<T> {
  code: number
  data: T
  msg?: string
}

export class MissingResource extends Error {
  constructor(message: string) { super(message) }
}

export class WriteConflict extends Error {
  constructor() { super('云端笔记已变化，请重新打开后再试') }
}

// The v1 controllers also return session errors in HTTP 200 envelopes.
export function decode<T>(status: number, raw: string, expired: () => void): T {
  if (status === 401) {
    expired()
    throw new Error('请重新登录')
  }
  let value: Envelope<T>
  try {
    value = JSON.parse(raw) as Envelope<T>
  } catch (_) {
    throw new Error('服务返回异常，请稍后再试（' + status + '）')
  }
  if (!value || typeof value.code !== 'number') {
    throw new Error('无法解析服务器响应')
  }
  if ([4, 1003, 1004, 1005].includes(value.code)) {
    expired()
    throw new Error('登录已过期，请重新登录')
  }
  // Only the API's explicit resource-not-found code counts. A proxy or auth
  // failure may also return HTTP 404 without establishing resource state.
  if (value.code === 3 && (status === 200 || status === 404)) {
    throw new MissingResource(value.msg || '资源不存在')
  }
  if (status === 409 && value.code === 409) throw new WriteConflict()
  if (value.code !== 0 || status < 200 || status >= 300) {
    throw new Error(value.msg || '请求失败，请稍后重试')
  }
  return value.data
}

export function mediaUrl(path: string): string {
  if (/^https:\/\//i.test(path)) return path
  if (!path || path.startsWith('//') || path.includes(':')) return ''
  return HOST + (path.startsWith('/') ? path : '/' + path)
}

export function errorText(err: Error): string {
  return err?.message || '网络异常，请重试'
}

export function validMemoId(value: string): boolean {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,191}$/.test(value)
}
