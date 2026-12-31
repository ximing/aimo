import { common, UIAbility, Want } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { notificationManager } from '@kit.NotificationKit'
import { pushService } from '@kit.PushKit'
import { api } from '../core/Api'
import { readPreference, writePreference } from './Preferences'

interface Device {
  id: string
  provider: string
}

interface Registration {
  provider: string
  token: string
  previousId: string
}

interface ServiceStatus {
  enabled: boolean
}

let sessionUid: string = ''
let generation: number = 0
let pending: Promise<void> = Promise.resolve()
let lastPostedUid: string = ''
let lastPostedToken: string = ''
let lastSyncAt: number = 0

function clearLastPosted(): void {
  lastPostedUid = ''
  lastPostedToken = ''
  lastSyncAt = 0
}

function publishPushEnabled(uid: string): void {
  try {
    AppStorage.setOrCreate('push.enabled', isPushEnabled(uid))
  } catch (_) {}
}

// Serialize enrollment, token rotation and logout. A delayed callback may arrive
// after account expiry, so check the generation before each authenticated write.
function enqueue(task: () => Promise<void>): Promise<void> {
  const work = pending.then(task)
  pending = work.catch(() => {})
  return work
}

// There is one native registration per installation. Keep the owner and row
// together so a cold-start 401 can revoke it before /user/info returns a UID.
interface SavedDevice {
  uid: string
  id: string
}

const DEVICE = 'pushRegistration'

function savedDevice(): SavedDevice | undefined {
  const raw = readPreference(DEVICE)
  if (!raw) return undefined
  try {
    const saved = JSON.parse(raw) as SavedDevice
    if (saved && typeof saved.uid === 'string' && typeof saved.id === 'string') return saved
  } catch {
    // Do not enroll or send an arbitrary id read from damaged preferences.
  }
  return undefined
}

function registrationId(uid: string): string {
  const saved = savedDevice()
  return uid && saved && saved.uid === uid ? saved.id : ''
}

export function isPushEnabled(uid: string): boolean {
  return registrationId(uid) !== ''
}

async function revokeToken(): Promise<void> {
  try {
    await pushService.deleteToken()
  } catch {
    // Push Kit can be absent or offline. The server registration is independent.
  }
}

async function register(uid: string, version: number, newToken: string): Promise<void> {
  const previousId = registrationId(uid)
  let token = newToken
  if (!token) {
    try {
      token = await pushService.getToken()
    } catch (error) {
      const code = (error as BusinessError).code
      const detail = typeof code === 'number' ? `（${code}）` : ''
      throw new Error('无法获取推送凭据' + detail + '，请确认应用签名、推送服务及网络连接')
    }
  }
  if (version !== generation || uid !== sessionUid) return
  if (!token) throw new Error('设备暂时无法接收推送')
  if (uid === lastPostedUid && token === lastPostedToken && previousId) {
    lastSyncAt = Date.now()
    publishPushEnabled(uid)
    return
  }
  const request: Registration = { provider: 'harmonyos', token: token, previousId: previousId }
  const device = await api.post<Device>('/push-devices', request)
  if (version !== generation || uid !== sessionUid) return
  if (!device.id || device.provider !== 'harmonyos') {
    throw new Error('推送登记失败')
  }
  if (previousId !== device.id) {
    try {
      const saved: SavedDevice = { uid: uid, id: device.id }
      await writePreference(DEVICE, JSON.stringify(saved))
    } catch {
      await revokeToken()
      throw new Error('无法保存本机推送设置')
    }
  }
  lastPostedUid = uid
  lastPostedToken = token
  lastSyncAt = Date.now()
  publishPushEnabled(uid)
}

async function unregister(uid: string): Promise<void> {
  const id = registrationId(uid)
  if (!id) {
    clearLastPosted()
    publishPushEnabled(uid)
    return
  }
  await api.delete<Object>('/push-devices/harmonyos/' + encodeURIComponent(id))
  clearLastPosted()
  await writePreference(DEVICE, '')
  publishPushEnabled(uid)
  await revokeToken()
}

export function setPushEnabled(uid: string, enabled: boolean, context: common.UIAbilityContext): Promise<void> {
  const version = generation
  return enqueue(async () => {
    if (!uid || sessionUid !== uid || version !== generation) {
      throw new Error('登录状态已变化，请重新登录')
    }
    if (!enabled) {
      await unregister(uid)
      return
    }
    const status = await api.get<ServiceStatus>('/push-devices/harmonyos')
    if (!status.enabled) throw new Error('服务器尚未开通鸿蒙推送')
    if (version !== generation) return
    if (!await notificationManager.isNotificationEnabled()) {
      try {
        await notificationManager.requestEnableNotification(context)
      } catch {
        throw new Error('请在系统设置中允许 Aimo 发送通知')
      }
    }
    if (!await notificationManager.isNotificationEnabled()) {
      throw new Error('请在系统设置中允许 Aimo 发送通知')
    }
    if (version === generation) await register(uid, version, '')
  })
}

function refreshToken(token: string): Promise<void> {
  const uid = sessionUid
  const version = generation
  return enqueue(async () => {
    if (version !== generation || !isPushEnabled(uid)) return
    if (!await notificationManager.isNotificationEnabled()) {
      if (version === generation) await unregister(uid)
      return
    }
    if (!token && uid === lastPostedUid && lastPostedToken && Date.now() - lastSyncAt < 60000) {
      return
    }
    if (version === generation) await register(uid, version, token)
  })
}

export async function syncPush(uid: string = sessionUid): Promise<void> {
  if (sessionUid !== uid) {
    const saved = savedDevice()
    if (sessionUid || (saved && saved.uid !== uid)) expirePush()
    clearLastPosted()
    generation++
    sessionUid = uid
  }
  publishPushEnabled(uid)
  await refreshToken('')
}

export async function removePush(): Promise<void> {
  const uid = sessionUid || savedDevice()?.uid || ''
  const version = generation
  await enqueue(async () => {
    if (!uid || version !== generation) return
    sessionUid = ''
    generation++
    clearLastPosted()
    try {
      await unregister(uid)
    } catch {
      // A stale id must not silently re-enable notifications on the next login.
      await revokeToken()
      await writePreference(DEVICE, '')
      publishPushEnabled('')
      throw new Error('未能确认推送解绑，请在系统设置中关闭 Aimo 通知')
    }
    publishPushEnabled('')
  })
}

export function expirePush(): void {
  sessionUid = ''
  generation++
  clearLastPosted()
  if (savedDevice()) {
    writePreference(DEVICE, '').catch(() => {})
    enqueue(revokeToken).catch(() => {})
  }
  try {
    AppStorage.setOrCreate('push.enabled', false)
  } catch (_) {}
}

function tokenUpdated(token: string): void {
  refreshToken(token).catch(() => {})
}

export function watchPushToken(ability: UIAbility): void {
  try {
    pushService.on('tokenUpdate', ability, tokenUpdated)
  } catch {
    // Sync on the next session also refreshes the device token.
  }
}

export function unwatchPushToken(): void {
  try {
    pushService.off('tokenUpdate', tokenUpdated)
  } catch {
    // No listener was installed on unsupported devices.
  }
}

export function notificationMemoId(want: Want): string {
  const target = want.parameters?.['aimoTarget']
  const id = want.parameters?.['aimoMemoId']
  return target === 'memo' && typeof id === 'string' && /^[A-Za-z0-9_-]{1,191}$/.test(id) ? id : ''
}

export function notificationIsReview(want: Want): boolean {
  return want.parameters?.['aimoTarget'] === 'review'
}
