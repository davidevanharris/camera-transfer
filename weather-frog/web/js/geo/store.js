// Geography Animals: what is kept on this device (docs/geography-animals-spec.md 1.2, 4.5, 5.2).
// One localStorage entry, "wf-geo:v1": the age or grade chosen, the band, the parts seen and the stamps collected.
// Nothing else is stored, and nothing here is ever sent anywhere. No imports, so node can load the pure parts.

export const GEO_KEY = "wf-geo:v1";
export const BANDS = [1, 2, 3, 4];
export const AGES = [5, 6, 7, 8, 9, 10, 11, 12, 13, 14];
export const GRADES = ["K", 1, 2, 3, 4, 5, 6, 7, 8];
const DEFAULT_NEED = 5;
const DAY = /^\d{4}-\d{2}-\d{2}$/;

// {kind: "age" | "grade" | "older", value} -> 1..4, or null when it makes no sense.
// Ages 5-6 -> 1, 7-8 -> 2, 9-11 -> 3, 12-14 -> 4; grades K-1 -> 1, 2-3 -> 2, 4-5 -> 3, 6-8 -> 4; "older" -> 4.
export function bandFor(pick) {
  if (!pick || typeof pick !== "object") return null;
  if (pick.kind === "older") return 4;
  if (pick.kind === "age") {
    const a = typeof pick.value === "string" && /^\d+$/.test(pick.value) ? +pick.value : pick.value;
    if (!AGES.includes(a)) return null;
    return a <= 6 ? 1 : a <= 8 ? 2 : a <= 11 ? 3 : 4;
  }
  if (pick.kind === "grade") {
    let g = pick.value;
    if (typeof g === "string") g = /^k$/i.test(g.trim()) ? 0 : /^\d+$/.test(g.trim()) ? +g : NaN;
    if (!(Number.isInteger(g) && g >= 0 && g <= 8)) return null;
    return g <= 1 ? 1 : g <= 3 ? 2 : g <= 5 ? 3 : 4;
  }
  return null;
}

// The pick as it is saved: grade K as "K", numbers as numbers, "older" with value null.
function cleanPick(pick) {
  if (bandFor(pick) == null) return null;
  if (pick.kind === "older") return { kind: "older", value: null };
  if (pick.kind === "age") return { kind: "age", value: +pick.value };
  const g = typeof pick.value === "string" && /^k$/i.test(pick.value.trim()) ? "K" : +pick.value;
  return { kind: "grade", value: g === 0 ? "K" : g };
}

const fresh = () => ({ v: 1, pick: null, band: null, seen: {}, stamps: {} });
let mem = null;
const listeners = new Set();
const needs = {};   // iso2 -> parts needed for its stamp (from setStampNeed)

function ls() { try { return typeof localStorage !== "undefined" ? localStorage : null; } catch (e) { return null; } }

function load() {
  if (mem) return mem;
  mem = fresh();
  let raw = null;
  try { const s = ls(); raw = s ? JSON.parse(s.getItem(GEO_KEY) || "null") : null; } catch (e) { raw = null; }
  if (!raw || typeof raw !== "object" || raw.v !== 1) return mem;
  mem.pick = cleanPick(raw.pick);
  mem.band = BANDS.includes(raw.band) ? raw.band : mem.pick ? bandFor(mem.pick) : null;
  if (raw.seen && typeof raw.seen === "object") {
    for (const [k, v] of Object.entries(raw.seen)) {
      if (!Array.isArray(v)) continue;
      const ids = [...new Set(v.filter((x) => typeof x === "string" && x))];
      if (ids.length) mem.seen[k.toLowerCase()] = ids;
    }
  }
  if (raw.stamps && typeof raw.stamps === "object") {
    for (const [k, v] of Object.entries(raw.stamps)) if (typeof v === "string" && DAY.test(v)) mem.stamps[k.toLowerCase()] = v;
  }
  return mem;
}

function save() {
  try { const s = ls(); if (s) s.setItem(GEO_KEY, JSON.stringify(mem)); } catch (e) { /* private mode or full: keep going in memory */ }
  for (const fn of [...listeners]) { try { fn(mem); } catch (e) { /* a listener's trouble is its own */ } }
}

const code = (iso2) => String(iso2 || "").trim().toLowerCase();
function today() {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

export function getPick() { const p = load().pick; return p ? { ...p } : null; }

export function setPick(pick) {
  const clean = cleanPick(pick);
  if (!clean) return null;
  const m = load();
  m.pick = clean; m.band = bandFor(clean);
  save();
  return m.band;
}

export function getBand() { return load().band; }

// "Easier words" (-1) / "More detail" (+1): moves the band, never the recorded age.
export function nudgeBand(by) {
  const m = load();
  const base = m.band || (m.pick ? bandFor(m.pick) : 1) || 1;
  const next = Math.max(1, Math.min(4, base + (by > 0 ? 1 : by < 0 ? -1 : 0)));
  if (next !== m.band) { m.band = next; save(); }
  return next;
}

// A band-text object {b1, b2?, b3?, b4?} (or a plain string) -> the text for this band: its own, else the nearest
// lower one. "" when there is none.
export function bandText(text, band) {
  if (typeof text === "string") return text;
  if (!text || typeof text !== "object") return "";
  const b = BANDS.includes(band) ? band : 1;
  for (let i = b; i >= 1; i--) { const t = text["b" + i]; if (typeof t === "string" && t.trim()) return t; }
  return "";
}

export function shows(item, band) {
  if (!item || typeof item !== "object") return false;
  const b = BANDS.includes(band) ? band : 1;
  return (item.minBand || 1) <= b && b <= (item.maxBand || 4);
}

export function setStampNeed(iso2, need) {
  const n = Math.round(+need);
  needs[code(iso2)] = n >= 1 ? n : DEFAULT_NEED;
}

// -> true when this made the stamp newly collected.
export function markSeen(iso2, partId) {
  const c = code(iso2);
  if (!c || typeof partId !== "string" || !partId) return false;
  const m = load();
  const list = m.seen[c] || (m.seen[c] = []);
  if (!list.includes(partId)) { list.push(partId); save(); }
  return collectIfReady(c, needs[c] || DEFAULT_NEED);
}

export function seenParts(iso2) { return (load().seen[code(iso2)] || []).slice(); }
export function hasStamp(iso2) { return !!load().stamps[code(iso2)]; }

// Newest first. Stamps from the same day: the one collected last comes first.
export function stamps() {
  const all = Object.entries(load().stamps).map(([iso2, day]) => ({ iso2, day })).reverse();
  return all.sort((a, b) => (a.day < b.day ? 1 : a.day > b.day ? -1 : 0));
}

export function collectIfReady(iso2, need) {
  const c = code(iso2), m = load();
  if (!c || m.stamps[c]) return false;
  const n = Math.round(+need) >= 1 ? Math.round(+need) : DEFAULT_NEED;
  if ((m.seen[c] || []).length < n) return false;
  m.stamps[c] = today();
  save();
  return true;
}

// "Start again": clears this one entry only.
export function resetGeo() {
  try { const s = ls(); if (s) s.removeItem(GEO_KEY); } catch (e) { /* ignore */ }
  mem = fresh();
  for (const fn of [...listeners]) { try { fn(mem); } catch (e) { /* ignore */ } }
}

export function onChange(fn) {
  if (typeof fn !== "function") return () => {};
  listeners.add(fn);
  return () => listeners.delete(fn);
}

// Tests: drop the in-memory copy so the next read comes from localStorage.
export function _forget() { mem = null; }
