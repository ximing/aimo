import 'reflect-metadata';
import { generateKeyPairSync } from 'node:crypto';
import { readFile } from 'node:fs/promises';

import { MySqlDialect } from 'drizzle-orm/mysql-core';
import { jwtVerify } from 'jose';

import { config } from '../config/config.js';
import { PushDeviceV1Controller } from '../controllers/v1/push-device.controller.js';
import { getDatabase } from '../db/connection.js';
import {
  harmonyAccountFiles,
  harmonyMessageBody,
  harmonyPushConfigured,
  sendHarmonyPush,
} from '../services/harmony-push.js';
import { sendHuaweiPush } from '../services/huawei-push.js';
import { PushDeviceService, pushTokenKey } from '../services/push-device.service.js';

import type { UserInfoDto } from '@aimo/dto';

jest.mock('node:fs/promises', () => ({
  ...jest.requireActual('node:fs/promises'),
  readFile: jest.fn(),
}));
jest.mock('../config/config.js', () => ({
  config: {
    huawei: { clientId: 'android', clientSecret: 'test' },
    harmonyPush: { projectId: '123456', serviceAccountFile: 'mock.json', extraAccountFiles: '' },
  },
}));
jest.mock('../services/huawei-push.js', () => ({
  ...jest.requireActual('../services/huawei-push.js'),
  sendHuaweiPush: jest.fn(async () => ({ ok: true })),
}));
jest.mock('../db/connection.js', () => ({ getDatabase: jest.fn() }));
jest.mock('../utils/logger.js', () => ({ logger: { error: jest.fn(), warn: jest.fn() } }));

const user = { uid: 'u1' } as UserInfoDto;
const message = {
  token: 'sample-device',
  title: '复习提醒',
  body: '测试',
  target: { kind: 'memo' as const, id: 'memo-1' },
};
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const dialect = new MySqlDialect();

beforeEach(() => {
  jest.clearAllMocks();
  config.harmonyPush.projectId = '123456';
  config.harmonyPush.serviceAccountFile = 'mock.json';
  config.harmonyPush.extraAccountFiles = '';
  config.huawei.clientId = 'android';
  (readFile as jest.Mock).mockResolvedValue(
    JSON.stringify({
      key_id: 'key',
      sub_account: 'account',
      private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    })
  );
  jest.spyOn(globalThis, 'fetch').mockResolvedValue(Response.json({ code: '80000000' }));
});

afterEach(() => {
  jest.restoreAllMocks();
});

it('sends V3 alerts with a valid short-lived PS256 JWT and native Want data', async () => {
  expect(await sendHarmonyPush(message)).toEqual({ ok: true });
  const [url, init] = jest.mocked(fetch).mock.calls[0];
  expect(url).toBe('https://push-api.cloud.huawei.com/v3/123456/messages:send');
  const headers = new Headers(init?.headers);
  expect(headers.get('push-type')).toBe('0');
  const bearer = headers.get('Authorization')!.replace(/^Bearer /, '');
  const { payload, protectedHeader } = await jwtVerify(bearer, publicKey, {
    issuer: 'account',
    audience: 'https://oauth-login.cloud.huawei.com/oauth2/v3/token',
    algorithms: ['PS256'],
  });
  expect(protectedHeader.kid).toBe('key');
  expect(payload.exp! - payload.iat!).toBe(3600);
  expect(JSON.parse(String(init?.body))).toEqual({
    payload: {
      notification: {
        category: 'MARKETING',
        title: message.title,
        body: message.body,
        clickAction: { actionType: 0, data: { aimoTarget: 'memo', aimoMemoId: 'memo-1' } },
      },
    },
    target: { token: ['sample-device'] },
  });
});

