import { common } from '@kit.AbilityKit'
import { asset } from '@kit.AssetStoreKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { util } from '@kit.ArkTS'
import { activeVerifier } from './LoginAttempt'

function hex(bytes: Uint8Array): string {
  let value = ''
  bytes.forEach((byte: number) => { value += byte.toString(16).padStart(2, '0') })
  return value
}

function query(): asset.AssetMap {
  const map: asset.AssetMap = new Map()
  map.set(asset.Tag.ALIAS, util.TextEncoder.create().encodeInto('aimonotes.oidc.pending'))
  return map
}

export function cancelSignIn(): void {
  try { asset.removeSync(query()) } catch (err) {
    if ((err as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('请解锁设备后重试')
  }
}

export function pendingVerifier(): string {
  const map = query()
  map.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  try {
    const rows = asset.querySync(map)
    if (!rows.length) return ''
    const bytes = rows[0].get(asset.Tag.SECRET) as Uint8Array
    const saved = util.TextDecoder.create().decodeToString(bytes)
    const verifier = activeVerifier(saved, Date.now())
    if (!verifier) cancelSignIn()
    return verifier
  } catch (err) {
    if ((err as BusinessError).code === asset.ErrorCode.NOT_FOUND) return ''
    throw new Error('无法读取登录请求，请解锁设备后重试')
  }
}

export async function openSignIn(context: common.UIAbilityContext): Promise<void> {
  if (typeof canIUse === 'function' && !canIUse('SystemCapability.Security.CryptoFramework')) {
    throw new Error('当前设备不支持安全登录')
  }
  let verifier = ''
  let challenge = ''
  try {
    verifier = hex(cryptoFramework.createRandom().generateRandomSync(32).data)
    const md = cryptoFramework.createMd('SHA256')
    md.updateSync({ data: util.TextEncoder.create().encodeInto(verifier) })
    challenge = hex(md.digestSync().data)
  } catch {
    throw new Error('无法初始化安全登录请求')
  }
  const map = query()
  map.set(asset.Tag.SECRET, util.TextEncoder.create().encodeInto(String(Date.now()) + ':' + verifier))
  map.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED)
  map.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER)
  map.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  try { asset.addSync(map) } catch {
    throw new Error('无法保存登录请求，请解锁设备后重试')
  }
  try {
    await context.openLink('https://aimo.plus/api/v1/auth/oidc/start?client=harmony&challenge=' + challenge)
  } catch {
    cancelSignIn()
    throw new Error('无法打开统一登录页，请检查系统浏览器')
  }
}
