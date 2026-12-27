// Shows /offline.html when a page can't be reached, and does nothing else.
//
// Pages are deliberately not stored: boards are private and change live, so a
// saved copy could outlast a sign-out or pass off an old board as current.
// Everything except full page loads goes straight to the network untouched.
//
// Rename CACHE when offline.html changes, or installed copies keep the old one.
const CACHE = "offline-v1"
const OFFLINE_PAGE = "/offline.html"

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => cache.add(new Request(OFFLINE_PAGE, { cache: "reload" })))
      .then(() => self.skipWaiting())
  )
})

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((names) => Promise.all(names.filter((name) => name !== CACHE).map((name) => caches.delete(name))))
      .then(() => self.clients.claim())
  )
})

self.addEventListener("fetch", (event) => {
  if (event.request.mode !== "navigate" || event.request.method !== "GET") return

  event.respondWith(fetch(event.request).catch(() => caches.match(OFFLINE_PAGE)))
})
