import { createHash, randomBytes, randomInt } from 'node:crypto';

export type MobileOidcClient = 'harmony' | 'macos';

const harmonyPrefix = 'aimonotes://auth/callback?';
const macosPrefix = 'aimomac://auth/callback?';
const challengePattern = /^[a-f0-9]{64}$/;
const codePattern = /^[0-9]{8}$/;
const digest = (value: string) => createHash('sha256').update(value).digest('hex');

function callbackPrefix(client: MobileOidcClient = 'harmony'): string {
  return client === 'macos' ? macosPrefix : harmonyPrefix;
}

// The single API process keeps only pending hand-offs. Restarting requires
// another sign-in. The browser never receives an app access/refresh token.
type Grant = { userId: string; expires: number; code: string; attempts: number };
const grants = new Map<string, Grant>();

export function mobileClient(query: unknown): MobileOidcClient | undefined {
  const q = query as { client?: unknown };
  if (q?.client === 'harmony' || q?.client === 'macos') return q.client;
  return undefined;
}

export function mobileChallenge(query: unknown): string | undefined {
  const q = query as { client?: unknown; challenge?: unknown };
  if (!mobileClient(q)) return undefined;
  if (typeof q.challenge !== 'string' || !challengePattern.test(q.challenge)) {
    throw new Error('INVALID_MOBILE_CHALLENGE');
  }
  return q.challenge;
}

export const mobileFailure = harmonyPrefix + 'error=oidc_failed';

export function mobileFailureFor(client: MobileOidcClient = 'harmony'): string {
  return callbackPrefix(client) + 'error=oidc_failed';
}

export function mobileReturn(
  challenge: string,
  userId: string,
  client: MobileOidcClient = 'harmony'
): string {
  const fail = mobileFailureFor(client);
  if (!challengePattern.test(challenge)) return fail;
  const now = Date.now();
  for (const [key, grant] of grants) {
    if (grant.expires <= now) grants.delete(key);
  }
  if (grants.size >= 4096) return fail;
  const code = String(randomInt(10_000_000, 100_000_000));
  grants.set(challenge, { userId, code, attempts: 0, expires: now + 90_000 });
  return callbackPrefix(client) + 'code=' + code;
}

export function redeemMobile(input: unknown): string | undefined {
  const body = input as { code?: unknown; verifier?: unknown };
  if (typeof body?.verifier !== 'string' || !challengePattern.test(body.verifier) ||
      typeof body.code !== 'string' || !codePattern.test(body.code)) return undefined;
  const key = digest(body.verifier);
  const grant = grants.get(key);
  if (!grant) return undefined;
  const ok = grant.code === body.code && grant.expires > Date.now();
  if (ok || ++grant.attempts >= 5 || grant.expires <= Date.now()) grants.delete(key);
  return ok ? grant.userId : undefined;
}

// Accept only the fixed local callback and a decimal PIN. No return URL or
// error message from the browser is ever interpolated into this document.
// macOS ASWebAuthenticationSession receives a direct 302 to aimomac:// instead.
export function mobilePage(location: string) {
  if (!location.startsWith(harmonyPrefix)) return undefined;
  const code = /^code=(\d{8})$/.exec(location.slice(harmonyPrefix.length))?.[1];
  const nonce = randomBytes(24).toString('base64url');
  const headers = {
    'Cache-Control': 'no-store',
    'Referrer-Policy': 'no-referrer',
    'Content-Security-Policy': `default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'; frame-ancestors 'none'; base-uri 'none'`,
  };
  const link = code ? harmonyPrefix + 'code=' + code : mobileFailure;
  const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>返回Aimo</title>
<style>body{margin:0;min-height:90vh;display:grid;place-items:center;color:#20342f;font:16px/1.6 system-ui;text-align:center}
main{padding:24px;max-width:340px}h1{font-size:24px}a{display:block;padding:13px;background:#15675c;color:white;border-radius:13px;text-decoration:none}b{font-size:28px;letter-spacing:.15em}</style>
</head><body><main><h1>${code ? '登录成功' : '未完成登录'}</h1>
<a href="${link}">返回Aimo</a>
${code ? `<p>若不能自动返回，请在 90 秒内切回原设备上的Aimo，输入登录码</p><b>${code}</b><p>请勿转发登录码。</p>
<script nonce="${nonce}">location.replace(document.querySelector('a').href)</script>` : '<p>请返回应用重新登录。</p>'}
</main></body></html>`;
  return { headers, html };
}
