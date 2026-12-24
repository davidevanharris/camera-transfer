// Slide through the day: a sun (a moon at night) on an arc above the landscape. Dragging it shows the sky, the light
// and the clothes for each hour of today, from the hourly forecast that is already loaded; letting go drifts back to
// now. The slider sits between the header and the landscape, so it never takes a touch meant for the animals.
// This is page furniture, not part of the animation engine: it only asks the Forecast screen to draw another hour.
import { S, currentWeather } from "./state.js";
import { num, deg, fmtHour, localDay } from "./util.js";
import { nowOf } from "./brain.js";

export const SLIDE_NAME = "Slide through the day";
export const PAD = 28, BASE = 40, RISE = 18, HEIGHT = 64;   // the arc: its ends, its ground line, how high it climbs
const STEP_MS = 45;   // drifting back to now: one hour at a time

// ---------------- Sums (no page needed) ----------------
// The hours of today at the place, in order (usually 24).
export function dayHours(w, now = nowOf(w)) {
  const d = localDay(now, w.offset);
  return (w.hourly || []).filter((h) => localDay(h.time, w.offset) === d);
}
// Which of those hours it is now.
export function nowIndex(hours, now) {
  let i = 0;
  hours.forEach((h, k) => { if (h.time <= now) i = k; });
  return i;
}
// Where hour i of n sits on the arc, in a strip `width` wide: low at both ends of the day, highest in the middle.
export function arcPoint(i, n, width) {
  const f = n > 1 ? i / (n - 1) : 0.5;
  return { x: PAD + f * (width - 2 * PAD), y: BASE - RISE * 4 * f * (1 - f) };
}
// Which hour a finger at x (from the strip's left edge) is nearest to.
export function indexAt(x, n, width) {
  const f = Math.max(0, Math.min(1, (x - PAD) / Math.max(1, width - 2 * PAD)));
  return Math.round(f * (n - 1));
}
// "Now · 54°" or "3 PM · 54°", and the same in words for a screen reader.
export function slideLabel(h, isNow, w) {
  const t = isNow ? w.current.temp : h.temp, when = isNow ? "Now" : fmtHour(h.time, w.offset);
  return num(t) == null ? when : `${when} · ${deg(t)}`;
}
export function slideSpoken(h, isNow, w) {
  const t = isNow ? w.current.temp : h.temp, when = isNow ? "Now" : fmtHour(h.time, w.offset);
  return num(t) == null ? when : `${when}, ${Math.round(t)} degrees`;
}
// One step of the drift back: the next hour toward now, or null when it is there.
export const stepToward = (i, now) => (i === now ? null : i + (now > i ? 1 : -1));

// ---------------- What is being shown ----------------
const st = { at: null, key: "", drag: false, timer: 0, redraw: null, el: null, last: null };
const keyOf = (w, now) => `${w.place ? w.place.id : ""}|${localDay(now, w.offset)}`;
const reduced = () => !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
const quiet = () => S.calm || reduced();   // no drifting then: the sun is simply back at now

// The hour the slider is held at, or null for now. A slide belongs to one place and one day.
export function slideHour(w) {
  if (!w || st.at == null) return null;
  const now = nowOf(w);
  if (st.key !== keyOf(w, now)) { st.at = null; return null; }
  const hours = dayHours(w, now);
  return st.at === nowIndex(hours, now) ? null : hours[st.at] || null;
}

function make() {
  const land = document.getElementById("land");
  if (!land || !land.parentNode) return null;
  const el = document.createElement("div");
  el.className = "dayslide"; el.id = "daySlide"; el.hidden = true;
  el.innerHTML = '<svg class="dayarc" aria-hidden="true" focusable="false"><path id="daySlideArc" d=""/><circle id="daySlideNow" r="3.5"/></svg>' +
    `<button type="button" class="daythumb" id="daySlideThumb" role="slider" aria-label="${SLIDE_NAME}" aria-valuemin="0"><span class="dayface" aria-hidden="true"></span></button>` +
    '<p class="daylabel" id="daySlideLabel" aria-hidden="true"></p>';
  land.parentNode.insertBefore(el, land);
  const thumb = el.querySelector("#daySlideThumb");
  const at = (e) => { const r = el.getBoundingClientRect(); return indexAt(e.clientX - r.left, st.last ? st.last.n : 24, r.width); };
  // A touch anywhere on the strip takes the sun to that hour; it follows the finger until the finger lifts.
  el.addEventListener("pointerdown", (e) => {
    if (!st.last) return;
    e.stopPropagation();   // not a swipe to the next place
    clearTimeout(st.timer); st.drag = true;
    try { el.setPointerCapture(e.pointerId); } catch (err) { /* a pointer that is already gone */ }
    go(at(e));
  });
  el.addEventListener("pointermove", (e) => { if (st.drag) go(at(e)); });
  const up = (e) => { e.stopPropagation(); if (st.drag) { st.drag = false; letGo(); } };
  el.addEventListener("pointerup", up); el.addEventListener("pointercancel", up);
  // Keyboard: arrows move an hour, Home and End go to the ends of the day, Escape goes back to now.
  thumb.addEventListener("keydown", (e) => {
    if (!st.last) return;
    const i = st.last.i, n = st.last.n;
    const j = e.key === "ArrowRight" || e.key === "ArrowUp" ? Math.min(n - 1, i + 1) : e.key === "ArrowLeft" || e.key === "ArrowDown" ? Math.max(0, i - 1)
      : e.key === "Home" ? 0 : e.key === "End" ? n - 1 : e.key === "Escape" ? st.last.now : -1;
    if (j < 0) return;
    e.preventDefault(); clearTimeout(st.timer);
    if (e.key === "Escape") home(); else go(j);
  });
  thumb.addEventListener("blur", () => { if (!st.drag) letGo(); });
  return el;
}

