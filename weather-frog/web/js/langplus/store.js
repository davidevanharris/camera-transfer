// Language Animals "plus": what a child has met and how well each word is known. One record per language, kept in
// this browser only (localStorage, through util.js `store`). Nothing here is ever sent anywhere.
//
// The schedule is a kind Leitner system (boxes 0 to 5). A word only ever moves one box at a time, never falls
// below box 1 once met, and is promoted at most once a day. Every function takes an optional `now` (ms) for tests.
//
// Stored shape (the iPhone app keeps the same JSON):
//   { v: 1, lang, items: { "w:rain": { b, due, seen, n, ok, lapses, up, last, sk: { l: [right,total], r, s, b }, stars } },
//     days: { "2026-12-24": { n, ok, new, sec, spk } } }
// Days are local calendar dates. "due" for boxes 2 to 5 is 04:00 local time, INTERVAL_DAYS[box] calendar days ahead.
import { store as ls } from "../util.js";

export const INTERVAL_DAYS = [0, 0, 1, 3, 7, 21];
export const SOON_MS = 10 * 60 * 1000;
export const DAY_START_HOUR = 4;
export const KEEP_DAYS = 90;
export const SKILLS = ["l", "r", "s", "b"];
export const LEVEL_NAMES = ["new", "seed", "sprout", "bud", "flower"];
export const SETTINGS_KEY = "wf-lang-settings:v1";
export const progressKey = (code) => "wf-lang-progress:v1:" + code;
const DEFAULT_SETTINGS = { lang: "es", mic: false, slow: false, peek: "tap", newPerDay: 6, placed: {} };

const cache = new Map(); // code -> progress object
const listeners = new Set();
let settingsCache = null;

const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const int = (v, lo, hi, d = 0) => { const n = Math.floor(Number(v)); return Number.isFinite(n) ? Math.max(lo, Math.min(hi, n)) : d; };
const count = (v) => int(v, 0, Number.MAX_SAFE_INTEGER, 0);
const nowOr = (now) => (typeof now === "number" && Number.isFinite(now) ? now : Date.now());
const two = (n) => String(n).padStart(2, "0");

// The local calendar date of a moment, as "YYYY-MM-DD".
export function dayKey(now) {
  const d = new Date(nowOr(now));
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
}
// 04:00 local time, `days` calendar days after the day of `now`.
export function dueAfterDays(now, days) {
  const d = new Date(nowOr(now));
  return new Date(d.getFullYear(), d.getMonth(), d.getDate() + days, DAY_START_HOUR, 0, 0, 0).getTime();
}
export const levelOfBox = (b) => [0, 1, 2, 3, 4, 4][int(b, 0, 5, 0)];
// How many choices to offer for a word in this box.
export const choicesForBox = (b) => { const x = int(b, 0, 5, 0); return x <= 1 ? 2 : x <= 3 ? 3 : 4; };

function empty(code) { return { v: 1, lang: code, items: {}, days: {} }; }

// The progress for one language. A missing or damaged record loads as empty; this never throws.
export function load(code) {
  const c = String(code || "");
  if (cache.has(c)) return cache.get(c);
  let p = null;
  try { p = ls.get(progressKey(c), null); } catch (e) { p = null; }
  if (!isObj(p)) p = empty(c);
  if (!isObj(p.items)) p.items = {};
  if (!isObj(p.days)) p.days = {};
  p.v = 1; p.lang = c;
  cache.set(c, p);
  return p;
}
// For tests: forget what is in memory so the next call reads storage again.
export function _forget(code) { if (code == null) { cache.clear(); settingsCache = null; } else cache.delete(String(code)); }

// Fills the defaults into a stored item, in place, keeping any field this version does not know.
function tidy(it) {
  it.b = int(it.b, 0, 5, 0);
  it.due = Number.isFinite(Number(it.due)) ? Number(it.due) : 0;
  it.seen = count(it.seen); it.n = count(it.n); it.ok = count(it.ok); it.lapses = count(it.lapses);
  it.up = typeof it.up === "string" ? it.up : null;
  it.last = Number.isFinite(Number(it.last)) ? Number(it.last) : 0;
  if (!isObj(it.sk)) it.sk = {};
  for (const s of SKILLS) { const v = it.sk[s]; it.sk[s] = Array.isArray(v) ? [count(v[0]), count(v[1])] : [0, 0]; }
  it.stars = int(it.stars, 0, 3, 0);
  return it;
}
function ensure(p, key) {
  let it = p.items[key];
  if (!isObj(it)) { it = {}; p.items[key] = it; }
  return tidy(it);
}
function ensureDay(p, day) {
  let d = p.days[day];
  if (!isObj(d)) { d = {}; p.days[day] = d; }
  d.n = count(d.n); d.ok = count(d.ok); d.new = count(d.new); d.sec = count(d.sec); d.spk = count(d.spk);
  return d;
}
function prune(p) {
  const keys = Object.keys(p.days).sort();
  for (let i = 0; i < keys.length - KEEP_DAYS; i++) delete p.days[keys[i]];
}
function save(code, key) {
  const p = load(code);
  prune(p);
  ls.set(progressKey(String(code || "")), p);
  for (const fn of Array.from(listeners)) { try { fn(code, key); } catch (e) { /* a listener must not break saving */ } }
}

