// Geography Animals, "Going further" for older learners (docs/geography-advanced-spec.md 2, 3, 5, 6.3).
// Three bands: b5 (about 14 to 18), b6 (university), b7 (graduate). Reached only from three plain-text buttons under
// "Older" on the age card; young children never see any of it and no advanced file is fetched for them.
// Kept on the device: one record, localStorage "wf-geo-adv:v1" = { v: 1, chosen, band }. Nothing else: no answers,
// no progress, no counts. All tool arithmetic runs here (advmath.js); nothing is sent. No links out.
// The base map engine is reached only through ctx.use("map"). This file must not throw while loading.
import { getPick, setPick, onChange } from "./store.js";
import { GEO_DATA } from "./loader.js";
import { haversineKm, bearingDeg, compass8, COMPASS_WORDS, fit } from "./geomath.js";
import { h, svg } from "./ui.js";
import {
  ADV_BANDS, advText, advShows, polyAreaKm2, perimeterKm, pathKm, projectedAreaKm2, scaleFactorEW, annualTotal, wettestDriest,
  seasonalityIndex, seasonalityClass, classBreaks, classOf, deriveRate, waterBudget, toImperialArea,
} from "./advmath.js";

export const ADV_KEY = "wf-geo-adv:v1";
export const ADV_SECTIONS = ["tectonics", "climate", "biogeo", "population", "economy", "political", "envhistory", "methods"];
export const ADV_LISTS = ["glossary", "open", "seminar", "problems"];
export const ADV_TOOLS = ["layers", "measure", "climate", "choropleth", "water"];
export const ADV_CHOICES = [{ band: 5, label: "14 to 18" }, { band: 6, label: "University" }, { band: 7, label: "Graduate" }];

const SECTION_TITLES = {
  tectonics: "Tectonics and landforms", climate: "Climate and water", biogeo: "Life and conservation science",
  population: "People, settlement and cities", economy: "Economy, trade and political economy",
  political: "Borders, sovereignty and Indigenous territories", envhistory: "Environmental history and how it has been written",
  methods: "Methods: maps, images and data",
};
const LIST_TITLES = { glossary: "Words", open: "Questions researchers still ask", seminar: "Talk about it", problems: "Work it out" };
const TOOL_TITLES = { layers: "Map layers", measure: "Measure distance and area", climate: "Compare climate graphs",
  choropleth: "Shade the provinces", water: "Canal water budget" };
const LAYER_NAMES = ["regions", "places", "lines", "areas", "seas", "neighbours", "grid", "habitats"];
const LAYER_WORDS = { regions: "Provinces", places: "Places", lines: "Rivers and routes", areas: "Areas", seas: "Seas", neighbours: "Neighbours",
  grid: "Latitude and longitude", habitats: "Habitats" };
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const MONTH_NAMES = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

const arr = (v) => (Array.isArray(v) ? v : []);
const isNum = (v) => typeof v === "number" && isFinite(v);
const obj = (v) => (v && typeof v === "object" && !Array.isArray(v) ? v : null);
const safe = (fn, d = null) => { try { return fn(); } catch (e) { return d; } };
const fmt = (n, dp = 0) => (isNum(n) ? n.toLocaleString("en-US", { minimumFractionDigits: dp, maximumFractionDigits: dp }) : "");
const sig = (n) => (isNum(n) ? (Math.abs(n) >= 100 ? fmt(Math.round(n)) : Math.abs(n) >= 10 ? fmt(n, 1) : fmt(n, 2)) : "");
const narrow = () => safe(() => window.innerWidth < 700, true);

// ---------------- store ----------------
let mem = null;   // used only when localStorage cannot be used (private mode)
const listeners = new Set();
function ls() { try { return typeof localStorage !== "undefined" ? localStorage : null; } catch (e) { return null; } }
function readRec() {
  let raw = null;
  const s = ls();
  if (s) { try { raw = JSON.parse(s.getItem(ADV_KEY) || "null"); } catch (e) { raw = null; } } else raw = mem;
  if (!obj(raw) || raw.v !== 1 || !ADV_BANDS.includes(raw.chosen)) return null;
  return { v: 1, chosen: raw.chosen, band: [4, 5, 6, 7].includes(raw.band) ? raw.band : raw.chosen };
}
function writeRec(rec) {
  const s = ls();
  if (s) { try { if (rec) s.setItem(ADV_KEY, JSON.stringify(rec)); else s.removeItem(ADV_KEY); } catch (e) { mem = rec; } } else mem = rec;
  for (const fn of [...listeners]) { try { fn(); } catch (e) { /* a listener's trouble is its own */ } }
}
const olderPicked = () => safe(() => { const p = getPick(); return !!p && p.kind === "older"; }, false);

export function advChoose(band) {
  if (!ADV_BANDS.includes(band)) return null;
  writeRec({ v: 1, chosen: band, band });
  return band;
}
export function advChosen() {
  const rec = readRec();
  if (!rec) return null;
  if (!olderPicked()) { writeRec(null); return null; }
  return rec.chosen;
}
export function advBand() {
  if (advChosen() == null) return null;
  const rec = readRec();
  return rec ? rec.band : null;
}
export function advSetBand(band) {
  if (advChosen() == null) return null;
  const rec = readRec();
  const b = Math.max(4, Math.min(7, Math.round(+band) || 5));
  writeRec({ ...rec, band: b });
  return b;
}
export function advReset() { writeRec(null); }
export function _advForget() { mem = null; }

// The base "Start again" (pick becomes null) also clears this record.
safe(() => onChange((m) => { if (!m || !m.pick) { if (readRec()) writeRec(null); } }));

