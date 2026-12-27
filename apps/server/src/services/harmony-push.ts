import { createPrivateKey } from 'node:crypto';
import { readFile } from 'node:fs/promises';

import { SignJWT } from 'jose';

import { config } from '../config/config.js';

import type { HuaweiPushTarget, HuaweiSendResult } from './huawei-push.js';

interface HarmonyMessage {
  token: string;
  title: string;
  body: string;
  target: HuaweiPushTarget;
  purpose?: 'review-due';
}

interface ServiceAccount {
  key_id: string;
  sub_account: string;
  private_key: string;
  project_id?: string;
}

// The store app and the Mate 80 test app belong to different Huawei projects.
// A token from the other project comes back as 80300007, so the extra accounts are tried next.
export function harmonyAccountFiles(primary: string, extra: string | undefined): string[] {
  if (!primary) return [];
  const more = (extra ?? '')
    .split(',')
    .map(item => item.trim())
    .filter(Boolean);
  return [primary, ...more.filter(file => file !== primary)];
}

let cached: { path: string; jwt: string; until: number } | undefined;

export function harmonyPushConfigured(): boolean {
  const settings = config.harmonyPush;
  return Boolean(settings?.serviceAccountFile && /^\d+$/.test(settings.projectId));
}

// V3 accepts a service-account JWT directly. Android OAuth credentials are unrelated.
async function authorization(path: string, account: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached?.path === path && cached.until > now) return cached.jwt;
  const key = createPrivateKey(account.private_key.replaceAll(String.raw`\n`, '\n'));
  const jwt = await new SignJWT()
    .setProtectedHeader({ typ: 'JWT', alg: 'PS256', kid: account.key_id })
    .setAudience('https://oauth-login.cloud.huawei.com/oauth2/v3/token')
    .setIssuer(account.sub_account)
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(key);
  cached = { path, jwt, until: now + 3540 };
  return jwt;
}

// Check the actual key before requesting notification permission on a new handset.
export async function harmonyPushReady(): Promise<boolean> {
  if (!harmonyPushConfigured()) return false;
  try {
    const account = await loadAccount(config.harmonyPush.serviceAccountFile);
    await authorization(config.harmonyPush.serviceAccountFile, account);
    return true;
  } catch {
    return false;
  }
}

export function harmonyMessageBody({ token, title, body, target, purpose }: HarmonyMessage) {
  const data =
    target.kind === 'memo' && /^[\w-]{1,191}$/.test(target.id)
      ? { aimoTarget: 'memo', aimoMemoId: target.id }
      : { aimoTarget: target.kind === 'review' ? 'review' : 'home' };
  // Reserve WORK for scheduled review tasks. Do not put private note text on the lock screen.
  const reviewDue = purpose === 'review-due' && data.aimoTarget === 'memo';
  // Keep even JSON-escaped text under Push Kit's 4096-byte payload ceiling.
  return {
    payload: {
      notification: {
        category: reviewDue ? 'WORK' : 'MARKETING',
        title: reviewDue ? '复习提醒' : [...(title || 'Aimo')].slice(0, 64).join(''),
        body: reviewDue
          ? '你有一条笔记到了复习时间，点击查看这条笔记。'
          : [...(body || '打开 Aimo 查看')].slice(0, 500).join(''),
        clickAction: { actionType: 0, data },
      },
    },
    target: { token: [token] },
  };
}

const unavailable = {
  ok: false,
  permanent: false,
  invalidToken: false,
  error: '鸿蒙推送鉴权或网络错误',
} as const;

async function loadAccount(path: string): Promise<ServiceAccount> {
  const account = JSON.parse(await readFile(path, 'utf8')) as ServiceAccount;
  if (!account.key_id || !account.sub_account || typeof account.private_key !== 'string') {
    throw new Error('Invalid Push Kit service account');
  }
  return account;
}

async function postHarmony(
  path: string,
  account: ServiceAccount,
  projectId: string,
  input: HarmonyMessage
): Promise<HuaweiSendResult> {
  const jwt = await authorization(path, account);
  const response = await fetch(`https://push-api.cloud.huawei.com/v3/${projectId}/messages:send`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${jwt}`,
      'Content-Type': 'application/json',
      'push-type': '0',
    },
    body: JSON.stringify(harmonyMessageBody(input)),
    signal: AbortSignal.timeout(10_000),
  });
  if (response.status === 401) cached = undefined;
  const result = (await response.json()) as { code?: number | string };
  const code = String(result.code);
  if (response.ok && code === '80000000') return { ok: true };
  const invalidToken = response.ok && code === '80300007';
  return {
    ok: false,
    permanent: invalidToken,
    invalidToken,
    error: /^\d{8}$/.test(code) ? `鸿蒙推送失败 (${code})` : '鸿蒙推送失败',
  };
}

export async function sendHarmonyPush(input: HarmonyMessage): Promise<HuaweiSendResult> {
  const settings = config.harmonyPush;
  const files = harmonyAccountFiles(settings.serviceAccountFile, settings.extraAccountFiles);
  if (!files.length || !/^\d+$/.test(settings.projectId)) {
    return { ok: false, permanent: false, invalidToken: false, error: '鸿蒙推送未配置' };
  }
  let result: HuaweiSendResult = unavailable;
  for (let index = 0; index < files.length; index += 1) {
    try {
      const account = await loadAccount(files[index]);
      const projectId = index === 0 ? settings.projectId : account.project_id;
      if (index === 0 && account.project_id && account.project_id !== settings.projectId) {
        throw new Error('HarmonyOS push credential does not match the configured project');
      }
      if (!projectId || !/^\d+$/.test(projectId)) {
        throw new Error('HarmonyOS push credential has no project');
      }
      result = await postHarmony(files[index], account, projectId, input);
    } catch {
      // Never surface file contents, authentication headers or provider responses.
      return unavailable;
    }
    // 80300007 means this project does not own the token, or the token is gone.
    // Another project's account may still accept it. Any other failure stops here.
    if (result.ok || !result.invalidToken) return result;
  }
  return result;
}
