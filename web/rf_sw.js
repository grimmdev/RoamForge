// RoamForge custom offline-first Service Worker for PWA & Chromebook offline usage.
// Static app shell and WebAssembly binaries are cached for offline launches;
// LAN printer proxy and API calls always go straight to the network.

const CACHE_NAME = 'roamforge-offline-v1';

const APP_SHELL = [
  './',
  './index.html',
  './manifest.json',
  './favicon.png',
  './flutter_bootstrap.js',
  './icons/Icon-192.png',
  './icons/Icon-512.png',
];

const OPTIONAL_WASM_ASSETS = [
  './engine/manifest.json',
  './engine/engine-st.mjs',
  './engine/engine-st.wasm',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(async (cache) => {
      await cache.addAll(APP_SHELL);
      // Optional Wasm slicer assets are precached when hosted alongside the web app.
      await Promise.allSettled(
        OPTIONAL_WASM_ASSETS.map((url) =>
          fetch(url).then((resp) => (resp.ok ? cache.put(url, resp) : null))
        )
      );
    }).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((k) => k !== CACHE_NAME)
            .map((k) => caches.delete(k))
        )
      )
      .then(() => self.clients.claim())
  );
});

function isLiveApiRequest(url) {
  return (
    url.pathname.startsWith('/proxy/') ||
    url.pathname.startsWith('/mcp') ||
    url.pathname.startsWith('/slice') ||
    url.pathname.startsWith('/health') ||
    url.pathname.startsWith('/inspect/')
  );
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;

  const url = new URL(req.url);
  if (url.origin !== self.location.origin || isLiveApiRequest(url)) {
    return;
  }

  // Cache-first with background refresh for app shell, icons, JS, and .wasm files.
  event.respondWith(
    caches.match(req).then((cached) => {
      const networkFetch = fetch(req)
        .then((resp) => {
          if (resp && resp.ok && resp.status === 200) {
            const copy = resp.clone();
            caches.open(CACHE_NAME).then((cache) => cache.put(req, copy));
          }
          return resp;
        })
        .catch(() => cached || caches.match('./index.html'));

      return cached || networkFetch;
    })
  );
});