// ---------------- data ----------------
const asked = new Map();
function getDoc(path) {
  if (asked.has(path)) return asked.get(path);
  const p = (async () => {
    try {
      if (typeof fetch !== "function") return null;
      const res = await fetch(GEO_DATA + path);
      if (!res.ok) return null;
      return await res.json();
    } catch (e) { return null; }
  })();
  asked.set(path, p);
  p.then((d) => { if (d == null) asked.delete(path); });
  return p;
}
export function validAdvanced(doc, iso2) {
  if (!obj(doc) || doc.format !== 1 || typeof doc.iso2 !== "string") return false;
  if (iso2 != null && doc.iso2.toLowerCase() !== String(iso2).toLowerCase()) return false;
  return !!obj(doc.sections);
}
const docs = new Map();
export function loadAdvanced(iso2) {
  const c = String(iso2 || "").trim().toLowerCase();
  if (!/^[a-z]{2}$/.test(c)) return Promise.resolve(null);
  if (docs.has(c)) return docs.get(c);
  const p = (async () => {
    const own = await getDoc(`countries/${c}.advanced.json`);
    if (validAdvanced(own, c)) return own;
    const tpl = await getDoc("country-advanced-template.json");
    return validAdvanced(tpl, c) ? tpl : null;
  })();
  docs.set(c, p);
  p.then((d) => { if (!d) docs.delete(c); });
  return p;
}

// ---------------- stylesheet (injected once, so index.html is not edited) ----------------
function injectCss() {
  safe(() => {
    if (typeof document === "undefined" || document.querySelector("link[data-ga]")) return;
    const href = new URL("../../css/geo-advanced.css", import.meta.url).href;
    document.head.appendChild(h("link", { rel: "stylesheet", href, "data-ga": "" }));
  });
}

// ---------------- the age card ----------------
export function ageCardExtras(cardEl, after) {
  if (!cardEl || typeof cardEl.appendChild !== "function" || cardEl.querySelector(".ga-age")) return null;
  injectCss();
  const chosen = advChosen();
  const row = h("div", { class: "ga-age-row", role: "group", "aria-label": "Older learners" },
    ADV_CHOICES.map((c) => h("button", { type: "button", class: "geo-age-btn ga-age-btn", "data-geo-adv": String(c.band),
      "aria-pressed": String(chosen === c.band), onclick: (e) => {
        e.stopPropagation();
        safe(() => setPick({ kind: "older", value: null }));
        advChoose(c.band);
        if (typeof after === "function") safe(() => after());
      } }, c.label)));
  const box = h("div", { class: "ga-age" }, row, h("p", { class: "geo-note ga-age-note" }, "For secondary school, university and graduate study."));
  // A child who picks an age, a grade or plain "Older" leaves the advanced layer.
  cardEl.addEventListener("click", (e) => {
    const t = e.target && e.target.closest ? e.target.closest("[data-geo-age],[data-geo-grade],[data-geo-older]") : null;
    if (t) advReset();
  }, true);
  const older = cardEl.querySelector("[data-geo-older]");
  if (older && older.parentNode === cardEl) older.after(box); else cardEl.appendChild(box);
  return box;
}

// ---------------- pieces ----------------
function refsList(refs, band) {
  const list = arr(refs).filter((r) => obj(r) && typeof r.who === "string" && r.who);
  if (band < 6 || !list.length) return null;
  return h("div", { class: "ga-refs" }, h("p", { class: "ga-refs-head" }, "Read more in"),
    h("ul", {}, list.map((r) => h("li", {}, `${r.who}${r.year ? ` (${r.year})` : ""}${r.what ? `: ${r.what}` : ""}`,
      band >= 7 && r.disputed ? h("span", { class: "ga-tag" }, " disputed") : null, band >= 7 && r.open ? h("span", { class: "ga-tag" }, " open") : null))));
}

export function itemCard(item, band) {
  if (!obj(item) || !advShows(item, band)) return null;
  const text = advText(item.text, band);
  if (!text) return null;
  return h("div", { class: "ga-item", "data-id": item.id || null, "data-src": item.src || null },
    item.disputed ? h("p", { class: "ga-tag-disputed" }, "Scientists disagree") : null,
    item.term ? h("p", { class: "ga-term" }, h("b", {}, item.term)) : null,
    h("p", { class: "ga-text" }, text),
    refsList(item.refs, band),
    item.check ? h("p", { class: "ga-check" }, "Still being checked.") : null);
}

export function problemCard(p, band) {
  if (!obj(p) || !advShows(p, band)) return null;
  const q = advText(p.q, band);
  if (!q) return null;
  const steps = arr(p.steps).map((s) => advText(s, band)).filter(Boolean);
  const answer = advText(p.answer, band);
  const list = h("ol", { class: "ga-steps" });
  const ans = h("p", { class: "ga-answer", hidden: true }, answer);
  const card = h("div", { class: "ga-problem", "data-id": p.id || null, "data-src": p.src || null },
    h("p", { class: "ga-text" }, q), list, ans);
  let shown = 0;
  const btns = h("div", { class: "ga-row" });
  if (steps.length) {
    const stepBtn = h("button", { type: "button", class: "ga-btn" }, band <= 5 ? "Show the first step" : "Show the steps");
    stepBtn.addEventListener("click", () => {
      const upto = band <= 5 ? shown + 1 : steps.length;
      while (shown < upto) list.appendChild(h("li", { class: "ga-step" }, steps[shown++]));
      if (shown >= steps.length) stepBtn.remove(); else stepBtn.textContent = "Show the next step";
      const last = list.lastElementChild; if (last) { last.setAttribute("tabindex", "-1"); safe(() => last.focus()); }
    });
    btns.appendChild(stepBtn);
  }
  if (answer) {
    const aBtn = h("button", { type: "button", class: "ga-btn" }, "Show the answer");
    aBtn.addEventListener("click", () => { ans.hidden = false; aBtn.remove(); ans.setAttribute("tabindex", "-1"); safe(() => ans.focus()); });
    btns.appendChild(aBtn);
  }
  card.appendChild(btns);
  if (p.check) card.appendChild(h("p", { class: "ga-check" }, "Still being checked."));
  return card;
}

function seminarCard(s, band) {
  if (!obj(s) || !advShows(s, band)) return null;
  const text = advText(s.text, band);
  if (!text) return null;
  return h("div", { class: "ga-item ga-seminar", "data-id": s.id || null, "data-src": s.src || null },
    h("p", { class: "ga-text" }, text),
    h("p", { class: "ga-think" }, "Think about: what evidence would change your mind, and whose voices are missing?"));
}