function show() { if (st.redraw) st.redraw(currentWeather()); }
function go(i) {
  if (!st.last || i === st.last.i) return;
  st.at = i; st.key = st.last.key;
  show();
}
function home() { clearTimeout(st.timer); if (st.at == null) return; st.at = null; show(); }
// Letting go: the sun drifts back along the arc to now, an hour at a time. When motion is reduced it is simply back.
function letGo() {
  clearTimeout(st.timer);
  if (st.at == null || !st.last) return;
  if (quiet()) return home();
  const tick = () => {
    if (st.drag || st.at == null || !st.last) return;
    const next = stepToward(st.at, st.last.now);
    if (next == null || next === st.last.now) return home();
    st.at = next; show();
    st.timer = setTimeout(tick, STEP_MS);
  };
  st.timer = setTimeout(tick, STEP_MS);
}

// Draws the slider for this weather. `redraw(weather)` is how it asks the Forecast screen to show another hour.
export function drawDaySlider(w, redraw) {
  if (redraw) st.redraw = redraw;
  const el = st.el || (st.el = make());
  if (!el) return;
  const now = w ? nowOf(w) : 0, hours = w ? dayHours(w, now) : [];
  if (hours.length < 2) { el.hidden = true; st.last = null; st.at = null; return; }
  const key = keyOf(w, now), n = hours.length, ni = nowIndex(hours, now);
  if (st.key !== key || st.at >= n) st.at = null;
  const i = st.at == null ? ni : st.at, h = hours[i], isNow = i === ni;
  el.hidden = false;
  const W = el.clientWidth || 358, p = arcPoint(i, n, W), q = arcPoint(ni, n, W);
  const night = (isNow ? w.current.isDay : h.isDay) === false;
  const svg = el.querySelector("svg");
  svg.setAttribute("viewBox", `0 0 ${W} ${HEIGHT}`); svg.setAttribute("width", W); svg.setAttribute("height", HEIGHT);
  el.querySelector("#daySlideArc").setAttribute("d", `M${PAD} ${BASE} Q${W / 2} ${BASE - 2 * RISE} ${W - PAD} ${BASE}`);
  const dot = el.querySelector("#daySlideNow"); dot.setAttribute("cx", q.x.toFixed(1)); dot.setAttribute("cy", q.y.toFixed(1));
  const thumb = el.querySelector("#daySlideThumb");
  thumb.style.left = p.x.toFixed(1) + "px"; thumb.style.top = p.y.toFixed(1) + "px";
  thumb.setAttribute("aria-valuemax", String(n - 1)); thumb.setAttribute("aria-valuenow", String(i));
  thumb.setAttribute("aria-valuetext", slideSpoken(h, isNow, w));
  el.classList.toggle("night", night); el.classList.toggle("away", !isNow);
  const label = slideLabel(h, isNow, w);
  el.querySelector("#daySlideLabel").textContent = label;
  st.last = { key, n, now: ni, i, label, night, x: p.x, y: p.y, W, hour: fmtHour(h.time, w.offset), temp: isNow ? w.current.temp : h.temp };
}

// Test hook: what the slider shows now.
if (typeof window !== "undefined") {
  window.__wfDaySlide = () => (st.last && st.el && !st.el.hidden
    ? { shown: true, hours: st.last.n, now: st.last.now, at: st.last.i, sliding: st.at != null, dragging: st.drag, label: st.last.label, night: st.last.night,
        hour: st.last.hour, temp: st.last.temp, x: st.last.x, y: st.last.y, width: st.last.W, pad: PAD }
    : { shown: false, sliding: false });
}
