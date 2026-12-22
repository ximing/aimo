import express from 'express';

export function webAssets(publicPath: string): express.RequestHandler {
  return express.static(publicPath, {
    maxAge: '1d',
    etag: false,
    setHeaders(response, file) {
      // The desktop WebView keeps its HTTP cache across app upgrades.
      // Always revalidate the HTML that selects the current hashed bundles.
      if (file.endsWith('.html')) {
        response.setHeader('Cache-Control', 'no-cache');
      } else if (/\.(js|css)$/.test(file)) {
        response.setHeader('Cache-Control', 'public, max-age=31536000, immutable');
      }
    },
  });
}