// A collapsible card. Closed at first; on a narrow screen opening one closes the others in the same group.
function collapsible(group, key, title, bodyKids) {
  const id = `ga-body-${key}`;
  const body = h("div", { class: "ga-body", id, hidden: true }, bodyKids);
  const btn = h("button", { type: "button", class: "ga-head", "aria-expanded": "false", "aria-controls": id }, h("span", {}, title), h("span", { class: "ga-chev", "aria-hidden": "true" }, "▸"));
  btn.addEventListener("click", () => {
    const open = btn.getAttribute("aria-expanded") !== "true";
    if (open && narrow() && group) {
      group.querySelectorAll(".ga-head[aria-expanded='true']").forEach((b) => { if (b !== btn) { b.setAttribute("aria-expanded", "false"); const x = group.querySelector("#" + b.getAttribute("aria-controls")); if (x) x.hidden = true; } });
    }
    btn.setAttribute("aria-expanded", String(open));
    body.hidden = !open;
  });
  return h("div", { class: "ga-card", "data-section": key }, h("h4", { class: "ga-card-title" }, btn), body);
}

export function sectionCard(ctx, key, section, band, group) {
  const s = obj(section);
  if (!s) return null;
  const items = arr(s.items).map((it) => itemCard(it, band)).filter(Boolean);
  if (!items.length) return null;
  const title = (typeof s.title === "string" && s.title) || SECTION_TITLES[key] || key;
  return collapsible(group || null, key, title, items);
}

function listCard(key, list, band, group) {
  const make = key === "problems" ? problemCard : key === "seminar" ? seminarCard : itemCard;
  const cards = arr(list).map((x) => make(x, band)).filter(Boolean);
  if (!cards.length) return null;
  return collapsible(group, key, LIST_TITLES[key], cards);
}

// ---------------- tools ----------------
function toolBox(id, title, onBack) {
  const back = h("button", { type: "button", class: "ga-btn ga-back" }, "‹ Back");
  back.addEventListener("click", () => onBack && onBack());
  const head = h("h4", { class: "ga-tool-title", tabindex: "-1" }, title);
  const box = h("div", { class: "ga-tool", "data-tool": id }, h("div", { class: "ga-row" }, back), head);
  return { box, head };
}
function toggleChips(items, isOn, onToggle, label) {
  const row = h("div", { class: "ga-chips", role: "group", "aria-label": label || null });
  for (const it of items) {
    const b = h("button", { type: "button", class: "ga-chip", "aria-pressed": String(!!isOn(it.id)), "data-chip": it.id }, it.label);
    b.addEventListener("click", () => { const on = onToggle(it.id); b.setAttribute("aria-pressed", String(!!on)); });
    row.appendChild(b);
  }
  return row;
}
function pickChips(items, pressed, onPick, label) {
  const row = h("div", { class: "ga-chips", role: "group", "aria-label": label || null });
  for (const it of items) {
    const b = h("button", { type: "button", class: "ga-chip", "aria-pressed": String(it.id === pressed), "data-chip": String(it.id) }, it.label);
    b.addEventListener("click", () => { row.querySelectorAll(".ga-chip").forEach((x) => x.setAttribute("aria-pressed", String(x === b))); onPick(it.id); });
    row.appendChild(b);
  }
  return row;
}
const mapOf = (ctx) => (ctx && ctx.country && obj(ctx.country.map)) || null;
const imperial = (ctx) => !!ctx && ctx.units === "imperial";
const kmText = (km, ctx) => (imperial(ctx) ? `${sig(km * 0.621371)} miles` : `${sig(km)} km`);
const areaText = (km2, ctx) => (imperial(ctx) ? `${sig(toImperialArea(km2))} square miles` : `${sig(km2)} km²`);
const startLayers = (doc, band) => { const l = obj(doc && doc.tools && doc.tools.layers); const b = l && (arr(l["b" + band]).length ? l["b" + band] : arr(l.b5)); return arr(b).filter((x) => LAYER_NAMES.includes(x)); };

async function mapTool(el, ctx, doc, band, isAlive) {
  const lib = ctx && typeof ctx.use === "function" ? await safe(() => ctx.use("map")) : null;
  if (!isAlive() || !lib || typeof lib.createMap !== "function") { if (isAlive()) el.appendChild(h("p", { class: "geo-note" }, "The map is not ready yet.")); return null; }
  const on = startLayers(doc, band);
  const layers = {};
  for (const n of LAYER_NAMES) layers[n] = on.includes(n);
  const box = h("div", { class: "ga-map" });
  el.appendChild(box);
  const m = safe(() => lib.createMap(box, { kind: "country", ctx: { ...ctx, band: 4 }, layers }));
  return m;
}

function layersTool(el, ctx, doc, band, isAlive, cleanups) {
  mapTool(el, ctx, doc, band, isAlive).then((m) => {
    if (!m) return;
    cleanups.push(() => safe(() => m.destroy()));
    const state = { ...m.layers };
    el.insertBefore(toggleChips(LAYER_NAMES.map((id) => ({ id, label: LAYER_WORDS[id] })), (id) => state[id],
      (id) => { state[id] = !state[id]; safe(() => m.setLayers({ [id]: state[id] })); return state[id]; }, "Map layers"), el.querySelector(".ga-map"));
  });
}

