// Radar screen: Leaflet (loaded on first use) with OpenStreetMap tiles, RainViewer's past-two-hours rain radar,
// and three layers the app draws itself from Open-Meteo: temperature, wind and air quality (see radarfield.js).
//
// Smooth rain loop: every frame keeps its own tile layer on the map (opacity 0 when not shown), so frames are
// preloaded and switching is only an opacity change, cross-faded in CSS (none with reduced motion or a still scene).
// Frames that are still loading tiles (after a pan, say) are skipped, so nothing flickers in and out.
import { $, fmtTime, deg, U } from "./util.js";
import { radarFrames, getJSON } from "./data.js";
import { S, currentWeather } from "./state.js";
import { fetchGrid, snapBounds, drawField, makeCanvasLayer, gridCoords, sampleAt, colourFor, TEMP_STOPS, TEMP_TICKS, WIND_STOPS, WIND_TICKS, AQI_CATS, aqiCat } from "./radarfield.js";

const LEAFLET = {
  css: ["https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.css", "sha256-p4NxAoJBhIIN+hmNHrzRCf9tD/miZyoHS5obTRR9BMY="],
  js: ["https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js", "sha256-20nQCchB9co0qIjJZRGuk2/Z9VM+kNiyxNV1lvTlZBo="],
};
const OPACITY = 0.7, FRAME_MS = 550, HOLD_MS = 1800, STILL_FRAME_MS = 1500;
let leafletPromise = null, map = null, marker = null, frames = [], idx = 0, host = "", offset = 0, place = null;
let playing = false, timer = 0, nextAt = 0, resumeOnShow = false, moving = false, firstShown = false;
let layer = "rain", field = null, fieldCanvas = null, fieldData = null, fieldToken = 0, moveTimer = 0, FieldLayer = null;

function loadLeaflet() {
  if (window.L) return Promise.resolve(window.L);
  if (leafletPromise) return leafletPromise;
  leafletPromise = new Promise((resolve, reject) => {
    const link = document.createElement("link");
    link.rel = "stylesheet"; link.href = LEAFLET.css[0]; link.integrity = LEAFLET.css[1]; link.crossOrigin = "anonymous";
    document.head.appendChild(link);
    const s = document.createElement("script");
    s.src = LEAFLET.js[0]; s.integrity = LEAFLET.js[1]; s.crossOrigin = "anonymous";
    s.onload = () => (window.L ? resolve(window.L) : reject(new Error("no Leaflet")));
    s.onerror = () => { leafletPromise = null; s.remove(); reject(new Error("Leaflet failed")); };
    document.head.appendChild(s);
  });
  return leafletPromise;
}

const msg = (html) => { $("radarMsg").innerHTML = html; };
const reduced = () => window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const still = () => S.calm || reduced();
const busy = (on, text) => {
  $("map").setAttribute("aria-busy", String(on));
  const el = $("mapLoading"); el.hidden = !on; if (text) el.textContent = text;
};

export async function showRadar(p, utcOffset) {
  offset = utcOffset || 0; place = p;
  if (!p) { msg("Add a place to see the map around it."); busy(false); return; }
  busy(true, "Loading the map…");
  try {
    const L = await loadLeaflet();
    if (!map) {
      map = L.map("map", { zoomControl: true, attributionControl: true, maxZoom: 10, minZoom: 3, fadeAnimation: false });
      L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", { maxZoom: 10, keepBuffer: 4, attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors' }).addTo(map);
      map.attributionControl.setPrefix('<a href="https://leafletjs.com/">Leaflet</a>');
      map.on("movestart", () => { moving = true; clearTimeout(moveTimer); });
      map.on("moveend", () => { moving = false; if (layer !== "rain") { clearTimeout(moveTimer); moveTimer = setTimeout(loadField, 600); } });
      FieldLayer = makeCanvasLayer(L);
    }
    map.setView([p.lat, p.lon], 6);
    if (marker) marker.remove();
    marker = L.circleMarker([p.lat, p.lon], { radius: 8, color: "#fff", weight: 3, fillColor: "#1c7ff0", fillOpacity: 1 }).addTo(map).bindTooltip(p.name);
    setTimeout(() => map.invalidateSize(), 50);
  } catch (e) {
    busy(false);
    msg('Couldn\'t load the map. Check your internet, then try again. <button type="button" class="back" data-retry="radar">Try again</button>');
    return;
  }
  applyStill();
  if (layer === "rain") await loadFrames(); else { loadFrames(true); loadField(); }
}