// A copy of one item's record with every default filled in (box 0 when the word has never been met).
export function item(code, key) {
  const it = load(code).items[key];
  const copy = isObj(it) ? JSON.parse(JSON.stringify(it)) : {};
  return tidy(copy);
}
export const level = (code, key) => levelOfBox(item(code, key).b);
export const box = (code, key) => item(code, key).b;

function outcome(it, prevBox, promoted) { return { box: it.b, prevBox, promoted, level: levelOfBox(it.b), due: it.due }; }

// The schedule itself. Changes the item in place; does not save.
function apply(p, key, skill, result, t) {
  const it = ensure(p, key), prev = it.b, today = dayKey(t), day = ensureDay(p, today);
  const sk = SKILLS.includes(skill) ? it.sk[skill] : null;
  let promoted = false;
  if (result === "right") {
    it.n++; it.ok++; day.n++; day.ok++;
    if (sk) { sk[0]++; sk[1]++; }
    if ((it.b <= 1 || t >= it.due) && it.up !== today) {
      it.b = Math.min(5, it.b + 1); it.up = today; promoted = true;
      it.due = it.b <= 1 ? t + SOON_MS : dueAfterDays(t, INTERVAL_DAYS[it.b]);
    } else if (it.b === 0) { it.b = 1; it.due = t + SOON_MS; }
  } else if (result === "helped") {
    it.n++; day.n++;
    if (sk) sk[1]++;
    if (it.b === 0) it.b = 1;
    it.due = t + SOON_MS;
  } else if (result === "wrong") {
    it.n++; it.lapses++; day.n++;
    if (sk) sk[1]++;
    it.b = Math.max(1, it.b - 1);
    it.due = t;
  } else { // "seen": looked at or heard, no question
    it.seen++;
    if (it.b === 0) { it.b = 1; it.due = t; }
  }
  if (prev === 0 && it.b > 0) day.new++;
  it.last = t;
  return outcome(it, prev, promoted);
}

// Records one answer. result: "right" (first try, no hint), "helped" (after a hint, a peek or a second try),
// "wrong", or "seen" (no question asked). skill: "l" listening, "r" reading, "s" speaking, "b" building.
export function record(code, key, { skill, result, now } = {}) {
  const res = ["right", "wrong", "helped", "seen"].includes(result) ? result : "seen";
  const out = apply(load(code), key, skill, res, nowOr(now));
  save(code, key);
  return out;
}
// A speaking try. Three stars count as "right", two as "helped", none or one as "seen": speaking is never "wrong".
export function recordSpeak(code, key, stars, now) {
  const s = int(stars, 0, 3, 0), t = nowOr(now), p = load(code);
  const out = apply(p, key, "s", s === 3 ? "right" : s === 2 ? "helped" : "seen", t);
  const it = ensure(p, key);
  it.stars = Math.max(it.stars, s);
  ensureDay(p, dayKey(t)).spk++;
  save(code, key);
  return out;
}

// Keys that are ready to practise again: met (box 1 or more) and due. Oldest due first, then the lowest box.
export function due(code, keys, { now, limit } = {}) {
  const t = nowOr(now), p = load(code), seenKeys = new Set(), list = [];
  (keys || []).forEach((k, i) => {
    if (seenKeys.has(k)) return; seenKeys.add(k);
    const it = p.items[k]; if (!isObj(it)) return;
    const b = int(it.b, 0, 5, 0), d = Number(it.due) || 0;
    if (b >= 1 && d <= t) list.push({ k, b, d, i });
  });
  list.sort((x, y) => x.d - y.d || x.b - y.b || x.i - y.i);
  const out = list.map((x) => x.k);
  return typeof limit === "number" ? out.slice(0, Math.max(0, limit)) : out;
}
// Keys never met (box 0), in the order given.
export function fresh(code, keys, limit) {
  const p = load(code), out = [], seenKeys = new Set();
  for (const k of keys || []) {
    if (seenKeys.has(k)) continue; seenKeys.add(k);
    const it = p.items[k];
    if (!isObj(it) || int(it.b, 0, 5, 0) === 0) out.push(k);
    if (typeof limit === "number" && out.length >= limit) break;
  }
  return typeof limit === "number" ? out.slice(0, Math.max(0, limit)) : out;
}
// How many more new words may be met today.
export function newLeftToday(code, now) {
  const d = load(code).days[dayKey(now)];
  return Math.max(0, int(settings().newPerDay, 0, 99, 6) - (isObj(d) ? count(d.new) : 0));
}
export function addTime(code, seconds, now) {
  const s = Math.round(Number(seconds));
  if (!Number.isFinite(s) || s <= 0) return;
  ensureDay(load(code), dayKey(now)).sec += s;
  save(code, null);
}

