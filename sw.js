// Offline-Speicher fuer die Startseite (wie bei der Webshooter-Seite).
// Seite: zuerst Netz (immer aktuell), ohne Netz aus dem Speicher.
// Nur Dateien direkt im Hauptordner: die Unterseiten (/webshooter/, /physik/, ...) haben ihren eigenen Speicher.
// GitHub-API (Neu-Badge) und Google Fonts werden nie gespeichert.
const C = 'start-v1';
const FILES = ['/', '/index.html', '/sortable.min.js', '/manifest.webmanifest', '/icon.svg', '/favicon.ico', '/apple-touch-icon.png', '/icon-192.png', '/icon-512.png'];
self.addEventListener('install', e => {
  e.waitUntil((async () => {
    const c = await caches.open(C);
    for (const f of FILES) { try { await c.add(f); } catch (x) {} }
    self.skipWaiting();
  })());
});
self.addEventListener('activate', e => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) if (k.startsWith('start-') && k !== C) await caches.delete(k);
    await self.clients.claim();
  })());
});
self.addEventListener('fetch', e => {
  const r = e.request; if (r.method !== 'GET') return;
  const u = new URL(r.url);
  if (u.origin !== location.origin) return;
  if (u.pathname.split('/').length > 2) return;   // Unterseiten nicht anfassen
  e.respondWith(fetch(r, { cache: 'no-cache' }).then(res => {
    if (res.ok && res.status === 200) { const cl = res.clone(); caches.open(C).then(c => c.put(r, cl)); }
    return res;
  }).catch(() => caches.match(r, { ignoreSearch: true }).then(h => h || (r.mode === 'navigate' ? caches.match('/index.html') : Response.error()))));
});
