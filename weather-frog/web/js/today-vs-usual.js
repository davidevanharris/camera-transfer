// Today versus the usual: "Today's high is 14°. The usual for this week is about 9°. Warmer than usual."
// with two small bars and the small print "Usual means the average of the last 10 years."
// The usual comes from Open-Meteo's past weather (ENDPOINTS.archive): ten small requests, one for each of the last
// ten years, each for the 15 days around today's date. They are averaged here on the device and kept for 7 days
// for each place. If any request fails, nothing is shown. It compares one day with the usual and says no more than
// that: one warm or cool day is weather, and the words never say anything about the climate.
// Same words as the iPhone app (Core/TodayVsUsual.swift).
import { $, esc, num, store, deg, U } from "./util.js";
import { ENDPOINTS, getJSON } from "./data.js";
import { todayIndex, nowOf } from "./brain.js";

export const USUAL_YEARS = 10;           // how many past years make "the usual"
export const USUAL_HALF_WINDOW = 7;      // days each side of today's date: a 15-day window
export const USUAL_MIN_DAYS = 8;         // a year counts only with at least this many days of numbers
export const USUAL_KEEP_MS = 7 * 864e5;  // a worked-out usual is kept for 7 days
export const USUAL_RETRY_MS = 10 * 60e3; // after a failed try, wait this long before asking again
export const USUAL_NOTE = "Usual means the average of the last 10 years.";
export const USUAL_SOURCE = "Past weather: Open-Meteo.";
// How many degrees apart before saying warmer or cooler: about 3 °C, or 5 °F.
export const usualThreshold = (units) => (U(units).metric ? 3 : 5);

const DAY = 864e5;
const iso = (ms) => new Date(ms).toISOString().slice(0, 10);
const cToUnits = (c, units) => (U(units).metric ? c : c * 9 / 5 + 32);

// The ten 15-day windows: the same calendar date in each of the last ten years, 7 days each side.
// dayMs is any moment of today; offset is the place's UTC offset in seconds. Newest year first.
export function usualWindows(dayMs, offset) {
  if (num(dayMs) == null) return [];
  const d = new Date(dayMs + (offset || 0) * 1000), out = [];
  for (let k = 1; k <= USUAL_YEARS; k++) {
    const mid = Date.UTC(d.getUTCFullYear() - k, d.getUTCMonth(), d.getUTCDate());   // 29 February becomes 1 March
    out.push({ year: d.getUTCFullYear() - k, start: iso(mid - USUAL_HALF_WINDOW * DAY), end: iso(mid + USUAL_HALF_WINDOW * DAY) });
  }
  return out;
}

// Always asked for in °C, so one saved answer works for both unit settings.
export function usualURL(place, win) {
  const q = new URLSearchParams({ latitude: place.lat.toFixed(2), longitude: place.lon.toFixed(2), start_date: win.start, end_date: win.end,
    daily: "temperature_2m_max,temperature_2m_min", timezone: "auto", temperature_unit: "celsius" });
  return `${ENDPOINTS.archive}?${q}`;
}

const mean = (list) => list.reduce((s, v) => s + v, 0) / list.length;
function yearMean(raw, key) {
  const vals = ((raw && raw.daily && raw.daily[key]) || []).filter((v) => num(v) != null);
  return vals.length >= USUAL_MIN_DAYS ? mean(vals) : null;
}

// The usual high and low in °C from the ten answers, each year counting the same. Null unless every one of the
// ten years has enough days of highs (so "the last 10 years" is true).
export function averageUsual(answers) {
  if (!Array.isArray(answers) || answers.length !== USUAL_YEARS) return null;
  const his = answers.map((a) => yearMean(a, "temperature_2m_max"));
  if (his.some((v) => v == null)) return null;
  const los = answers.map((a) => yearMean(a, "temperature_2m_min"));
  const r1 = (v) => Math.round(v * 10) / 10;
  return { hi: r1(mean(his)), lo: los.some((v) => v == null) ? null : r1(mean(los)) };
}

// The words. todayHi is in the units on screen; usualHiC is in °C. Both are compared as the whole numbers shown.
// kind is one of: warmer, cooler, same. Null when either number is missing.
export function usualStory(todayHi, usualHiC, units) {
  if (num(todayHi) == null || num(usualHiC) == null) return null;
  const today = Math.round(todayHi), usual = Math.round(cToUnits(usualHiC, units)), d = today - usual;
  const kind = Math.abs(d) < usualThreshold(units) ? "same" : d > 0 ? "warmer" : "cooler";
  const lines = [`Today's high is ${deg(today)}.`, `The usual for this week is about ${deg(usual)}.`,
    kind === "same" ? "About the same as usual." : kind === "warmer" ? "Warmer than usual." : "Cooler than usual."];
  return { kind, today, usual, lines, text: lines.join(" "), note: USUAL_NOTE, source: USUAL_SOURCE };
}

// How long the two bars are, as shares from 0 to 1. Equal numbers give two half bars; 5 °C (or 9 °F) apart
// gives one at five eighths and one at three eighths. Never shorter than a stub, never longer than the track.
export function usualBar(today, usual, units) {
  const span = U(units).metric ? 20 : 36, mid = (today + usual) / 2;
  const share = (v) => Math.min(1, Math.max(0.08, 0.5 + (v - mid) / span));
  return { today: share(today), usual: share(usual) };
}

