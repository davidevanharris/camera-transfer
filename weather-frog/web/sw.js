// Weather Frog service worker. Caches the app itself and the drawings (animals and landscapes) so the app opens offline.
// It never stores weather, radar or map responses: the app keeps its own last forecast in localStorage.
const VERSION = "wf-web-19";
// Drawings live in their own cache so an app update does not throw them away.
// Bump ART if a picture is ever replaced under the same file name: drawings are answered cache first, so it would otherwise never refresh.
const ART = "wf-art-1";
// The animals' recordings (sounds/*.m4a) are not part of the shell: each is kept the first time it is played, in its
// own cache, so an app update does not throw them away. Bump SOUNDS if a recording is replaced under the same name.
const SOUNDS = "wf-sounds-1";
// Study levels 3 to 6 (data/lang/<code>.level<N>.json) are not in the shell: each is kept the first time a learner opens it,
// in its own cache, so an app update does not throw it away (js/langplus/adv/load.js uses the same name). Bump LEVELS if a level file is replaced.
const LEVELS = "wf-lang-levels-1";
const SHELL = ["./", "index.html", "css/app.css", "js/app.js", "js/state.js", "js/util.js", "js/animals.js", "js/brain.js", "js/data.js",
  "js/forecast.js", "js/animalcard.js", "js/album.js","js/motion.js", "js/movement-choice.js", "js/plan.js", "js/planner.js", "js/radar.js", "js/radarfield.js", "js/conservation.js", "js/learn.js", "js/animal-home-weather.js","js/language.js", "js/langpics.js", "js/language-honesty.js", "js/privacy-page.js", "css/honesty.css", "css/language.css", "css/langplus.css", "js/langplus/store.js", "js/langplus/pick.js", "js/langplus/context.js", "js/langplus/runner.js", "js/langplus/registry.js", "js/langplus/level.js", "js/langplus/stage.js", "js/stage-tricks.js", "js/stage-page.js", "css/stage.css",
  "js/scene.js", "css/langplus-chat.css", "js/langplus/chant.js", "js/langplus/chat.js", "js/langplus/ears.js", "js/langplus/grownup.js", "js/langplus/placement.js", "js/langplus/reporter.js", "js/langplus/sounds.js", "js/doing-captions.js", "js/data/doing.js","js/follow-finger.js", "js/slide-through-day.js","js/four-spot-celebration.js", "js/thunder-flinch.js", "js/artstyles.js", "js/critters.js", "js/voice.js", "js/voice-ui.js", "js/data/sounds.js","js/fetch-the-hat.js", "js/day-length.js", "js/today-vs-usual.js","js/auto-retry.js","js/puddles-snow-caps.js", "js/scene3d.js", "js/mesh3d.js", "js/data/models3d.js", "js/data/rigs.js", "js/data/photos.js", "js/data/photorigs.js", "js/gate.js", "js/speak.js", "js/pronounce.js", "css/speak.css", "js/glossary.js","js/why.js", "js/read-it-to-me.js", "js/diary.js", "js/pretend-weather.js", "js/wind-you-can-see.js", "js/hideseek.js", "js/stage-tricks.js", "js/voice.js", "js/langplus/build.js", "js/langplus/frogsays.js", "js/langplus/garden.js", "js/langplus/hop.js", "js/langplus/listentap.js", "js/langplus/gap.js", "js/langplus/sayit.js", "js/langplus/spell.js", "js/langplus/story.js", "js/langplus/level2.js", "js/langplus/units.js", "css/units.css", "css/langplus-garden.css", "css/langplus-sayit.css", "js/data/animals.js", "js/data/landscapes.js", "js/geo/store.js", "js/geo/loader.js", "js/geo/geomath.js", "js/geo/ui.js", "js/geo/registry.js", "js/geo/hub.js", "css/geo.css", "data/geo/world.json", "data/geo/world-shapes.json", "data/geo/country-template.json", "js/geo/map.js", "js/geo/country.js", "js/geo/flag.js", "js/geo/gc-kit.js", "js/geo/weather.js", "js/geo/quiz.js", "js/geo/reward.js", "js/geo/parts/where.js", "js/geo/parts/map.js", "js/geo/parts/land.js", "js/geo/parts/climate.js", "js/geo/parts/animals.js", "js/geo/parts/people.js", "js/geo/parts/landuse.js", "js/geo/parts/history.js", "js/geo/parts/flag.js", "js/geo/parts/words.js", "js/geo/act/findit.js", "js/geo/act/compass.js", "js/geo/act/compare.js", "js/geo/act/flagpaint.js", "js/geo/act/climategraph.js", "js/geo/act/journey.js", "js/geo/act/habitat.js", "css/geo-map.css", "css/geo-country.css", "css/geo-play.css", "js/geo/advmath.js", "js/geo/advanced.js", "css/geo-advanced.css", "data/geo/countries/pa.json", "js/langplus/advanced.js", "js/langplus/adv/core.js", "js/langplus/adv/load.js", "js/langplus/adv/state.js", "js/langplus/adv/ui.js", "js/langplus/adv/drill.js", "js/langplus/adv/reader.js", "js/langplus/adv/grammar.js", "js/langplus/adv/write.js", "js/langplus/adv/older.js", "css/langplus-advanced.css", "data/lang/advanced-framework.json", "js/langplus/script.js", "manifest.webmanifest", "icons/icon-192.png", "icons/icon-512.png"];