export function summary(code, keys, now) {
  const t = nowOr(now), p = load(code), list = Array.from(new Set(keys || []));
  const levels = [0, 0, 0, 0, 0], skills = { l: [0, 0], r: [0, 0], s: [0, 0], b: [0, 0] };
  let dueNow = 0;
  for (const k of list) {
    const it = item(code, k);
    levels[levelOfBox(it.b)]++;
    if (it.b >= 1 && it.due <= t) dueNow++;
    for (const s of SKILLS) { skills[s][0] += it.sk[s][0]; skills[s][1] += it.sk[s][1]; }
  }
  const d = p.days[dayKey(t)], today = { n: 0, ok: 0, new: 0, sec: 0, spk: 0 };
  if (isObj(d)) for (const f of Object.keys(today)) today[f] = count(d[f]);
  const week = [], base = new Date(t);
  for (let i = 6; i >= 0; i--) {
    const day = p.days[dayKey(new Date(base.getFullYear(), base.getMonth(), base.getDate() - i, 12).getTime())];
    week.push(isObj(day) && count(day.n) > 0);
  }
  return { total: list.length, levels, dueNow, today, week, skills };
}

// ---------------- Settings (one object for every language) ----------------
export function settings() {
  if (!settingsCache) {
    let s = null;
    try { s = ls.get(SETTINGS_KEY, null); } catch (e) { s = null; }
    if (!isObj(s)) s = {};
    settingsCache = s;
  }
  const s = settingsCache;
  if (typeof s.lang !== "string") s.lang = DEFAULT_SETTINGS.lang;
  s.mic = s.mic === true; // off unless a grown-up has turned it on
  s.slow = s.slow === true;
  s.peek = s.peek === "always" ? "always" : "tap";
  s.newPerDay = int(s.newPerDay, 0, 99, DEFAULT_SETTINGS.newPerDay);
  if (!isObj(s.placed)) s.placed = {};
  return s;
}
export function setSetting(name, value) {
  const s = settings();
  s[name] = value;
  settings(); // tidy again, so a bad value falls back to its default
  ls.set(SETTINGS_KEY, s);
  for (const fn of Array.from(listeners)) { try { fn(null, "setting:" + name); } catch (e) { /* ignore */ } }
  return s;
}

// Forget everything about one language (grown-up area only).
export function reset(code) {
  const c = String(code || "");
  cache.delete(c);
  ls.del(progressKey(c));
  const s = settings();
  if (s.placed[c]) { delete s.placed[c]; ls.set(SETTINGS_KEY, s); }
  // The "how much do you know?" card (level.js) is asked again for this language.
  for (const n of ["level", "said", "levelCheck"]) if (isObj(s[n]) && s[n][c] != null) { delete s[n][c]; ls.set(SETTINGS_KEY, s); }
  for (const fn of Array.from(listeners)) { try { fn(code, null); } catch (e) { /* ignore */ } }
}

// The garden never shows a plant smaller than it has been: remember the highest level reached, in the field "top".
export function noteTop(code, key) {
  const p = load(code), raw = p.items[key];
  if (!isObj(raw)) return 0;
  const it = tidy(raw), lv = levelOfBox(it.b), top = Math.max(int(it.top, 0, 4, 0), lv);
  if (it.top !== top) { it.top = top; save(code, key); }
  return top;
}
// Quick Peek: a word the child already knows starts in box 2 (or `toBox`), due tomorrow. It never lowers a box and
// does not count as one of today's new words.
export function place(code, key, toBox = 2, now) {
  const t = nowOr(now), p = load(code), it = ensure(p, key), prev = it.b, b = int(toBox, 1, 5, 2);
  if (it.b >= b) return outcome(it, prev, false);
  it.b = b; it.up = dayKey(t); it.due = dueAfterDays(t, 1); it.last = t;
  save(code, key);
  return outcome(it, prev, true);
}

// Called after every write with (code, key). Returns a function that stops the calls.
export function onChange(fn) {
  if (typeof fn !== "function") return () => {};
  listeners.add(fn);
  return () => { listeners.delete(fn); };
}
