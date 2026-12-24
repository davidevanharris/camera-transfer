// The Animal album and the secret spot map.
// The album shows every animal: the ones that have visited with their picture and both names (a tap opens
// "Learn more"), the others as a grey shape with the wild place they live in. The map shows every wild place
// with four dots, one for each secret spot; a dot fills in when its spot is found, and stays filled on later days.
// Everything is kept on this device only (the storage wrapper in util.js): animals met under "wf-met"
// (animalcard.js), secret spots under "wf-album". Nothing is counted or scored, and nothing is ever taken away.
import { store, esc } from "./util.js";
import { S } from "./state.js";
import { LANDSCAPES, animalById, spriteStyle, landImage } from "./animals.js";
import { metIds } from "./animalcard.js";

export const ALBUM_KEY = "wf-album";
export const ALBUM_WORDS = {
  title: "Animal album",
  intro: "Every animal that visits is kept here. The album stays on this device.",
  animals: "Animals",
  unmet: "Not met yet",
  map: "Secret spot map",
  mapIntro: "Each wild place has four secret spots. A dot fills in when you find one.",
  none: "Four secret spots are hiding here.",
  back: "Forecast",
};
export const livesIn = (land) => `Lives in: ${land ? land.title : ""}`;
// The words under a wild place: the spots found there by name, never a number.
export function foundLine(land, found) {
  const names = (land.spots || []).filter((s, n) => found.includes(n)).map((s) => s.name);
  return names.length ? `Found: ${names.join(", ")}.` : ALBUM_WORDS.none;
}

// ---------------- What is remembered ----------------
// { land id: [spots found, 0 to 3, in order] }. Unknown places and anything that is not a spot number are dropped.
export function cleanSpots(saved) {
  const src = saved && typeof saved === "object" && saved.spots && typeof saved.spots === "object" ? saved.spots : {}, out = {};
  for (const l of LANDSCAPES) {
    const a = Array.isArray(src[l.id]) ? [...new Set(src[l.id].filter((n) => Number.isInteger(n) && n >= 0 && n < 4))].sort() : [];
    if (a.length) out[l.id] = a;
  }
  return out;
}
let spots = null;
export function albumSpots() { if (!spots) spots = cleanSpots(store.get(ALBUM_KEY, null)); return spots; }
// scene.js calls this the first time a secret spot is found on a day. The design demo is pretend, so it keeps
// nothing; inside the iPhone app the app itself keeps the album (the scene page tells it about each spot).
export function noteSpot(landId, n) {
  if (S.demo || S.embedded || !LANDSCAPES.some((l) => l.id === landId) || !(Number.isInteger(n) && n >= 0 && n < 4)) return false;
  const all = albumSpots(), had = all[landId] || [];
  if (had.includes(n)) return false;
  all[landId] = [...had, n].sort();
  store.set(ALBUM_KEY, { spots: all });
  return true;
}

// ---------------- The screen ----------------
function animalTile(s, land, met) {
  if (met) {
    return `<li><button type="button" class="altile" data-album="${esc(s.id)}" aria-haspopup="dialog" aria-label="${esc(s.common)}, ${esc(s.latin)}">` +
      `<span class="althumb" aria-hidden="true" style="${spriteStyle(s, 0)}"></span><span class="alname">${esc(s.common)}</span><i class="allatin" lang="la">${esc(s.latin)}</i></button></li>`;
  }
  return `<li><div class="altile unmet" data-unmet="${esc(s.id)}"><span class="althumb" aria-hidden="true" style="${spriteStyle(s, 0)}"></span>` +
    `<span class="alname">${ALBUM_WORDS.unmet}</span><span class="allives">${esc(livesIn(land))}</span></div></li>`;
}
function mapRow(l, found) {
  const dots = l.spots.slice(0, 4).map((sp, n) => `<span class="aldot${found.includes(n) ? " on" : ""}" data-dot="${n}" style="left:${(sp.x * 100).toFixed(1)}%"></span>`).join("");
  return `<li class="almap" data-land="${esc(l.id)}"><div class="alpic" aria-hidden="true"><img src="${esc(landImage(l))}" alt="" loading="lazy" decoding="async">${dots}</div>` +
    `<h3 class="alland">${esc(l.title)}</h3><p class="alfound">${esc(foundLine(l, found))}</p></li>`;
}
export function albumHTML(met = metIds(), found = albumSpots()) {
  const tiles = LANDSCAPES.map((l) => l.animals.map(animalById).filter(Boolean).map((s) => animalTile(s, l, met.has(s.id))).join("")).join("");
  return `<p class="groupfoot">${ALBUM_WORDS.intro}</p>` +
    `<h2 class="grouphead" id="h-alanimals">${ALBUM_WORDS.animals}</h2><ul class="algrid" id="albumAnimals" aria-labelledby="h-alanimals">${tiles}</ul>` +
    `<h2 class="grouphead" id="h-almap">${ALBUM_WORDS.map}</h2><p class="groupfoot">${ALBUM_WORDS.mapIntro}</p>` +
    `<ul class="almaps" id="albumMap" aria-labelledby="h-almap">${LANDSCAPES.map((l) => mapRow(l, found[l.id] || [])).join("")}</ul>`;
}