function measureTool(el, ctx, doc, band, isAlive, cleanups) {
  const country = ctx && ctx.country;
  const proj = (mapOf(ctx) && mapOf(ctx).projection) || null;
  const places = arr(mapOf(ctx) && mapOf(ctx).places).filter((p) => obj(p) && isNum(+p.lon) && isNum(+p.lat) && p.name);
  let mode = "distance", m = null;
  const points = [];
  const out = h("div", { class: "ga-readout", "aria-live": "polite" });
  const listEl = h("ol", { class: "ga-points" });
  function redraw() {
    if (m) {
      for (let i = 0; i < 60; i++) safe(() => m.removeMarker(`ga-pt-${i}`));
      points.forEach((p, i) => safe(() => m.addMarker({ id: `ga-pt-${i}`, lon: p.ll[0], lat: p.ll[1] })));
      const line = points.map((p) => p.ll);
      if (mode === "area" && line.length >= 3) line.push(line[0]);
      safe(() => m.removePath("ga-measure"));
      if (line.length >= 2) safe(() => m.addPath("ga-measure", line, { dashed: mode === "area" }));
    }
    listEl.replaceChildren(...points.map((p) => h("li", {}, p.name)));
    const lines = [];
    const ll = points.map((p) => p.ll);
    if (mode === "distance") {
      if (ll.length < 2) lines.push("Add two or more points to measure a distance.");
      else {
        lines.push(`Distance along the points, on the globe: ${kmText(pathKm(ll), ctx)}.`);
        if (band >= 6) for (let i = 1; i < ll.length; i++) {
          const b = bearingDeg(ll[i - 1], ll[i]);
          lines.push(`${points[i - 1].name} to ${points[i].name}: ${kmText(haversineKm(ll[i - 1], ll[i]), ctx)}, setting off on a bearing of ${Math.round(b)}° (${COMPASS_WORDS[compass8(b)]}).`);
        }
      }
    } else {
      if (ll.length < 3) lines.push("Add three or more points to measure an area.");
      else {
        const a = polyAreaKm2(ll);
        lines.push(`Area on the globe: ${areaText(a, ctx)}. Perimeter: ${kmText(perimeterKm(ll), ctx)}.`);
        if (band >= 6 && proj) {
          const f = projectedAreaKm2(ll, proj);
          const pct = a > 0 ? (f - a) / a * 100 : 0;
          lines.push(`Measured flat on this map instead: ${areaText(f, ctx)}, ${fmt(Math.abs(pct), 1)} percent ${pct >= 0 ? "more" : "less"} than on the globe.`);
        }
      }
    }
    if (band >= 7 && proj && ll.length) {
      const lat = ll[ll.length - 1][1];
      const k = scaleFactorEW(lat, proj);
      lines.push(`At the last point (latitude ${fmt(lat, 2)}°) this map stretches east-west distances by a factor of ${fmt(1 / k, 4)} compared with the globe (scale factor ${fmt(k, 4)}).`);
    }
    out.replaceChildren(...lines.map((t) => h("p", {}, t)));
  }
  const add = (ll, name) => { if (points.length >= 60) return; points.push({ ll: [+ll[0], +ll[1]], name: name || `Point ${points.length + 1} (${fmt(+ll[1], 2)}°, ${fmt(+ll[0], 2)}°)` }); redraw(); };
  el.appendChild(pickChips([{ id: "distance", label: "Distance" }, { id: "area", label: "Area" }], mode, (id) => { mode = id; redraw(); }, "What to measure"));
  if (places.length) {
    const sel = h("select", { class: "ga-select", "aria-label": "Choose a place" }, places.map((p, i) => h("option", { value: String(i) }, p.name)));
    const addBtn = h("button", { type: "button", class: "ga-btn" }, "Add this place");
    addBtn.addEventListener("click", () => { const p = places[+sel.value]; if (p) add([+p.lon, +p.lat], p.name); });
    el.appendChild(h("div", { class: "ga-row" }, sel, addBtn));
  }
  const undo = h("button", { type: "button", class: "ga-btn" }, "Undo last point");
  undo.addEventListener("click", () => { points.pop(); redraw(); });
  const clear = h("button", { type: "button", class: "ga-btn" }, "Clear");
  clear.addEventListener("click", () => { points.length = 0; redraw(); });
  el.appendChild(h("div", { class: "ga-row" }, undo, clear));
  el.appendChild(out);
  el.appendChild(listEl);
  redraw();
  mapTool(el, ctx, doc, band, isAlive).then((mm) => {
    if (!mm) return;
    m = mm;
    cleanups.push(() => safe(() => mm.destroy()));
    const map = el.querySelector(".ga-map");
    if (map) el.insertBefore(map, out);
    if (typeof mm.onTap === "function") cleanups.push(mm.onTap((hit) => {
      if (!hit) return;
      if (hit.place && isNum(+hit.place.lon)) add([+hit.place.lon, +hit.place.lat], hit.place.name);
      else if (Array.isArray(hit.lonlat)) add(hit.lonlat);
    }));
    redraw();
  });
  void country;
}

function stationData(st, ctx) {
  if (!obj(st)) return null;
  if (st.from === "base") {
    const mo = obj(ctx && ctx.country && ctx.country.parts && ctx.country.parts.climate && ctx.country.parts.climate.months);
    if (!mo) return { ...st, tempC: null, rainMm: null };
    return { ...st, tempC: mo.tempC, rainMm: mo.rainMm, check: !!(st.check || mo.check), src: mo.src || st.src };
  }
  return st;
}
const has12 = (m) => Array.isArray(m) && m.length === 12 && m.every(isNum);

