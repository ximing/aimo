import { once } from 'node:events';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import express from 'express';

import { webAssets } from '../middlewares/web-assets.js';

it('revalidates the desktop start page and still caches versioned assets', async () => {
  const directory = mkdtempSync(path.join(tmpdir(), 'aimo-web-'));
  const app = express();
  app.use(webAssets(directory));
  const server = app.listen(0, '127.0.0.1');
  try {
    await once(server, 'listening');
    const address = server.address();
    if (!address || typeof address === 'string') throw new Error('Missing test address');
    const origin = `http://127.0.0.1:${address.port}`;
    writeFileSync(path.join(directory, 'index.html'), '<script src="/index-123.js"></script>');
    for (const route of ['/', '/index.html']) {
      const response = await fetch(origin + route, { method: 'HEAD' });
      expect(response.status).toBe(200);
      expect(response.headers.get('cache-control')).toBe('no-cache');
    }
    for (const file of ['index-123.js', 'index-123.css']) {
      writeFileSync(path.join(directory, file), '/* test */');
      const asset = await fetch(`${origin}/${file}`, { method: 'HEAD' });
      expect(asset.headers.get('cache-control')).toBe('public, max-age=31536000, immutable');
    }
  } finally {
    server.close();
    rmSync(directory, { recursive: true, force: true });
  }
});
