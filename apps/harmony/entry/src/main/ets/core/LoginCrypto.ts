import { cryptoFramework } from '@kit.CryptoArchitectureKit'

// Only expose the two operations needed to create an OIDC challenge.
interface LoginCrypto {
  createRandom(): { generateRandomSync(size: number): cryptoFramework.DataBlob }
  createMd(algorithm: string): cryptoFramework.Md
}

export function loginCrypto(): LoginCrypto {
  if (!canIUse('SystemCapability.Security.CryptoFramework') ||
    !canIUse('SystemCapability.Security.CryptoFramework.Rand') ||
    !canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
    throw new Error('当前设备不支持安全登录')
  }
  return cryptoFramework
}
