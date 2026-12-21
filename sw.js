// Service worker : garde l'application et les fonds de carte déjà vus disponibles hors connexion.
const APP = 'collecte-app-v41';
const TILES = 'collecte-tiles-v1';
const MAX_TILES = 3000;
const SHELL = [
  './', './index.html', './manifest.webmanifest', './icon.svg', './icon-192.png', './icon-512.png',
  './img/logo-sonaged.png', './img/logo-sonaged-blanc.png', './img/embleme-pastille.png',
  'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.css',
  'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.js',
];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(APP).then(c => c.addAll(SHELL)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== APP && k !== TILES).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.hostname.endsWith('supabase.co')) return; // jamais de cache pour l'API

  // Tuiles de carte : cache d'abord, puis réseau
  if (/tile\.openstreetmap\.org|arcgisonline\.com/.test(url.hostname)) {
    e.respondWith(caches.open(TILES).then(async c => {
      const hit = await c.match(req);
      if (hit) return hit;
      try {
        const res = await fetch(req);
        if (res.ok || res.type === 'opaque') {
          c.put(req, res.clone());
          c.keys().then(ks => { if (ks.length > MAX_TILES) ks.slice(0, ks.length - MAX_TILES).forEach(k => c.delete(k)); });
        }
        return res;
      } catch { return new Response('', {status: 504}); }
    }));
    return;
  }

  // Bibliothèques versionnées (Leaflet, polices) : cache d'abord, mise à jour en arrière-plan
  if (url.hostname === 'cdnjs.cloudflare.com' || url.hostname.startsWith('fonts.g')) {
    e.respondWith(caches.open(APP).then(async c => {
      const hit = await c.match(req);
      const net = fetch(req).then(res => { if (res.ok || res.type === 'opaque') c.put(req, res.clone()); return res; });
      if (hit) { e.waitUntil(net.catch(() => {})); return hit; }
      return net.catch(() => Response.error());
    }));
    return;
  }

  // Autres sites : réseau seulement
  if (url.origin !== location.origin) return;

  // Application : réseau d'abord pour les mises à jour, mais pas plus de 3 s d'attente :
  // au-delà, la version en cache s'affiche et la nouvelle est signalée dès qu'elle arrive.
  e.respondWith((async () => {
    const c = await caches.open(APP);
    const key = req.mode === 'navigate' ? './index.html' : req;
    const cached = await c.match(req, {ignoreSearch: req.mode === 'navigate'}) || (req.mode === 'navigate' ? await c.match('./index.html') : null);
    const net = fetch(new Request(req, {cache: 'no-cache'})).then(res => {
      if (res.ok) c.put(key, res.clone());
      return res;
    });
    if (!cached) return net.catch(() => Response.error());
    let late = false;
    const timer = new Promise(r => setTimeout(() => { late = true; r(null); }, 3000));
    const res = await Promise.race([net.catch(() => null), timer]);
    if (res && res.ok) return res;
    if (late && req.mode === 'navigate') e.waitUntil(net.then(async fresh => {
      if (!fresh.ok) return;
      const a = cached.headers.get('etag') || cached.headers.get('last-modified'), b = fresh.headers.get('etag') || fresh.headers.get('last-modified');
      if (a && b && a === b) return;
      for (const cl of await self.clients.matchAll({type: 'window'})) cl.postMessage('nouvelle-version');
    }).catch(() => {}));
    return cached;
  })());
});