const CSS = `
.albumgo{margin:12px 0 0}
.albumbtn{display:inline-flex;align-items:center;min-height:44px;padding:0 18px;border-radius:22px;background:#fff;color:#0f3d35;font-weight:700}
.algrid,.almaps{list-style:none;margin:0 16px 8px;padding:0;display:grid;gap:10px}
.algrid{grid-template-columns:repeat(auto-fill,minmax(132px,1fr))}
.almaps{grid-template-columns:repeat(auto-fill,minmax(240px,1fr))}
.altile{display:flex;flex-direction:column;align-items:center;gap:4px;width:100%;height:100%;min-height:150px;padding:12px 8px;border-radius:14px;background:var(--group);color:var(--plain-ink);text-align:center}
.althumb{width:72px;height:72px;flex:none;background-repeat:no-repeat;background-size:500% 200%}
.alname{font-weight:700;line-height:1.25}
.allatin,.allives{font-size:.875rem;color:var(--muted);line-height:1.3}
.altile.unmet .althumb{filter:brightness(0) invert(.55);opacity:.55}
.altile.unmet .alname{font-weight:600;color:var(--muted)}
.almap{background:var(--group);border-radius:14px;overflow:hidden;padding:0 0 10px}
.alpic{position:relative;height:92px;overflow:hidden;background:var(--rule)}
.alpic img{width:100%;height:100%;object-fit:cover;display:block}
.aldot{position:absolute;bottom:8px;width:16px;height:16px;margin-left:-8px;border-radius:50%;border:2px solid #fff;background:rgba(0,0,0,.35);box-shadow:0 0 0 1px rgba(0,0,0,.45)}
.aldot.on{background:#ffd54a}
.alland{margin:8px 12px 2px;font-size:1rem;line-height:1.25}
.alfound{margin:0 12px;font-size:.875rem;color:var(--muted);line-height:1.35}
`;

// Puts the album's screen, its button on "Meet today's animals" and its styles into the page (once).
export function initAlbum() {
  if (typeof document === "undefined" || document.getElementById("tab-album")) return;
  const main = document.getElementById("main"), card = document.getElementById("meetCard");
  if (!main) return;
  const st = document.createElement("style"); st.id = "albumCss"; st.textContent = CSS; document.head.appendChild(st);
  const sec = document.createElement("section");
  sec.className = "screen plain"; sec.id = "tab-album"; sec.hidden = true;
  sec.setAttribute("role", "region"); sec.setAttribute("aria-labelledby", "h-album");
  sec.innerHTML = `<button type="button" class="back" id="albumBack">‹ ${ALBUM_WORDS.back}</button>` +
    `<h1 class="title" id="h-album" tabindex="-1">${ALBUM_WORDS.title}</h1><div id="albumBody"></div>`;
  main.appendChild(sec);
  if (card) {
    const p = document.createElement("p"); p.className = "albumgo";
    p.innerHTML = `<button type="button" class="albumbtn" id="openAlbum">${ALBUM_WORDS.title}</button>`;
    card.appendChild(p);
  }
  // What tests read: the animals met and the secret spots kept, as the album would show them.
  window.__wfAlbum = () => ({ met: [...metIds()].sort(), spots: JSON.parse(JSON.stringify(albumSpots())) });
}
export function renderAlbum() { const box = document.getElementById("albumBody"); if (box) box.innerHTML = albumHTML(); }

// A click anywhere in the app, asked before the app's own rules. True: the album has dealt with it.
// app: { showTab(name), openCard(id, ...selectors to put the focus back on) }.
export function albumClick(t, app) {
  const focus = (id) => { const el = document.getElementById(id); if (el) el.focus(); };
  if (t.id === "openAlbum") { app.showTab("album"); focus("h-album"); return true; }
  if (t.id === "albumBack") { app.showTab("forecast"); focus("openAlbum"); return true; }
  if (t.dataset.album) { app.openCard(t.dataset.album, `#albumAnimals [data-album="${t.dataset.album}"]`); return true; }
  return false;
}