// ---------------- Rain radar ----------------
async function loadFrames(quiet = false) {
  const L = window.L;
  stopRadar();
  try {
    const r = await radarFrames();
    host = r.host; frames = r.frames;
  } catch (e) {
    frames = [];
  }
  map.eachLayer((l) => { if (l.options && l.options.className === "rframe") l.remove(); });
  firstShown = false;
  if (!frames.length) {
    if (layer === "rain") { busy(false); msg('Couldn\'t load the rain radar. The map still works. <button type="button" class="back" data-retry="radar">Try again</button>'); }
    $("radarPlay").disabled = true; $("radarSlider").disabled = true; $("radarTime").textContent = "–";
    return;
  }
  idx = frames.length - 1;
  frames.forEach((f, j) => {
    f.loaded = false;
    f.layer = L.tileLayer(`${host}${f.path}/256/{z}/{x}/{y}/2/1_1.png`, { opacity: 0, className: "rframe", maxNativeZoom: 7, maxZoom: 10, keepBuffer: 4, updateWhenZooming: false, attribution: 'Radar © <a href="https://www.rainviewer.com/">RainViewer</a>' });
    f.layer.on("loading", () => { f.loaded = false; });
    f.layer.on("load", () => { f.loaded = true; if (j === idx) firstLoaded(); updatePlayLabel(); });
    f.layer.addTo(map);
  });
  const sl = $("radarSlider");
  sl.max = String(frames.length - 1); sl.value = String(idx); sl.disabled = false; $("radarPlay").disabled = false;
  if (layer === "rain") { show(idx); if (!quiet) { busy(true, "Loading radar…"); msg("Loading radar…"); } }
}
function firstLoaded() {
  if (firstShown) return;
  firstShown = true;
  if (layer === "rain") { busy(false); msg(rainMsg()); }
}
const rainMsg = () => "Rain radar for the past 2 hours. Times are the place's own time.";
const loadedCount = () => frames.filter((f) => f.loaded).length;

function show(i) {
  idx = i;
  const on = layer === "rain";
  frames.forEach((f, j) => f.layer && f.layer.setOpacity(on && j === i ? OPACITY : 0));
  const f = frames[i];
  if (!f) return;
  $("radarSlider").value = String(i);
  const label = (i === frames.length - 1 ? "Latest, " : "") + fmtTime(f.time, offset);
  $("radarTime").textContent = fmtTime(f.time, offset);
  $("radarSlider").setAttribute("aria-valuetext", label);
}

function updatePlayLabel() {
  const b = $("radarPlay");
  if (playing) { b.textContent = "❚❚"; b.setAttribute("aria-label", "Pause radar loop"); }
  else { b.textContent = "▶︎"; b.setAttribute("aria-label", "Play radar loop"); }
}
export function stopRadar() {
  playing = false; resumeOnShow = false;
  if (timer) { clearTimeout(timer); timer = 0; }
  updatePlayLabel();
}
// Steady timing: each step is scheduled from when the last one was due, not from when it ran.
function schedule(delay) { nextAt = Math.max(performance.now(), nextAt) + delay; timer = setTimeout(step, Math.max(0, nextAt - performance.now())); }
function step() {
  timer = 0;
  if (!playing) return;
  if (moving || document.hidden) { nextAt = performance.now(); schedule(150); return; }
  const n = frames.length;
  let j = (idx + 1) % n;
  for (let k = 0; k < n && !frames[j].loaded; k++) j = (j + 1) % n;
  if (frames[j].loaded) show(j);
  schedule(idx === n - 1 ? HOLD_MS : still() ? STILL_FRAME_MS : FRAME_MS);
}
function play() {
  if (!frames.length || layer !== "rain") return;
  playing = true; updatePlayLabel();
  nextAt = performance.now();
  if (idx === frames.length - 1) { show(0); schedule(still() ? STILL_FRAME_MS : FRAME_MS); } else step();
}
function applyStill() { const m = $("map"); if (m) m.classList.toggle("nofade", still()); }

// ---------------- Temperature, wind and air quality ----------------
const KIND = { temp: "wx", wind: "wx", air: "air" };
const NAMES = { temp: "temperature", wind: "wind", air: "air quality" };
export const LAYERS = [["rain", "Rain", "🌧️"], ["temp", "Temperature", "🌡️"], ["wind", "Wind", "💨"], ["air", "Air quality", "🍃"]];

export function windWords(v, units) {
  const mph = units === "metric" ? v / 1.609 : v;
  return mph < 2 ? "calm" : mph < 13 ? "a light breeze" : mph < 20 ? "breezy" : mph < 32 ? "windy" : mph < 47 ? "very windy" : "stormy winds";
}

