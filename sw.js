// Service worker : garde l'application et les fonds de carte déjà vus disponibles hors connexion.
const APP = 'collecte-app-v32';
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

  // Application : réseau d'abord (pour les mises à jour), cache si hors ligne.
  // Les fichiers de l'appli sont revalidés auprès du serveur à chaque fois (pas de cache HTTP de 10 min).
  const net = url.origin === location.origin ? fetch(new Request(req, {cache: 'no-cache'})) : fetch(req);
  e.respondWith(net.then(res => {
    if (res.ok && (url.origin === location.origin || url.hostname === 'cdnjs.cloudflare.com' || url.hostname.includes('fonts.g'))) {
      const copy = res.clone(); caches.open(APP).then(c => c.put(req, copy));
    }
    return res;
  }).catch(() => caches.match(req).then(r => r || (req.mode === 'navigate' ? caches.match('./index.html') : Response.error()))));
});
