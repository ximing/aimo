import { createHash, randomBytes } from 'node:crypto';
import { mobileChallenge, mobileFailure, mobilePage, mobileReturn, redeemMobile } from '../auth/oidc-mobile.js';

const verifier = randomBytes(32).toString('hex');
const challenge = createHash('sha256').update(verifier).digest('hex');

test('only an explicit Harmony request with a valid challenge gets a browser handoff', () => {
  expect(mobileChallenge({ challenge })).toBeUndefined();
  expect(() => mobileChallenge({ client: 'harmony', challenge: 'bad' })).toThrow();
  expect(mobileChallenge({ client: 'harmony', challenge })).toBe(challenge);
  expect(mobilePage('https://site.test')).toBeUndefined();
  expect(mobilePage(mobileFailure)?.html).not.toContain('<script');
  expect(mobilePage('aimonotes://auth/callback?code=<img>')?.html).not.toContain('<img>');
});

test('one short code per attempt, bound to the device and consumed once', () => {
  const url = mobileReturn(challenge, 'test-user');
  expect(url.startsWith('aimonotes://auth/callback?code=')).toBe(true);
  const code = url.split('=')[1];
  const page = mobilePage(url)!;
  expect(page.html).toContain(url);
  expect(page.headers['Cache-Control']).toBe('no-store');
  expect(page.html).not.toContain(verifier);
  expect(redeemMobile({ code, verifier: 'b'.repeat(64) })).toBeUndefined();
  expect(redeemMobile({ code, verifier })).toBe('test-user');
  expect(redeemMobile({ code, verifier })).toBeUndefined();
});

test('expired and exhausted codes fail closed', () => {
  const code = mobileReturn(challenge, 'user').split('=')[1];
  for (let n = 0; n < 5; ++n) redeemMobile({ code: '00000000', verifier });
  expect(redeemMobile({ code, verifier })).toBeUndefined();
  const clock = Date.now;
  try {
    const next = mobileReturn(challenge, 'user').split('=')[1];
    Date.now = () => clock() + 91_000;
    expect(redeemMobile({ code: next, verifier })).toBeUndefined();
  } finally {
    Date.now = clock;
  }
});