function setLayer(k, focus) {
  if (!LAYERS.some((l) => l[0] === k)) return;
  layer = k;
  document.querySelectorAll("#layerPicker [data-layer]").forEach((b) => {
    const on = b.dataset.layer === k;
    b.setAttribute("aria-checked", String(on)); b.tabIndex = on ? 0 : -1;
    if (on && focus) b.focus();
  });
  const rain = k === "rain";
  $("rainRow").hidden = !rain; $("rainLegend").hidden = !rain; $("fieldInfo").hidden = rain;
  $("map").setAttribute("aria-label", rain ? "Rain radar map" : `Map of ${NAMES[k]}`);
  if (rain) {
    if (field) { field.remove(); }
    fieldToken++;
    if (frames.length) { show(idx); busy(!firstShown, "Loading radar…"); msg(firstShown ? rainMsg() : "Loading radar…"); }
    else if (map) loadFrames();
  } else {
    stopRadar();
    frames.forEach((f) => f.layer && f.layer.setOpacity(0));
    if (map) loadField();
  }
}

async function loadField() {
  if (!map || layer === "rain") return;
  const k = layer, token = ++fieldToken, b = snapBounds(map.getBounds()), units = S.units;
  const quick = setTimeout(() => { if (token === fieldToken) { busy(true, `Loading the ${NAMES[k]} map…`); msg(`Loading the ${NAMES[k]} map…`); } }, 120);
  let res;
  try {
    res = await fetchGrid(KIND[k], b, { demo: S.demo, units, getJSON: (u) => getJSON(u, { timeout: 15000 }) });
  } catch (e) {
    clearTimeout(quick);
    if (token !== fieldToken) return;
    busy(false);
    if (field) field.remove();
    fieldData = null;
    msg('Couldn\'t load this map layer. <button type="button" class="back" data-retry="field">Try again</button>');
    $("layerHere").textContent = ""; $("layerRange").textContent = "";
    renderLegend(k, null);
    return;
  }
  clearTimeout(quick);
  if (token !== fieldToken || layer !== k) return;
  fieldData = { k, b, units, ...res };
  drawCurrentField();
  busy(false);
  msg(res.sample ? "Sample data, not real measurements." : `Showing ${NAMES[k]} right now.`);
}

const fmtValue = (k) => (v) => (k === "temp" ? deg(v) : String(Math.round(v)));

function drawCurrentField() {
  const L = window.L, d = fieldData;
  if (!L || !d) return;
  const nw = map.latLngToContainerPoint([d.b.n, d.b.w]), se = map.latLngToContainerPoint([d.b.s, d.b.e]);
  const w = Math.max(40, Math.min(2048, Math.round(se.x - nw.x))), h = Math.max(40, Math.min(2048, Math.round(se.y - nw.y)));
  if (!fieldCanvas) { fieldCanvas = document.createElement("canvas"); fieldCanvas.id = "fieldCanvas"; fieldCanvas.setAttribute("aria-hidden", "true"); }
  fieldCanvas.width = w; fieldCanvas.height = h;
  drawField(fieldCanvas, d.k, d.values, fmtValue(d.k), d.units);
  const bounds = [[d.b.s, d.b.w], [d.b.n, d.b.e]];
  if (!field) field = new FieldLayer(bounds, fieldCanvas);
  else field.setBounds(bounds);
  if (!map.hasLayer(field)) field.addTo(map);
  if (!map.attributionControl._attributions["Open-Meteo"]) map.attributionControl.addAttribution('<a href="https://open-meteo.com/">Open-Meteo</a>');
  renderHere(d);
  renderLegend(d.k, d);
}

// The value at the selected place, in words. The forecast's own value is used when there is one.
function renderHere(d) {
  const k = d.k, w = currentWeather(), units = d.units, u = U(units);
  let v = null;
  if (w && w.units === units) v = k === "temp" ? w.current.temp : k === "wind" ? w.current.wind : w.air ? w.air.aqi : null;
  if (v == null && place) {
    const g = gridCoords(d.b, place.lat, place.lon);
    if (g) v = sampleAt(d.values.map((x) => (x ? x[k === "air" ? "aqi" : k] : null)), g[0], g[1]);
  }
  let text = "";
  if (v != null) {
    if (k === "temp") text = `Here: ${deg(v)}`;
    else if (k === "wind") text = `Here: ${Math.round(v)} ${u.wind}, ${windWords(v, units)}`;
    else text = `Here: air quality ${Math.round(v)}, ${aqiCat(v)[2]}`;
  }
  $("layerHere").textContent = text;
  const key = k === "air" ? "aqi" : k, vals = d.values.map((x) => x && x[key]).filter((x) => x != null);
  if (vals.length) {
    const lo = Math.min(...vals), hi = Math.max(...vals);
    const f = (x) => (k === "temp" ? deg(x) : `${Math.round(x)}${k === "wind" ? " " + u.wind : ""}`);
    $("layerRange").textContent = k === "air" ? `On this map: air quality from ${Math.round(lo)} to ${Math.round(hi)}.` : `On this map: from ${f(lo)} to ${f(hi)}.`;
  } else $("layerRange").textContent = "";
  $("layerHere").dataset.value = v == null ? "" : String(v);
}