it('reserves WORK and a private reminder template for scheduled reviews only', () => {
  const due = harmonyMessageBody({ ...message, purpose: 'review-due' });
  expect(due.payload.notification).toMatchObject({
    category: 'WORK',
    title: '复习提醒',
    body: '你有一条笔记到了复习时间，点击查看这条笔记。',
    clickAction: { data: { aimoMemoId: 'memo-1' } },
  });
  for (const title of ['测试推送', '今日笔记', '复习提醒']) {
    const ordinary = harmonyMessageBody({ ...message, title, target: { kind: 'home' } });
    expect(ordinary.payload.notification).toMatchObject({ category: 'MARKETING', title });
  }
});

it('bounds escaped payload size and does not forward arbitrary route inputs', () => {
  const alert = harmonyMessageBody({
    ...message,
    title: '\u0001'.repeat(300),
    body: '\n😎\u0001'.repeat(2000),
    target: { kind: 'memo', id: '../x' },
  });
  expect(Buffer.byteLength(JSON.stringify(alert.payload))).toBeLessThan(4096);
  expect(alert.payload.notification.clickAction.data).toEqual({ aimoTarget: 'home' });
  expect(
    harmonyMessageBody({ ...message, target: { kind: 'review' } }).payload.notification.clickAction
      .data
  ).toEqual({ aimoTarget: 'review' });
  expect(pushTokenKey('harmonyos', 'test')).not.toBe(pushTokenKey('huawei', 'test'));
});

it('keeps registration off without HarmonyOS configuration and preserves Android registration', async () => {
  config.harmonyPush.serviceAccountFile = '';
  const service = new PushDeviceService();
  const register = jest
    .spyOn(service, 'register')
    .mockResolvedValue({ id: 'id', provider: 'huawei' });
  const controller = new PushDeviceV1Controller(service);
  const status = await controller.harmonyStatus(user);
  expect(status.data).toEqual({ enabled: false });
  const disabled = await controller.register({ provider: 'harmonyos', token: 'test' }, user);
  expect(disabled.code).not.toBe(0);
  expect(register).not.toHaveBeenCalled();
  const android = await controller.register({ provider: 'huawei', token: 'test' }, user);
  expect(android.code).toBe(0);
  expect(register).toHaveBeenCalledWith(user.uid, 'huawei', 'test');
  expect(harmonyPushConfigured()).toBe(false);
  expect(await sendHarmonyPush(message)).toMatchObject({ ok: false, invalidToken: false });
  expect(fetch).not.toHaveBeenCalled();
});

it('reports an unreadable service account as unavailable before asking the user for permission', async () => {
  config.harmonyPush.serviceAccountFile = 'missing.json';
  (readFile as jest.Mock).mockRejectedValueOnce(new Error('missing'));
  const controller = new PushDeviceV1Controller(new PushDeviceService());
  const status = await controller.harmonyStatus(user);
  expect(status.data).toEqual({ enabled: false });
  expect(fetch).not.toHaveBeenCalled();
});

it('removes only this user’s old HarmonyOS registration on token rotation and logout', async () => {
  const service = new PushDeviceService();
  const remove = jest.fn();
  (getDatabase as jest.Mock).mockReturnValue({ delete: () => ({ where: remove }) });
  jest.spyOn(service, 'register').mockResolvedValue({ id: 'new', provider: 'harmonyos' });
  const controller = new PushDeviceV1Controller(service);
  const data = { provider: 'harmonyos' as const, token: 'test', previousId: 'old' };
  await controller.register(data, user);
  await controller.register({ ...data, previousId: 'new' }, user);
  await controller.unregisterHarmony('new', user);
  expect(remove).toHaveBeenCalledTimes(2);
  expect(dialect.sqlToQuery(remove.mock.calls[0][0]).params).toEqual(['u1', 'harmonyos', 'old']);
  expect(dialect.sqlToQuery(remove.mock.calls[1][0]).params).toEqual(['u1', 'harmonyos', 'new']);
});