const LEAFLET = "https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/";

self.addEventListener("install", (e) => {
  e.waitUntil(caches.open(VERSION).then((c) => c.addAll([...new Set(SHELL)]))   /* a file listed twice would make addAll fail and the app never work offline */.then(() => self.skipWaiting()));
});
self.addEventListener("activate", (e) => {
  e.waitUntil(caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== VERSION && k !== ART && k !== SOUNDS && k !== LEVELS).map((k) => caches.delete(k)))).then(() => self.clients.claim()));
});

// One recording: from its cache, or the whole file from the network the first time (kept from then on, so it plays
// offline). A player asks for a recording in parts (a Range request), and a part cannot be put in a cache, so the
// whole file is kept and the part asked for is cut from it.
async function sound(req) {
  const cache = await caches.open(SOUNDS);
  let full = await cache.match(req.url);
  if (!full) {
    const res = await fetch(req.url);
    if (res.status !== 200) return fetch(req);   // not there, or not a whole file: let the browser see the real answer
    await cache.put(req.url, res.clone());
    full = res;
  }
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.get("range") || "");
  if (!range || (range[1] === "" && range[2] === "")) return full;
  const buf = await full.arrayBuffer(), size = buf.byteLength;
  const start = range[1] === "" ? Math.max(0, size - +range[2]) : +range[1];
  const end = range[1] === "" || range[2] === "" ? size - 1 : Math.min(+range[2], size - 1);
  if (start > end || start >= size) return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}` } });
  return new Response(buf.slice(start, end + 1), { status: 206, statusText: "Partial Content", headers: {
    "Content-Type": full.headers.get("Content-Type") || "audio/mp4", "Content-Range": `bytes ${start}-${end}/${size}`,
    "Content-Length": String(end - start + 1), "Accept-Ranges": "bytes" } });
}

self.addEventListener("fetch", (e) => {
  const req = e.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  const same = url.origin === self.location.origin;
  // The Leaflet library (not data) may be kept so the radar screen opens faster.
  if (!same && !req.url.startsWith(LEAFLET)) return; // weather, radar, map tiles: straight to the network
  if (same && req.mode === "navigate") {
    // Pages: network first, fall back to the saved app.
    e.respondWith(fetch(req).then((res) => { const copy = res.clone(); caches.open(VERSION).then((c) => c.put("index.html", copy)); return res; })
      .catch(() => caches.match("index.html")));
    return;
  }
  if (same && /\/sounds\/[^/]+\.m4a$/.test(url.pathname)) {
    e.respondWith(sound(req).catch(() => fetch(req)));   // anything unexpected: the plain network answer, as without a worker
    return;
  }
  if (same && /\/data\/lang\/[a-z]+\.level[3-6]\.json$/.test(url.pathname)) {
    // A study level: from its cache, else the network (kept from then on). Files of a megabyte are not fetched again in the background.
    e.respondWith(caches.open(LEVELS).then((c) => c.match(req, { ignoreSearch: true }).then((hit) =>
      hit || fetch(req).then((res) => { if (res.ok) c.put(req, res.clone()); return res; }))).catch(() => fetch(req)));
    return;
  }
  if (same && url.pathname.includes("/sprites/")) {
    // Drawings never change: cache first, kept in their own cache (ART) across app updates.
    e.respondWith(caches.match(req).then((hit) => hit || fetch(req).then((res) => { if (res.ok) { const copy = res.clone(); caches.open(ART).then((c) => c.put(req, copy)); } return res; })));
    return;
  }
  // App files and Leaflet: answer from the cache at once, refresh it in the background. (The 3D animal models in
  // models3d/ go this way too, skin pictures included: each is kept the first time it is used, and a rebuilt model replaces the old one.)
  e.respondWith(caches.match(req, { ignoreSearch: same }).then((hit) => {
    const net = fetch(req).then((res) => { if (res.ok || res.type === "opaque") { const copy = res.clone(); caches.open(VERSION).then((c) => c.put(req, copy)); } return res; }).catch(() => hit);
    return hit || net;
  }));
});