const rgb = (c) => `rgb(${c.join(",")})`;
function gradient(stops) {
  const lo = stops[0][0], hi = stops[stops.length - 1][0];
  return `linear-gradient(90deg,${stops.map(([v, c]) => `${c} ${(((v - lo) / (hi - lo)) * 100).toFixed(1)}%`).join(",")})`;
}
function renderLegend(k, d) {
  const units = (d && d.units) || S.units, m = units === "metric", u = U(units);
  let html = "";
  if (k === "temp") {
    const lab = (c) => deg(m ? c : (c * 9) / 5 + 32) + (m ? "C" : "F");
    html = `<div class="lbar" style="background:${gradient(TEMP_STOPS)}" aria-hidden="true"></div>` +
      `<ul class="lticks" aria-label="Temperature colours, from cold to hot">${TEMP_TICKS.map(([c, word]) => `<li><span class="sw" style="background:${rgb(colourFor("temp", c, "metric"))}" aria-hidden="true"></span><span><b>${word}</b> ${lab(c)}</span></li>`).join("")}</ul>` +
      `<p class="lnote">Blue is cold. Red is hot.</p>`;
  } else if (k === "wind") {
    const lab = (kmh) => `${Math.round(m ? kmh : kmh / 1.609)} ${u.wind}`;
    html = `<div class="lbar" style="background:${gradient(WIND_STOPS)}" aria-hidden="true"></div>` +
      `<ul class="lticks" aria-label="Wind colours, from calm to very windy">${WIND_TICKS.map(([v, word]) => `<li><span class="sw" style="background:${rgb(colourFor("wind", v, "metric"))}" aria-hidden="true"></span><span><b>${word}</b> ${lab(v)}</span></li>`).join("")}</ul>` +
      `<p class="lnote"><span aria-hidden="true">➜ </span>Arrows show where the wind is going.</p>`;
  } else if (k === "air") {
    const here = $("layerHere").dataset.value, cat = here ? aqiCat(+here) : AQI_CATS[0];
    let lo = 0;
    html = `<ul class="aqilist" aria-label="Air quality colours">${AQI_CATS.map(([top, c, word]) => { const r = top === Infinity ? `${lo}+` : `${lo}–${top}`; lo = top + 1; return `<li><span class="sw" style="background:${c}" aria-hidden="true"></span><span><b>${word}</b> <span class="rng">${r}</span></span></li>`; }).join("")}</ul>` +
      `<p class="lnote kid"><b>${cat[2]}:</b> ${cat[3].charAt(0).toLowerCase() + cat[3].slice(1)}</p>`;
  }
  $("layerLegend").innerHTML = html;
}

// Units changed in Settings: the temperature and wind numbers and the legend follow.
export function radarUnitsChanged() { if (layer !== "rain" && map) loadField(); }

export function initRadar() {
  $("layerPicker").innerHTML = LAYERS.map(([k, name, icon]) => `<button type="button" role="radio" class="layerbtn" data-layer="${k}" aria-checked="${k === "rain"}" tabindex="${k === "rain" ? 0 : -1}"><span class="lic" aria-hidden="true">${icon}</span>${name}<span class="lchk" aria-hidden="true">✓</span></button>`).join("");
  $("radarPlay").addEventListener("click", () => (playing ? stopRadar() : play()));
  $("radarSlider").addEventListener("input", (e) => { stopRadar(); show(+e.target.value); });
  $("layerPicker").addEventListener("click", (e) => { const b = e.target.closest("[data-layer]"); if (b) setLayer(b.dataset.layer); });
  $("layerPicker").addEventListener("keydown", (e) => {
    const keys = LAYERS.map((l) => l[0]), i = keys.indexOf(layer), n = keys.length;
    const j = ["ArrowRight", "ArrowDown"].includes(e.key) ? (i + 1) % n : ["ArrowLeft", "ArrowUp"].includes(e.key) ? (i + n - 1) % n : e.key === "Home" ? 0 : e.key === "End" ? n - 1 : -1;
    if (j < 0) return;
    e.preventDefault(); setLayer(keys[j], true);
  });
  $("tab-radar").addEventListener("click", (e) => { if (e.target.closest("[data-retry=field]")) { loadField(); } });
  // Pause the loop while the page is hidden, and carry on when it comes back.
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) { if (playing) { const keep = true; stopRadar(); resumeOnShow = keep; } }
    else if (resumeOnShow) { resumeOnShow = false; play(); }
  });
  const mq = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)");
  if (mq && mq.addEventListener) mq.addEventListener("change", applyStill);
}
export const radarReady = () => !!map;
export const radarMap = () => map;
export const radarLayer = () => layer;
export const radarState = () => ({ playing, idx, loaded: loadedCount(), frames: frames.length, layer, field: !!fieldData });
export { applyStill as radarStillChanged };