// ---------------- Saved copy ----------------
const cacheKey = (place) => "wf-usual:" + place.id;
const near = (a, b) => Math.abs(a - b) < 0.02;
// True while a saved usual may be used: under 7 days old, not from the future (a changed clock), and for the same
// spot ("My location" keeps one id wherever the device goes).
export function usualFresh(saved, place, now) {
  if (!saved || num(saved.at) == null || num(saved.hi) == null || !place) return false;
  const age = now - saved.at;
  return age >= 0 && age < USUAL_KEEP_MS && near(saved.lat, place.lat) && near(saved.lon, place.lon);
}
export function savedUsual(place, now) {
  const s = store.get(cacheKey(place), null);
  return usualFresh(s, place, now) ? s : null;
}

const inFlight = new Map(), failedAt = new Map();
// The usual for this place: the saved copy if it is fresh, else ten requests. Null on any failure.
export function loadUsual(place, dayMs, offset, now) {
  const kept = savedUsual(place, now);
  if (kept) return Promise.resolve(kept);
  const key = cacheKey(place) + "@" + place.lat.toFixed(2) + "," + place.lon.toFixed(2);
  if (inFlight.has(key)) return inFlight.get(key);
  if (failedAt.has(key) && Math.abs(now - failedAt.get(key)) < USUAL_RETRY_MS) return Promise.resolve(null);
  const job = Promise.all(usualWindows(dayMs, offset).map((win) => getJSON(usualURL(place, win), { timeout: 8000 })))
    .then((answers) => {
      const avg = averageUsual(answers);
      if (!avg) { failedAt.set(key, now); return null; }
      const saved = { at: now, lat: place.lat, lon: place.lon, hi: avg.hi, lo: avg.lo };
      store.set(cacheKey(place), saved);
      failedAt.delete(key);
      return saved;
    }, () => { failedAt.set(key, now); return null; })
    .finally(() => inFlight.delete(key));
  inFlight.set(key, job);
  return job;
}

// ---------------- Screen ----------------
const CSS = `#usualBox{margin:0 0 10px}#usualBox[hidden]{display:none}
#usualBox .usualline{margin:0 0 8px}
.usualrow{display:grid;grid-template-columns:3.6em 1fr 2.8em;align-items:center;gap:8px;font-size:.875rem;margin:4px 0}
.usualrow .utrack{height:12px;border-radius:6px;background:rgba(255,255,255,.16);overflow:hidden}
.usualrow .ufill{display:block;height:100%;border-radius:6px;background:rgba(255,255,255,.6)}
.usualrow .ufill.today{background:#FFD45A}
.usualrow .uval{text-align:right;font-weight:600}`;

function box() {
  let el = $("usualBox");
  const anchor = $("compareLine");
  if (!el && anchor) {
    if (!$("usualStyle")) { const st = document.createElement("style"); st.id = "usualStyle"; st.textContent = CSS; document.head.appendChild(st); }
    el = document.createElement("div"); el.id = "usualBox"; el.hidden = true;
    anchor.insertAdjacentElement("afterend", el);
  }
  return el;
}

let want = "";
export function hideUsual() {
  want = "";
  const el = $("usualBox");
  if (el) { el.hidden = true; el.innerHTML = ""; delete el.dataset.kind; }
}

function paint(el, story, units) {
  const bar = usualBar(story.today, story.usual, units), pct = (v) => (v * 100).toFixed(1) + "%";
  const row = (name, val, share, cls) => `<div class="usualrow"><span>${name}</span><span class="utrack"><span class="ufill${cls}" style="width:${pct(share)}"></span></span><span class="uval">${esc(deg(val))}</span></div>`;
  el.dataset.kind = story.kind;
  el.innerHTML = `<p class="subline usualline">${esc(story.text)}</p>` +
    `<div class="usualbars" role="img" aria-label="${esc(`Today ${deg(story.today)}. Usual about ${deg(story.usual)}.`)}">${row("Today", story.today, bar.today, " today")}${row("Usual", story.usual, bar.usual, "")}</div>` +
    `<p class="foot usualnote">${esc(story.note)} ${esc(story.source)}</p>`;
  el.hidden = false;
}

// Fills the lines under "14 days" on the Forecast screen, or hides them when there is nothing true to say.
// Sample data never gets a usual; a saved forecast (offline) uses a saved usual and asks for nothing.
export function renderUsual(w, now = nowOf(w)) {
  const el = box();
  if (!el) return;
  const ti = todayIndex(w, now), today = w.daily && w.daily[ti], place = w.place;
  if (w.source === "sample" || !today || num(today.hi) == null || !place || num(place.lat) == null || num(place.lon) == null) { hideUsual(); return; }
  const key = `${place.id}|${today.date}|${w.units}|${today.hi}`;
  want = key;
  const show = (saved) => {
    if (want !== key) return;   // another place, day or unit setting is on screen by now
    const story = saved && usualStory(today.hi, saved.hi, w.units);
    if (story) paint(el, story, w.units); else { el.hidden = true; el.innerHTML = ""; delete el.dataset.kind; }
  };
  const kept = savedUsual(place, now);
  if (kept) { show(kept); return; }
  show(null);   // nothing saved: the last place's lines must not stay while the new ones are fetched
  if (w.source !== "live") return;
  // Midday of today, not midnight: a clock change during the day cannot tip the date into yesterday.
  loadUsual(place, today.date + 43200e3, w.offset, now).then(show, () => show(null));
}
