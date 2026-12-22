import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const run = promisify(execFile);
const root = fileURLToPath(new URL('../', import.meta.url));

test(
  'macOS desktop card, private session, cache and drafts',
  { skip: process.platform !== 'darwin' },
  async (t) => {
    const dir = await mkdtemp(path.join(tmpdir(), 'aimo-mac-'));
    t.after(() => rm(dir, { recursive: true, force: true }));
    const binary = path.join(dir, 'desktop-card-test');
    await run(
      'clang',
      [
        '-O2',
        '-Wall',
        '-fobjc-arc',
        '-mmacosx-version-min=12.0',
        '-framework',
        'AppKit',
        '-framework',
        'WebKit',
        '-framework',
        'CoreGraphics',
        '-framework',
        'QuartzCore',
        '-framework',
        'ServiceManagement',
        '__tests__/mac-card.m',
        'src-tauri/macos/AIMOCardModel.m',
        '-o',
        binary,
      ],
      { cwd: root }
    );

    const posts = [];
    const unexpected = [];
    const calls = { first: 0, second: 0, daily: 0, past: 0 };
    const item = {
      memoId: 'm1',
      content: '今天沿着河边骑车，路过芦苇荡。拐过桥的时候，听见了好几种不同的鸟鸣。',
      createdAt: 1733875200000,
    };
    const other = { memoId: 'm2', content: '上次想法', createdAt: 1702339200000 };
    const server = createServer(async (req, res) => {
      const reply = (data, code = 0) => {
        res.setHeader('Content-Type', 'application/json');
        res.end(JSON.stringify({ code, data }));
      };
      if (req.url === '/login/logout') {
        res.setHeader('Set-Cookie', 'aimo_token=; HttpOnly; Path=/; Max-Age=0');
        res.setHeader('Content-Type', 'text/html');
        return res.end('<html>Signed out</html>');
      }
      if (req.url === '/login/first' || req.url === '/login/second') {
        res.setHeader(
          'Set-Cookie',
          'aimo_token=' + req.url.split('/').pop() + '; HttpOnly; Path=/; SameSite=Lax'
        );
        res.setHeader('Content-Type', 'text/html');
        return res.end('<html>Signed in</html>');
      }
      const uid = /^aimo_token=(first|second)$/.exec(req.headers.cookie ?? '')?.[1];
      if (uid && req.method === 'GET') {
        if (req.url === '/api/v1/user/info') {
          calls[uid]++;
          if (uid === 'first' && calls.first === 3) {
            res.writeHead(401).end();
            return;
          }
          return reply({ uid });
        }
        if (req.url === '/api/v1/insights/daily-recommendations') {
          calls.daily++;
          return reply({ items: [item, item, {}, null] });
        }
        if (req.url === '/api/v1/insights/on-this-day') {
          calls.past++;
          if (uid === 'second') {
            res.writeHead(503).end();
            return;
          }
          return reply({ items: [item, other] });
        }
      }
      if (uid === 'second' && req.method === 'POST' && req.url === '/api/v1/memos') {
        let body = '';
        req.setEncoding('utf8');
        for await (const chunk of req) body += chunk;
        posts.push(JSON.parse(body));
        if (posts.length === 1) return res.destroy();
        if (posts.length === 2) return reply(null, 5);
        if (posts.length === 3) {
          res.writeHead(307, { Location: '/should-not-follow' }).end();
          return;
        }
        return reply({ memo: { uid, memoId: 'm3' } });
      }
      unexpected.push([req.method, req.url]);
      res.writeHead(400).end();
    });
    await new Promise((resolve, reject) =>
      server.once('error', reject).listen(0, '127.0.0.1', resolve)
    );
    t.after(() => server.close());
    const origin = 'http://127.0.0.1:' + server.address().port;
    const { stdout } = await run(binary, [origin, path.join(root, 'src-tauri/icons/icon.icns')], {
      cwd: dir,
      timeout: 45000,
    });
    assert.match(stdout, /PASS desktop card/);
    assert.deepEqual(unexpected, []);
    assert.deepEqual(calls, { first: 3, second: 1, daily: 2, past: 2 });
    assert.deepEqual(
      posts,
      ['网络中断', '未成功的速记', '重定向', '速记一条\n第二行'].map((content) => ({
        type: 'text',
        content,
        isPublic: false,
      }))
    );
  }
);