it('routes both devices independently and removes invalid HarmonyOS tokens only', async () => {
  const remove = jest.fn();
  const select = jest.fn().mockResolvedValue([
    { provider: 'huawei', token: 'android', id: 'd1' },
    { provider: 'harmonyos', token: 'native', id: 'd2' },
  ]);
  (getDatabase as jest.Mock).mockReturnValue({
    select: () => ({ from: () => ({ where: select }) }),
    delete: () => ({ where: remove }),
  });
  jest.mocked(fetch).mockResolvedValueOnce(Response.json({ code: '80300007' }));
  const service = new PushDeviceService();
  expect(await service.deliver('u1', { ...message, purpose: 'review-due' })).toMatchObject({
    sent: 1,
    failed: 1,
  });
  expect(
    JSON.parse(String(jest.mocked(fetch).mock.calls[0][1]?.body)).payload.notification.category
  ).toBe('WORK');
  expect(dialect.sqlToQuery(select.mock.calls[0][0]).params).toEqual(['u1', 'huawei', 'harmonyos']);
  expect(sendHuaweiPush).toHaveBeenCalledWith({ ...message, token: 'android' });
  expect(JSON.parse(String(jest.mocked(fetch).mock.calls[0][1]?.body)).target.token).toEqual([
    'native',
  ]);
  expect(dialect.sqlToQuery(remove.mock.calls[0][0]).params).toEqual(['u1', 'd2']);
  config.huawei.clientId = '';
  select.mockResolvedValueOnce([]);
  await service.deliver('u1', message);
  expect(dialect.sqlToQuery(select.mock.calls[1][0]).params).toEqual(['u1', 'harmonyos']);
});

it('tries the test-project account only after the store project rejects the token', async () => {
  config.harmonyPush.extraAccountFiles = 'extra.json';
  const storeKey = privateKey.export({ type: 'pkcs8', format: 'pem' });
  (readFile as jest.Mock).mockImplementation(async (path: string) =>
    JSON.stringify({
      key_id: 'key',
      sub_account: 'account',
      private_key: storeKey,
      project_id: path === 'extra.json' ? '101653523866343207' : '123456',
    })
  );
  jest
    .mocked(fetch)
    .mockResolvedValueOnce(Response.json({ code: '80300007' }))
    .mockResolvedValueOnce(Response.json({ code: '80000000' }));
  expect(await sendHarmonyPush(message)).toEqual({ ok: true });
  expect(jest.mocked(fetch).mock.calls.map(call => call[0])).toEqual([
    'https://push-api.cloud.huawei.com/v3/123456/messages:send',
    'https://push-api.cloud.huawei.com/v3/101653523866343207/messages:send',
  ]);
  expect(harmonyAccountFiles('mock.json', 'extra.json, mock.json')).toEqual([
    'mock.json',
    'extra.json',
  ]);
});

it('keeps a token invalid only after every configured project rejects it', async () => {
  config.harmonyPush.extraAccountFiles = 'extra.json';
  (readFile as jest.Mock).mockImplementation(async (path: string) =>
    JSON.stringify({
      key_id: 'key',
      sub_account: 'account',
      private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
      project_id: path === 'extra.json' ? '999000111' : '123456',
    })
  );
  jest.mocked(fetch).mockImplementation(async () => Response.json({ code: '80300007' }));
  expect(await sendHarmonyPush(message)).toMatchObject({ ok: false, invalidToken: true });
  expect(fetch).toHaveBeenCalledTimes(2);
});

it('does not call another project when the store project accepts the token', async () => {
  config.harmonyPush.extraAccountFiles = 'extra.json';
  expect(await sendHarmonyPush(message)).toEqual({ ok: true });
  expect(fetch).toHaveBeenCalledTimes(1);
  expect(readFile).toHaveBeenCalledTimes(1);
});

it('does not report a network/auth failure as a dead device', async () => {
  jest.mocked(fetch).mockRejectedValueOnce(new Error('network unavailable'));
  expect(await sendHarmonyPush(message)).toMatchObject({ ok: false, invalidToken: false });
  config.harmonyPush.serviceAccountFile = 'invalid.json';
  (readFile as jest.Mock).mockResolvedValueOnce('not json');
  expect(await sendHarmonyPush(message)).toMatchObject({ ok: false, invalidToken: false });
  expect(fetch).toHaveBeenCalledTimes(1);
});