function climateChart(a, b) {
  const W = 340, H = 200, L = 34, R = 30, T = 10, B = 24, cw = (W - L - R) / 12;
  const rains = [...arr(a.rainMm), ...arr(b && b.rainMm)].filter(isNum);
  const temps = [...arr(a.tempC), ...arr(b && b.tempC)].filter(isNum);
  const rMax = Math.max(50, ...rains) * 1.1;
  const tMin = temps.length ? Math.floor(Math.min(...temps) - 2) : 0, tMax = temps.length ? Math.ceil(Math.max(...temps) + 2) : 30;
  const y = (v) => T + (H - T - B) * (1 - v / rMax), yt = (v) => T + (H - T - B) * (1 - (v - tMin) / Math.max(1, tMax - tMin));
  const kids = [svg("line", { x1: L, y1: H - B, x2: W - R, y2: H - B, class: "ga-axis" }), svg("line", { x1: L, y1: T, x2: L, y2: H - B, class: "ga-axis" })];
  const series = b ? [a, b] : [a];
  series.forEach((s, si) => {
    if (!has12(s.rainMm)) return;
    const bw = cw / (series.length + 0.5);
    s.rainMm.forEach((v, i) => kids.push(svg("rect", { x: L + i * cw + bw * 0.25 + si * bw, y: y(v), width: bw * 0.9, height: Math.max(0, H - B - y(v)), class: `ga-bar ga-s${si}` })));
  });
  series.forEach((s, si) => {
    if (!has12(s.tempC)) return;
    kids.push(svg("polyline", { points: s.tempC.map((v, i) => `${L + (i + 0.5) * cw},${yt(v)}`).join(" "), class: `ga-tline ga-s${si}`, fill: "none" }));
  });
  MONTHS.forEach((mn, i) => kids.push(svg("text", { x: L + (i + 0.5) * cw, y: H - 8, "text-anchor": "middle", class: "ga-tick" }, mn[0])));
  kids.push(svg("text", { x: 2, y: T + 8, class: "ga-tick" }, `${Math.round(rMax)} mm`));
  kids.push(svg("text", { x: W - 2, y: T + 8, "text-anchor": "end", class: "ga-tick" }, `${tMax}°C`));
  kids.push(svg("text", { x: W - 2, y: H - B, "text-anchor": "end", class: "ga-tick" }, `${tMin}°C`));
  return svg("svg", { viewBox: `0 0 ${W} ${H}`, class: "ga-chart", role: "img", "aria-label": "Rain as bars and temperature as lines, month by month; the same figures are in the table below." }, kids);
}

function climateTool(el, ctx, doc, band) {
  const all = arr(doc && doc.tools && doc.tools.climateCompare && doc.tools.climateCompare.stations).map((s) => stationData(s, ctx)).filter((s) => s && s.id);
  const ready = all.filter((s) => has12(s.rainMm) || has12(s.tempC));
  const waiting = all.filter((s) => !ready.includes(s));
  if (!ready.length) { el.appendChild(h("p", { class: "geo-note" }, "Figures for these stations are still to come.")); return; }
  let aId = ready[0].id, bId = ready[1] ? ready[1].id : null;
  const area = h("div", { class: "ga-climate" });
  const opts = (sel) => ready.map((s) => h("option", { value: s.id, selected: s.id === sel ? true : null }, s.name || s.id));
  const selA = h("select", { class: "ga-select", "aria-label": "First station" }, opts(aId));
  const selB = h("select", { class: "ga-select", "aria-label": "Second station" }, h("option", { value: "" }, "(none)"), opts(bId));
  selA.addEventListener("change", () => { aId = selA.value; draw(); });
  selB.addEventListener("change", () => { bId = selB.value || null; draw(); });
  el.appendChild(h("div", { class: "ga-row" }, selA, selB));
  if (waiting.length) el.appendChild(h("p", { class: "geo-note" }, `Figures still to come: ${waiting.map((s) => s.name || s.id).join(", ")}.`));
  el.appendChild(area);
  function readouts(s) {
    if (band < 6 || !has12(s.rainMm)) return null;
    const tot = annualTotal(s.rainMm), wd = wettestDriest(s.rainMm), si = seasonalityIndex(s.rainMm);
    return h("p", { class: "ga-readout" }, `${s.name}: ${fmt(tot)} mm of rain a year; wettest month ${MONTH_NAMES[wd.wet - 1]}, driest ${MONTH_NAMES[wd.dry - 1]}; ` +
      `seasonality index ${si == null ? "not available" : `${fmt(si, 2)} (${seasonalityClass(si)})`}.`);
  }
  function draw() {
    const a = ready.find((s) => s.id === aId) || ready[0];
    const b = bId && bId !== a.id ? ready.find((s) => s.id === bId) : null;
    const head = h("tr", {}, h("th", { scope: "col" }, "Month"), h("th", { scope: "col" }, `${a.name} rain (mm)`), h("th", { scope: "col" }, `${a.name} temperature (°C)`),
      b ? h("th", { scope: "col" }, `${b.name} rain (mm)`) : null, b ? h("th", { scope: "col" }, `${b.name} temperature (°C)`) : null,
      b && band >= 7 ? h("th", { scope: "col" }, "Rain difference (mm)") : null);
    const rows = MONTHS.map((mn, i) => {
      const ra = has12(a.rainMm) ? a.rainMm[i] : null, rb = b && has12(b.rainMm) ? b.rainMm[i] : null;
      return h("tr", {}, h("th", { scope: "row" }, MONTH_NAMES[i]), h("td", {}, ra == null ? "–" : fmt(ra)), h("td", {}, has12(a.tempC) ? fmt(a.tempC[i], 1) : "–"),
        b ? h("td", {}, rb == null ? "–" : fmt(rb)) : null, b ? h("td", {}, has12(b.tempC) ? fmt(b.tempC[i], 1) : "–") : null,
        b && band >= 7 ? h("td", {}, ra != null && rb != null ? fmt(ra - rb) : "–") : null);
    });
    area.replaceChildren(
      h("p", { class: "ga-legend" }, h("span", { class: "ga-key ga-s0" }, ""), ` ${a.name}`, b ? h("span", { class: "ga-key ga-s1" }, "") : null, b ? ` ${b.name}` : ""),
      climateChart(a, b),
      h("table", { class: "ga-table" }, h("caption", {}, "Monthly averages"), h("thead", {}, head), h("tbody", {}, rows)),
      readouts(a), b ? readouts(b) : null,
      (a.check || (b && b.check)) ? h("p", { class: "ga-check" }, "These numbers are still being checked.") : null,
      band >= 7 ? h("p", { class: "geo-note" }, "Averages like these describe a climate only when they come from many years of records, usually about 30; any one year can look quite different." +
        [a, b].filter((s) => s && s.period).map((s) => ` ${s.name}: ${s.period}.`).join("")) : null,
      h("p", { class: "geo-note", "data-src": [a.src, b && b.src].filter(Boolean).join("; ") || null }, `Sources: ${[a.src, b && b.src].filter(Boolean).join("; ")}`));
  }
  draw();
}

