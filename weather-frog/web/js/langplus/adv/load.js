// Language Animals levels 3 to 6: getting the files. Only the app's own files are ever asked for, and a level file
// is asked for only when data/lang/index.json lists it under "levels" (so nothing missing is requested blind).
// A level file that is opened is kept in its own cache (LEVEL_CACHE) so it works offline from then on; sw.js answers
// level files from that cache first. Every function returns null or an empty answer on any failure; none throws.
import { checkLevelFile } from "./core.js";

export const FRAMEWORK_URL = "data/lang/advanced-framework.json";
export const INDEX_URL = "data/lang/index.json";
export const LEVEL_CACHE = "wf-lang-levels-1"; // the same name is in sw.js
export const levelUrl = (code, n) => `data/lang/${code}.level${n}.json`;

let fwP = null, idxP = null;
const levelP = new Map(), basicsP = new Map();

async function getJSON(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(String(res.status));
  return res.json();
}
/** For tests: forget what has been loaded. */
export function _forget() { fwP = null; idxP = null; levelP.clear(); basicsP.clear(); }

export function loadIndex() {
  if (!idxP) idxP = getJSON("data/lang/index.json").then((i) => (i && typeof i === "object" ? i : {})).catch(() => ({}));
  return idxP;
}
/** levelsListed(code) -> the level numbers (3 and up) that index.json says exist for this language. */
export async function levelsListed(code) {
  const i = await loadIndex();
  const l = i && i.levels && typeof i.levels === "object" ? i.levels[code] : null;
  return Array.isArray(l) ? l.map(Number).filter((n) => Number.isInteger(n) && n >= 3 && n <= 6) : [];
}
/** loadFramework() -> the framework, or null. Asked once. */
export function loadFramework() {
  if (!fwP) fwP = getJSON("data/lang/advanced-framework.json").then((f) => (f && f.version === 1 && Array.isArray(f.levels) ? f : null)).catch(() => null);
  return fwP;
}
/** loadLevel(code, n) -> the checked level document, or null ("This level is not ready yet"). */
export function loadLevel(code, n) {
  const key = code + ":" + n;
  if (!levelP.has(key)) {
    levelP.set(key, (async () => {
      const listed = await levelsListed(code);
      if (!listed.includes(Number(n))) return null;
      const url = levelUrl(code, n);
      try {
        const res = await fetch(url);
        if (!res.ok) return null;
        const copy = res.clone();
        const doc = await res.json();
        const fw = await loadFramework();
        if (!checkLevelFile(doc, code, n, fw).ok) return null;
        keep(url, copy);
        return doc;
      } catch (e) { return null; }
    })());
    // A failure is not remembered, so a later try (back online) can work.
    levelP.get(key).then((d) => { if (!d) levelP.delete(key); });
  }
  return levelP.get(key);
}
/** The level documents already loaded (no request is made). */
export async function loadedLevels(code, levels) {
  const out = [];
  for (const n of levels) { const p = levelP.get(code + ":" + n); if (p) { const d = await p; if (d) out.push(d); } }
  return out;
}
function keep(url, res) {
  try {
    if (typeof caches === "undefined") return;
    caches.open(LEVEL_CACHE).then((c) => c.put(new URL(url, document.baseURI).href, res)).catch(() => {});
  } catch (e) { /* no cache: it simply is not saved */ }
}
/** isSaved(code, n) -> true when the level file is kept for offline use. */
export async function isSaved(code, n) {
  try {
    if (typeof caches === "undefined") return false;
    const c = await caches.open(LEVEL_CACHE);
    return !!(await c.match(new URL(levelUrl(code, n), document.baseURI).href));
  } catch (e) { return false; }
}
/** loadBasics(code) -> [level 1 document, level 2 document?] for the Foundations list and the reader's last look. */
export function loadBasics(code) {
  if (!basicsP.has(code)) {
    basicsP.set(code, (async () => {
      const i = await loadIndex();
      const out = [];
      if (Array.isArray(i.languages) && i.languages.includes(code)) {
        try { const d = await getJSON(`data/lang/${code}.json`); if (d) out.push({ ...d, code, level: 1 }); } catch (e) { /* none */ }
      }
      if (Array.isArray(i.level2) && i.level2.includes(code)) {
        try { const d = await getJSON(`data/lang/${code}.level2.json`); if (d) out.push({ ...d, code, level: 2, units: undefined }); } catch (e) { /* none */ }
      }
      return out;
    })());
  }
  return basicsP.get(code);
}