const PATTERNS = ["ga-pat-0", "ga-pat-1", "ga-pat-2", "ga-pat-3", "ga-pat-4", "ga-pat-5"];
function patternDefs() {
  const angles = [0, 45, 90, 135, -1, -2];
  return svg("defs", {}, angles.map((a, i) => {
    const kids = a === -1 ? [svg("circle", { cx: 3, cy: 3, r: 1.5, class: "ga-patmark" })] : a === -2 ? [svg("path", { d: "M0 0 L6 6 M6 0 L0 6", class: "ga-patline" })]
      : [svg("line", { x1: 0, y1: 0, x2: 0, y2: 6, class: "ga-patline" })];
    return svg("pattern", { id: PATTERNS[i], width: 6, height: 6, patternUnits: "userSpaceOnUse", patternTransform: a >= 0 ? `rotate(${a})` : null },
      svg("rect", { width: 6, height: 6, class: `ga-patbg ga-c${i}` }), kids);
  }));
}

function choroplethTool(el, ctx, doc, band) {
  const cmap = mapOf(ctx);
  const regions = arr(cmap && cmap.regions).filter((r) => obj(r) && r.id);
  const sets = arr(doc && doc.tools && doc.tools.choropleth && doc.tools.choropleth.datasets).filter((d) => obj(d) && d.id);
  if (!regions.length || !sets.length) { el.appendChild(h("p", { class: "geo-note" }, "Figures for this map are still to come.")); return; }
  const byId = Object.fromEntries(sets.map((d) => [d.id, d]));
  const valuesOf = (d) => {
    if (!d) return {};
    if (Array.isArray(d.derive) && d.derive.length === 2) return deriveRate(valuesOf(byId[d.derive[0]]), valuesOf(byId[d.derive[1]]));
    const v = obj(d.values) || {};
    const out = {};
    for (const [k, x] of Object.entries(v)) if (isNum(x)) out[k] = x;
    return out;
  };
  let cur = sets[0].id, method = "equal";
  const area = h("div", { class: "ga-choro" });
  el.appendChild(pickChips(sets.map((d) => ({ id: d.id, label: d.title || d.id })), cur, (id) => { cur = id; draw(); }, "What to shade"));
  const methodRow = band >= 6 ? pickChips([{ id: "equal", label: "Equal steps" }, { id: "quantile", label: "Same number in each" }], method, (id) => { method = id; draw(); }, "How to split the classes") : null;
  if (methodRow) el.appendChild(methodRow);
  el.appendChild(area);
  const maupItem = arr(doc && doc.sections && doc.sections.methods && doc.sections.methods.items).find((it) => obj(it) && (/maup/i.test(String(it.id)) || /modifiable areal|MAUP/i.test(advText(it.text, 7))));
  function draw() {
    const d = byId[cur];
    const W = 340, H = 200;
    const bounds = Array.isArray(cmap.bounds) && cmap.bounds.length === 4 ? cmap.bounds : null;
    const F = bounds ? safe(() => fit(bounds, cmap.projection, W, H, 10)) : null;
    const kids = [patternDefs()];
    if (F) {
      for (const ring of [arr(cmap.outline), ...arr(cmap.islands).map((i) => i && arr(i.poly))]) {
        const pts = arr(ring).filter((p) => Array.isArray(p) && p.length >= 2).map((p) => F.toScreen(p));
        if (pts.length >= 3) kids.push(svg("polygon", { points: pts.map((p) => p.join(",")).join(" "), class: "ga-land" }));
      }
    }
    const isCat = d.kind === "category";
    let classes = {}, legend = [], rowsData = [];
    if (isCat) {
      const field = typeof d.from === "string" && d.from.startsWith("map.regions.") ? d.from.slice(12) : "kind";
      const cats = [...new Set(regions.map((r) => String(r[field] ?? "other")))];
      regions.forEach((r) => { const c = String(r[field] ?? "other"); classes[r.id] = cats.indexOf(c) % PATTERNS.length; rowsData.push([r.name || r.id, c, cats.indexOf(c) + 1]); });
      legend = cats.map((c, i) => [i % PATTERNS.length, c]);
    } else {
      const vals = valuesOf(d);
      const list = regions.map((r) => vals[r.id]).filter(isNum);
      if (!list.length) {
        area.replaceChildren(h("p", { class: "geo-note" }, "Figures for this map are still to come."), d.check ? h("p", { class: "ga-check" }, "Still being checked.") : null);
        return;
      }
      const br = classBreaks(list, 5, band >= 6 ? method : "equal");
      regions.forEach((r) => { const k = classOf(vals[r.id], br); classes[r.id] = k; rowsData.push([r.name || r.id, isNum(vals[r.id]) ? sig(vals[r.id]) : "–", k >= 0 ? k + 1 : "–"]); });
      legend = br.slice(0, -1).map((lo, i) => [i, `${sig(lo)} to ${sig(br[i + 1])}${d.unit ? ` ${d.unit}` : ""}`]);
    }
    if (F) {
      const rad = Math.max(8, Math.min(W, H) * 0.045);
      for (const r of regions) {
        const k = classes[r.id];
        const fillAttr = k >= 0 && isCat ? `fill:url(#${PATTERNS[k]})` : null;
        const cls = `ga-reg ${k >= 0 ? (isCat ? "" : `ga-q${k}`) : "ga-missing"}`;
        const poly = arr(r.poly).filter((p) => Array.isArray(p) && p.length >= 2);
        if (poly.length >= 3) kids.push(svg("polygon", { points: poly.map((p) => F.toScreen(p).join(",")).join(" "), class: cls, style: fillAttr, "data-region": r.id }));
        else if (Array.isArray(r.labelAt)) { const [x, y] = F.toScreen(r.labelAt); kids.push(svg("circle", { cx: x, cy: y, r: rad, class: cls, style: fillAttr, "data-region": r.id })); }
      }
    }
    const legendEl = h("ul", { class: "ga-legend" }, legend.map(([k, text]) => h("li", {},
      svg("svg", { width: 18, height: 18, "aria-hidden": "true" }, svg("rect", { width: 18, height: 18, class: isCat ? "ga-reg" : `ga-reg ga-q${k}`, style: isCat ? `fill:url(#${PATTERNS[k]})` : null })),
      ` ${isCat ? `${k + 1}. ` : ""}${text}`)));
    const table = h("table", { class: "ga-table" }, h("caption", {}, d.title || d.id),
      h("thead", {}, h("tr", {}, h("th", { scope: "col" }, "Province or comarca"), h("th", { scope: "col" }, isCat ? "Kind" : `Value${d.unit ? ` (${d.unit})` : ""}`), h("th", { scope: "col" }, isCat ? "Pattern" : "Class"))),
      h("tbody", {}, rowsData.map((row) => h("tr", {}, h("th", { scope: "row" }, row[0]), h("td", {}, String(row[1])), h("td", {}, String(row[2]))))));
    area.replaceChildren(
      svg("svg", { viewBox: `0 0 ${W} ${H}`, class: "ga-chart", role: "img", "aria-label": `${d.title || d.id}, each province or comarca drawn as a circle at its label point; the table below has the same figures.` }, kids),
      h("p", { class: "geo-note" }, "Each province or comarca is drawn as a soft circle at its label point, because its border is not mapped here yet."),
      legendEl, table,
      isCat ? null : h("p", { class: "geo-note" }, "Shading totals for areas of different size can mislead; use rates."),
      !isCat && band >= 7 ? h("p", { class: "geo-note" }, maupItem ? advText(maupItem.text, 6) : "The modifiable areal unit problem: drawing the same figures with different boundaries, or at a different scale, can change the pattern you see.") : null,
      d.check ? h("p", { class: "ga-check" }, "Still being checked.") : null,
      h("p", { class: "geo-note", "data-src": d.src || null }, d.src ? `Source: ${d.src}` : ""));
  }
  draw();
}

const PARAM_WORDS = {
  basinKm2: ["Area of the canal's water basin", "km²"], basinRainMm: ["Rain on the basin in a year", "mm"], runoffFrac: ["Share of the rain that reaches the lakes", ""],
  evapMm: ["Water lost from the lake to the air in a year", "mm"], lakeKm2: ["Area of Gatun Lake", "km²"], transitsPerDay: ["Ships through the locks each day", ""],
  neoShare: ["Share of ships using the newer, larger locks", ""], m3PerPanamax: ["Water used by one ship in the older locks", "m³"],
  neoSaving: ["Share of water the newer locks re-use", ""], neoVolumeRatio: ["Water in the newer locks, compared with the older", "times"],
  townM3PerDay: ["Water taken for drinking each day", "m³"],
};
const B5_PARAMS = ["basinRainMm", "transitsPerDay", "lakeKm2"];
function waterTool(el, ctx, doc, band) {
  const wb = obj(doc && doc.tools && doc.tools.waterBudget);
  const defs = obj(wb && wb.defaults);
  if (!defs) { el.appendChild(h("p", { class: "geo-note" }, "This country has no water budget yet.")); return; }
  const keys = Object.keys(defs).filter((k) => !k.startsWith("_") && obj(defs[k]) && isNum(defs[k].v));
  const start = () => Object.fromEntries(keys.map((k) => [k, defs[k].v]));
  const p = start();
  el.appendChild(h("p", { class: "ga-first" }, "A simplified teaching model, not the canal's real accounts."));
  const out = h("div", { class: "ga-readout", "aria-live": "polite" });
  const sliders = h("div", { class: "ga-sliders" });
  const inputs = {};
  const shown = keys.filter((k) => band >= 6 || B5_PARAMS.includes(k));
  for (const k of shown) {
    const d = defs[k], [label, unit] = PARAM_WORDS[k] || [k, ""];
    const lo = isNum(d.min) ? d.min : Math.min(0, d.v), hi = isNum(d.max) ? d.max : Math.max(1, d.v * 2);
    const step = hi - lo <= 2 ? 0.01 : hi - lo <= 100 ? 1 : Math.pow(10, Math.max(0, Math.floor(Math.log10(hi - lo)) - 2));
    const id = `ga-w-${k}`;
    const val = h("output", { for: id, class: "ga-val" });
    const inp = h("input", { type: "range", id, min: lo, max: hi, step, value: d.v, class: "ga-range" });
    const show = () => { val.textContent = `${fmt(+inp.value, step < 1 ? 2 : 0)}${unit ? ` ${unit}` : ""}`; };
    inp.addEventListener("input", () => { p[k] = +inp.value; show(); calc(); });
    inputs[k] = { inp, show };
    show();
    const isFact = d.is === "fact";
    sliders.appendChild(h("div", { class: "ga-slider" },
      h("label", { for: id }, label), h("div", { class: "ga-row" }, inp, val),
      h("p", { class: isFact ? "ga-fact" : "ga-assume", "data-src": d.src || null }, isFact ? `Starting value is a fact${d.src ? ` (${d.src})` : ""}.` : `Starting value is an assumption: yours to change.${d.src ? ` ${d.src}.` : ""}`),
      d.check ? h("p", { class: "ga-check" }, "Still being checked.") : null));
  }
  const reset = h("button", { type: "button", class: "ga-btn" }, "Reset to start values");
  reset.addEventListener("click", () => { Object.assign(p, start()); for (const k of shown) { inputs[k].inp.value = p[k]; inputs[k].show(); } calc(); });
  function calc() {
    const r = waterBudget(p);
    const dir = r.balanceKm3 >= 0 ? "more water comes in than goes out" : "more water goes out than comes in";
    out.replaceChildren(
      h("p", {}, `In a year: ${fmt(r.inflowKm3, 2)} km³ flows in from the basin; ${fmt(r.evapKm3, 2)} km³ is lost to the air; ${fmt(r.locksKm3, 2)} km³ goes through the locks; ${fmt(r.townKm3, 2)} km³ is taken for drinking water.`),
      h("p", { class: "ga-balance" }, `Balance: ${r.balanceKm3 >= 0 ? "+" : "−"}${fmt(Math.abs(r.balanceKm3), 2)} km³ a year, so ${dir}. Spread over the lake, that is about ${r.lakeCmPerDay >= 0 ? "+" : "−"}${fmt(Math.abs(r.lakeCmPerDay), 2)} cm a day.`));
  }
  el.append(out, sliders, h("div", { class: "ga-row" }, reset));
  if (band >= 7) el.appendChild(h("div", { class: "ga-leftout" }, h("p", {}, "What this model leaves out:"),
    h("ul", {}, ["water stored upstream in other reservoirs", "groundwater", "the timing of the wet and dry seasons", "water let out over the spillways in floods", "water used to make electricity"].map((t) => h("li", {}, t)))));
  calc();
}

function toolsOffered(ctx, doc, hasMap) {
  const out = [];
  const cmap = mapOf(ctx);
  if (hasMap && cmap) out.push("layers", "measure");
  if (arr(doc && doc.tools && doc.tools.climateCompare && doc.tools.climateCompare.stations).length) out.push("climate");
  if (arr(doc && doc.tools && doc.tools.choropleth && doc.tools.choropleth.datasets).length && arr(cmap && cmap.regions).length) out.push("choropleth");
  if (obj(doc && doc.tools && doc.tools.waterBudget) && obj(doc.tools.waterBudget.defaults)) out.push("water");
  return out;
}

export function openTool(id, el, ctx, doc, band) {
  if (!ADV_TOOLS.includes(id) || !el) return () => {};
  if (id === "water" && !(obj(doc && doc.tools) && obj(doc.tools.waterBudget))) return () => {};
  injectCss();
  let alive = true;
  const cleanups = [];
  const isAlive = () => alive;
  const host = h("div", { class: "ga-tool-body" });
  el.appendChild(host);
  try {
    if (id === "layers") layersTool(host, ctx, doc, band, isAlive, cleanups);
    else if (id === "measure") measureTool(host, ctx, doc, band, isAlive, cleanups);
    else if (id === "climate") climateTool(host, ctx, doc, band);
    else if (id === "choropleth") choroplethTool(host, ctx, doc, band);
    else if (id === "water") waterTool(host, ctx, doc, band);
  } catch (e) { host.appendChild(h("p", { class: "geo-note" }, "This tool could not open.")); }
  return () => { alive = false; for (const f of cleanups.splice(0)) safe(f); host.remove(); };
}

// ---------------- the "Going further" area ----------------
let lastState = { active: false, band: null, chosen: null, iso2: null, sections: [], tools: [] };
if (typeof window !== "undefined") window.__wfGeoAdv = () => JSON.parse(JSON.stringify({ ...lastState, active: advBand() != null && advBand() >= 5, band: advBand(), chosen: advChosen() }));

export function mountAdvanced(el, ctx) {
  if (!el) return () => {};
  const country = ctx && ctx.country;
  const iso2 = country && typeof country.iso2 === "string" ? country.iso2.toLowerCase() : null;
  let alive = true, closeTool = null, run = 0;
  const root = h("section", { class: "ga-root", "aria-label": "Going further" });
  root.hidden = true;
  el.appendChild(root);
  const stop = () => { if (closeTool) { safe(closeTool); closeTool = null; } };

  async function render() {
    const my = ++run;
    stop();
    const band = advBand();
    lastState = { active: false, band, chosen: advChosen(), iso2, sections: [], tools: [] };
    if (!iso2 || band == null || band < 5) { root.replaceChildren(); root.hidden = true; return; }
    injectCss();
    lastState.active = true;
    root.hidden = false;
    const title = h("h3", { class: "ga-title", id: "ga-title", tabindex: "-1" }, "Going further");
    root.replaceChildren(title, h("p", { class: "geo-note" }, "Loading…"));
    const doc = await loadAdvanced(iso2);
    if (!alive || my !== run) return;
    if (!doc) { root.replaceChildren(h("h3", { class: "ga-title" }, `Going further for ${country.name || iso2.toUpperCase()} is coming.`)); return; }
    const mapLib = ctx && typeof ctx.use === "function" ? await safe(() => ctx.use("map")) : null;
    if (!alive || my !== run) return;
    const chipsRow = pickChips(ADV_CHOICES.map((c) => ({ id: c.band, label: c.label })), band, (b) => { advSetBand(b); }, "Level");
    const group = h("div", { class: "ga-cards" });
    for (const key of ADV_SECTIONS) {
      const card = safe(() => sectionCard(ctx, key, doc.sections[key], band, group));
      if (card) { group.appendChild(card); lastState.sections.push(key); }
    }
    for (const key of ADV_LISTS) {
      const card = safe(() => listCard(key, doc[key], band, group));
      if (card) { group.appendChild(card); lastState.sections.push(key); }
    }
    const offered = toolsOffered(ctx, doc, !!(mapLib && typeof mapLib.createMap === "function"));
    lastState.tools = offered;
    const toolArea = h("div", { class: "ga-tools" });
    const toolList = h("div", { class: "ga-toolbtns" }, offered.map((id) => {
      const b = h("button", { type: "button", class: "ga-btn ga-toolbtn", "data-ga-tool": id }, TOOL_TITLES[id]);
      b.addEventListener("click", () => {
        stop();
        toolList.hidden = true;
        const { box, head } = toolBox(id, TOOL_TITLES[id], () => { stop(); box.remove(); toolList.hidden = false; safe(() => b.focus()); });
        toolArea.appendChild(box);
        const close = openTool(id, box, ctx, doc, advBand() || band);
        closeTool = () => { safe(close); box.remove(); toolList.hidden = false; };
        safe(() => head.focus());
      });
      return b;
    }));
    toolArea.appendChild(toolList);
    root.replaceChildren(title, chipsRow,
      doc.template ? h("p", { class: "geo-note" }, "This is a first sample; more is being written.") : null,
      group,
      offered.length ? h("h4", { class: "ga-sub" }, "Tools") : null, offered.length ? toolArea : null);
  }

  const off = (() => { const fn = () => { if (alive) render(); }; listeners.add(fn); return () => listeners.delete(fn); })();
  render();
  return () => { alive = false; off(); stop(); root.remove(); };
}
