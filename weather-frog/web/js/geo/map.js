// Geography Animals: the map engine (work order W2, docs/geography-animals-spec.md sections 3.1 and 5.2).
// One inline SVG per map. The viewBox is in projected units (geomath.js makeProjection: x = (lon - lon0) * k,
// y = -(lat - lat0)); pan and zoom change the viewBox. Labels and markers are drawn in screen pixels inside groups
// that are re-scaled whenever the view changes, so text stays the same size at every zoom.
// No facts live here: every name and line of text comes from the data files or the caller.
import { makeProjection, inOutline, nearestRegion, pointInPoly, haversineKm, alongPath, fit, boundsOf } from "./geomath.js";
import { pic } from "./ui.js";

const SVG_NS = "http://www.w3.org/2000/svg";
const MAX_ZOOM = 6;
const TAP_SLOP = 8;          // px a pointer may move and still be a tap
const LINE_REACH = 14;       // px from a river or canal that still counts as touching it

// ---------- small element helpers (exported for this builder's other files) ----------
export function gmEl(tag, attrs, ...kids) {
  const el = document.createElement(tag);
  setAttrs(el, attrs);
  for (const c of kids.flat()) { if (c == null || c === false) continue; el.appendChild(typeof c === "object" ? c : document.createTextNode(String(c))); }
  return el;
}
export function gmSvg(tag, attrs, ...kids) {
  const el = document.createElementNS(SVG_NS, tag);
  setAttrs(el, attrs);
  for (const c of kids.flat()) { if (c == null || c === false) continue; el.appendChild(typeof c === "object" ? c : document.createTextNode(String(c))); }
  return el;
}
function setAttrs(el, attrs) {
  for (const k of Object.keys(attrs || {})) {
    const v = attrs[k];
    if (v == null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else if (k === "class") el.setAttribute("class", v);
    else if (k === "text") el.textContent = v;
    else if (k === "hidden") el.hidden = !!v;
    else el.setAttribute(k, v === true ? "" : String(v));
  }
}

// ---------- shared words (interface words, not facts) ----------
export const KIND_WORDS = {
  province: "Province", comarca: "Comarca: a region an Indigenous people governs", state: "State", region: "Region",
  district: "District", territory: "Territory", county: "County", department: "Department",
  capital: "Capital city", city: "City", town: "Town", port: "Port", mountain: "Mountain", volcano: "Volcano",
  lake: "Lake", island: "Island", park: "Park", site: "Special place",
  river: "River", canal: "Canal", range: "Mountain range", road: "Road", border: "Border",
  gulf: "Gulf", forest: "Forest", sea: "Sea", neighbour: "Neighbouring country", habitat: "Habitat",
};
export function kindWord(kind) { return KIND_WORDS[kind] || (kind ? kind[0].toUpperCase() + kind.slice(1) : ""); }

// "8.4° N, 80.1° W" (one decimal, as 3.1 asks for b4).
export function fmtLonLat(ll) {
  if (!Array.isArray(ll)) return "";
  const [lon, lat] = ll;
  const f = (v) => (Math.round(Math.abs(v) * 10) / 10).toFixed(1);
  return `${f(lat)}° ${lat >= 0 ? "N" : "S"}, ${f(lon)}° ${lon >= 0 ? "E" : "W"}`;
}

// The layers a band sees by default (1.4).
export function layersForBand(kind, band) {
  const b = band || 1;
  if (kind === "country") {
    return { regions: b >= 2, places: true, lines: true, areas: b >= 2, seas: b >= 2, neighbours: b >= 2, grid: b >= 4, habitats: false };
  }
  return { regions: false, places: false, lines: true, areas: false, seas: true, neighbours: false, grid: b >= 3, habitats: false };
}

function motionReduced(ctx) {
  if (ctx) {
    if (typeof ctx.reducedMotion === "function") { try { return !!ctx.reducedMotion(); } catch { /* fall through */ } }
    else if (ctx.reducedMotion != null) return !!ctx.reducedMotion;
  }
  try { return window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch { return false; }
}
const arr = (v) => (Array.isArray(v) ? v : []);
const isPt = (p) => Array.isArray(p) && p.length >= 2 && isFinite(p[0]) && isFinite(p[1]);
const placePt = (p) => (p && isFinite(p.lon) && isFinite(p.lat) ? [Number(p.lon), Number(p.lat)] : null);

function bandOf(ctx) { const b = Number(ctx?.band); return b >= 1 && b <= 4 ? b : 1; }
function showsFn(ctx) {
  const band = bandOf(ctx);
  return (item) => {
    if (!item) return false;
    if (ctx && typeof ctx.shows === "function") return !!ctx.shows(item);
    return (item.minBand || 1) <= band && band <= (item.maxBand || 4);
  };
}
function textFn(ctx) {
  return (t) => {
    if (ctx && typeof ctx.t === "function") return ctx.t(t) || "";
    if (typeof t === "string") return t;
    return (t && t.b1) || "";
  };
}

function lonLatBoundsOfPolys(polys) {
  const pts = [];
  for (const p of polys) for (const q of arr(p)) if (isPt(q)) pts.push(q);
  if (!pts.length) return null;
  try { const b = boundsOf(pts); if (Array.isArray(b) && b.length === 4 && b.every(isFinite)) return b; } catch { /* own below */ }
  let w = Infinity, s = Infinity, e = -Infinity, n = -Infinity;
  for (const [x, y] of pts) { w = Math.min(w, x); e = Math.max(e, x); s = Math.min(s, y); n = Math.max(n, y); }
  return [w, s, e, n];
}

function polyD(points, P) {
  let d = "";
  for (const p of points) {
    if (!isPt(p)) continue;
    const [x, y] = P.to(p);
    d += (d ? "L" : "M") + x.toFixed(4) + " " + y.toFixed(4);
  }
  return d;
}

function distToSeg(px, py, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay;
  const l2 = dx * dx + dy * dy;
  let t = l2 ? ((px - ax) * dx + (py - ay) * dy) / l2 : 0;
  t = Math.max(0, Math.min(1, t));
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}

// Simple shape per kind of place, so colour is never the only signal.
function placeSymbol(kind, r) {
  const star = (rr) => {
    const pts = [];
    for (let i = 0; i < 10; i++) {
      const a = -Math.PI / 2 + i * Math.PI / 5, q = i % 2 ? rr * 0.45 : rr;
      pts.push((q * Math.cos(a)).toFixed(2) + "," + (q * Math.sin(a)).toFixed(2));
    }
    return gmSvg("polygon", { points: pts.join(" "), class: "gm-sym" });
  };
  switch (kind) {
    case "capital": return star(r * 1.5);
    case "mountain": case "volcano": return gmSvg("polygon", { points: `0,${-r * 1.3} ${r * 1.2},${r} ${-r * 1.2},${r}`, class: "gm-sym" });
    case "island": case "site": return gmSvg("polygon", { points: `0,${-r * 1.2} ${r * 1.2},0 0,${r * 1.2} ${-r * 1.2},0`, class: "gm-sym" });
    case "port": return gmSvg("rect", { x: -r, y: -r, width: r * 2, height: r * 2, rx: 1.5, class: "gm-sym" });
    case "park": return gmSvg("polygon", { points: `0,${-r * 1.4} ${r * 1.1},${r * 0.7} ${-r * 1.1},${r * 0.7}`, class: "gm-sym" });
    case "town": return gmSvg("circle", { r: r * 0.75, class: "gm-sym" });
    default: return gmSvg("circle", { r, class: "gm-sym" });
  }
}

// ---------- createMap ----------
export function createMap(el, opts = {}) {
  const { kind = "country", ctx = null, continent = null, interactive = true } = opts;
  const country = opts.country !== undefined ? opts.country : (ctx ? ctx.country : null);
  const band = bandOf(ctx);
  const shows = showsFn(ctx);
  const T = textFn(ctx);
  const world = ctx ? ctx.world : null;
  const shapes = opts.shapes || (ctx ? ctx.shapes : null);
  const cmap = country && country.map ? country.map : null;

  const projSpec = kind === "country"
    ? (cmap && cmap.projection) || { lon0: 0, lat0: 0, k: 1 }
    : (shapes && shapes.projection) || { lon0: 0, lat0: 0, k: 1 };
  const P = makeProjection(projSpec);

  // Area of interest in lon/lat.
  let llBounds = null;
  if (kind === "country") {
    llBounds = cmap && Array.isArray(cmap.bounds) && cmap.bounds.length === 4 ? cmap.bounds.slice()
      : lonLatBoundsOfPolys([...arr(cmap && cmap.outline), ...arr(cmap && cmap.islands).map((i) => i && i.poly)]);
  } else if (kind === "continent") {
    const cs = arr(shapes && shapes.continents).find((c) => c && c.id === continent);
    const b = cs ? lonLatBoundsOfPolys(arr(cs.polys)) : null;
    if (b) {
      const gx = (b[2] - b[0]) * 0.08, gy = (b[3] - b[1]) * 0.08;
      llBounds = [Math.max(-180, b[0] - gx), Math.max(-90, b[1] - gy), Math.min(180, b[2] + gx), Math.min(90, b[3] + gy)];
    }
  }
  if (!llBounds) llBounds = (shapes && Array.isArray(shapes.bounds) && shapes.bounds.length === 4) ? shapes.bounds.slice() : [-180, -90, 180, 90];

  const c1 = P.to([llBounds[0], llBounds[3]]), c2 = P.to([llBounds[2], llBounds[1]]);
  let bx = Math.min(c1[0], c2[0]), by = Math.min(c1[1], c2[1]);
  let bw = Math.max(Math.abs(c2[0] - c1[0]), 1e-6), bh = Math.max(Math.abs(c2[1] - c1[1]), 1e-6);
  // Pad a little and settle on an aspect between 1.2 and 2.1, so a long thin country is not a sliver on a phone.
  const pad = kind === "country" ? 0.04 : 0;
  bx -= bw * pad; by -= bh * pad; bw *= 1 + 2 * pad; bh *= 1 + 2 * pad;
  const aspect = Math.max(1.2, Math.min(2.1, bw / bh));
  if (bw / bh > aspect) { const nh = bw / aspect; by -= (nh - bh) / 2; bh = nh; }
  else { const nw = bh * aspect; bx -= (nw - bw) / 2; bw = nw; }
  const base = { x: bx, y: by, w: bw, h: bh };
  let vb = { ...base };

  const layers = { ...layersForBand(kind, band), ...(opts.layers || {}) };
  const tapFns = [];
  const scalables = [];   // { g, x, y }
  const markers = new Map();
  const timers = new Set();
  const cleanups = [];
  let destroyed = false;

  const wrap = gmEl("div", { class: `gm-map gm-${kind} gm-b${band}`, "data-kind": kind });
  const svg = gmSvg("svg", {
    class: "gm-svg", viewBox: `${vb.x} ${vb.y} ${vb.w} ${vb.h}`, preserveAspectRatio: "xMidYMid meet",
    role: "group", "aria-label": opts.label || (kind === "country" && country ? `Map of ${country.name || ""}` : "Map of the world"),
  });
  svg.style.aspectRatio = `${base.w} / ${base.h}`;
  if (interactive) { svg.setAttribute("tabindex", "0"); svg.setAttribute("aria-roledescription", "map"); }
  else { svg.style.touchAction = "auto"; svg.style.cursor = "default"; }
  wrap.appendChild(svg);
  el.appendChild(wrap);

  const G = {};
  const order = ["sea", "grid", "land", "areas", "regions", "lines", "paths", "habitats", "regionLabels", "seaLabels", "neighbourLabels", "lineLabels", "places", "markers"];
  for (const name of order) { G[name] = gmSvg("g", { class: `gm-g-${name}` }); svg.appendChild(G[name]); }
  const LAYER_GROUPS = {
    regions: ["regions", "regionLabels"], places: ["places"], lines: ["lines", "lineLabels"], areas: ["areas"],
    seas: ["seaLabels"], neighbours: ["neighbourLabels"], grid: ["grid"], habitats: ["habitats"],
  };

  // Background sea, far bigger than the view so panning never shows an edge.
  G.sea.appendChild(gmSvg("rect", { class: "gm-sea", x: base.x - base.w * 5, y: base.y - base.h * 5, width: base.w * 11, height: base.h * 11 }));

  function scalable(group, lonlat, build, attrs = {}) {
    const [x, y] = P.to(lonlat);
    const g = gmSvg("g", attrs);
    build(g);
    group.appendChild(g);
    const rec = { g, x, y };
    scalables.push(rec);
    return rec;
  }
  function label(group, lonlat, text, cls, size, anchor = "middle", dx = 0, dy = 0) {
    if (!text || !isPt(lonlat)) return null;
    return scalable(group, lonlat, (g) => {
      g.appendChild(gmSvg("text", { class: `gm-label ${cls || ""}`, x: dx, y: dy, "text-anchor": anchor, "font-size": size, "dominant-baseline": "middle" }, text));
    }, { class: "gm-lab-g", "aria-hidden": "true" });
  }

  // Focus and keyboard / screen-reader activation of map items.
  function makeFocusable(node, kindName, item, lonlat, name) {
    node.setAttribute("data-kind", kindName);
    node.setAttribute("data-id", item.id || item.a2 || "");
    if (!interactive) return;
    node.setAttribute("role", "button");
    node.setAttribute("tabindex", "0");
    node.setAttribute("aria-label", name);
    const fire = () => emit(hitFor(kindName, item, lonlat));
    node.addEventListener("keydown", (e) => {
      if (e.key === "Enter" || e.key === " ") { e.preventDefault(); e.stopPropagation(); fire(); }
    });
    // A click with detail 0 comes from VoiceOver or another assistive tool, not from a finger (those go through the
    // pointer handler on the svg).
    node.addEventListener("click", (e) => { if (e.detail === 0) { e.preventDefault(); fire(); } });
  }

  function hitFor(kindName, item, lonlat) {
    const h = { lonlat: lonlat ? lonlat.slice() : null, region: null, place: null, line: null, continent: null, sea: null, neighbour: null, habitat: null, keyboard: true };
    if (kindName in h) h[kindName] = item;
    return h;
  }

  // ---------- drawing ----------
  const fontBase = band <= 2 ? 14 : 12;

  if (kind === "country" && cmap) {
    for (const ring of arr(cmap.outline)) {
      const d = polyD(arr(ring), P);
      if (d) G.land.appendChild(gmSvg("path", { class: "gm-land", d: d + "Z", "vector-effect": "non-scaling-stroke" }));
    }
    for (const isl of arr(cmap.islands)) {
      const d = isl && polyD(arr(isl.poly), P);
      if (d) {
        const p = gmSvg("path", { class: "gm-land gm-island", d: d + "Z", "vector-effect": "non-scaling-stroke" });
        p.appendChild(gmSvg("title", {}, isl.name || ""));
        G.land.appendChild(p);
      }
    }
    // Areas (lakes, gulfs, forests, parks): filled shapes, no text of their own.
    for (const a of arr(cmap.areas)) {
      if (!a || !shows(a)) continue;
      const d = polyD(arr(a.poly), P);
      if (d) G.areas.appendChild(gmSvg("path", { class: `gm-area gm-area-${a.kind || "x"}`, d: d + "Z", "data-kind": "area", "data-id": a.id || "", "vector-effect": "non-scaling-stroke" }));
    }
    // Regions: a polygon when the data has one, else a soft circle round the label (never a made-up border).
    const softR = Math.max(base.w, base.h) * 0.045;
    for (const r of arr(cmap.regions)) {
      if (!r || !isPt(r.labelAt) || !shows(r)) continue;
      const name = `${r.name || ""}, ${kindWord(r.kind)}`;
      let node;
      if (Array.isArray(r.poly) && r.poly.length >= 3) node = gmSvg("path", { class: "gm-region", d: polyD(r.poly, P) + "Z", "vector-effect": "non-scaling-stroke" });
      else { const [x, y] = P.to(r.labelAt); node = gmSvg("circle", { class: "gm-region gm-region-soft", cx: x, cy: y, r: softR, "vector-effect": "non-scaling-stroke" }); }
      makeFocusable(node, "region", r, r.labelAt, name);
      G.regions.appendChild(node);
      label(G.regionLabels, r.labelAt, r.name, "gm-region-label", fontBase - 1);
    }
    // Lines: rivers, canals, ranges, roads, borders.
    for (const l of arr(cmap.lines)) {
      if (!l || !shows(l)) continue;
      const pts = arr(l.points).filter(isPt);
      if (pts.length < 2) continue;
      const d = polyD(pts, P);
      const g = gmSvg("g", { class: `gm-line-g gm-line-${l.kind || "x"}` });
      g.appendChild(gmSvg("path", { class: "gm-line-hit", d, "vector-effect": "non-scaling-stroke" }));
      g.appendChild(gmSvg("path", { class: `gm-line gm-${l.kind || "x"}`, d, "vector-effect": "non-scaling-stroke" }));
      let mid = pts[Math.floor(pts.length / 2)];
      try { const m = alongPath(pts, 0.5); if (isPt(m)) mid = m; } catch { /* keep the middle point */ }
      makeFocusable(g, "line", l, mid, `${l.name || ""}, ${kindWord(l.kind)}`);
      G.lines.appendChild(g);
      label(G.lineLabels, mid, l.name, `gm-line-label gm-ll-${l.kind || "x"}`, fontBase - 2, "middle", 0, -10);
    }
    // Places: a symbol per kind plus its name.
    for (const p of arr(cmap.places)) {
      const ll = placePt(p);
      if (!p || !ll || !shows(p)) continue;
      const rec = scalable(G.places, ll, (g) => {
        g.appendChild(gmSvg("circle", { class: "gm-place-hit", r: 20 }));
        const sym = placeSymbol(p.kind, band <= 1 ? 8 : 6);
        g.appendChild(sym);
        g.appendChild(gmSvg("text", { class: "gm-label gm-place-label", x: band <= 1 ? 13 : 10, y: 0, "dominant-baseline": "middle", "font-size": fontBase }, p.name || ""));
      }, { class: `gm-place gm-place-${p.kind || "x"}` });
      makeFocusable(rec.g, "place", p, ll, `${p.name || ""}, ${kindWord(p.kind)}`);
    }
    for (const s of arr(cmap.seas)) if (s && shows(s)) label(G.seaLabels, s.labelAt, s.name, "gm-sea-label", fontBase - 1);
    for (const n of arr(cmap.neighbours)) if (n) label(G.neighbourLabels, n.labelAt, n.name, "gm-neighbour-label", fontBase);
    for (const hb of arr(cmap.habitats)) {
      if (!hb || !isPt(hb.at)) continue;
      const rec = scalable(G.habitats, hb.at, (g) => {
        g.appendChild(gmSvg("circle", { class: "gm-habitat-dot", r: 9 }));
        g.appendChild(gmSvg("text", { class: "gm-label gm-habitat-label", x: 0, y: 20, "text-anchor": "middle", "font-size": fontBase - 1 }, hb.name || ""));
      }, { class: "gm-habitat" });
      makeFocusable(rec.g, "habitat", hb, hb.at, `${hb.name || ""}, ${kindWord("habitat")}`);
    }
    // Grid every degree (b4): lines only, with small numbers on the edge.
    const [w, s, e, n] = llBounds;
    for (let lon = Math.ceil(w - 2); lon <= Math.floor(e + 2); lon++) {
      G.grid.appendChild(gmSvg("path", { class: "gm-grid", d: polyD([[lon, s - 3], [lon, n + 3]], P), "vector-effect": "non-scaling-stroke" }));
      label(G.grid, [lon, n - (n - s) * 0.02], `${Math.abs(lon)}°${lon < 0 ? "W" : lon > 0 ? "E" : ""}`, "gm-grid-label", 10);
    }
    for (let lat = Math.ceil(s - 2); lat <= Math.floor(n + 2); lat++) {
      G.grid.appendChild(gmSvg("path", { class: "gm-grid", d: polyD([[w - 3, lat], [e + 3, lat]], P), "vector-effect": "non-scaling-stroke" }));
      label(G.grid, [w + (e - w) * 0.01, lat], `${Math.abs(lat)}°${lat < 0 ? "S" : lat > 0 ? "N" : ""}`, "gm-grid-label", 10, "start");
    }
  }

  if (kind !== "country") {
    // Continents from world-shapes.json (stylised drawings, not coastlines).
    const contName = (id) => (arr(world && world.continents).find((c) => c && c.id === id) || {}).name || id;
    for (const cs of arr(shapes && shapes.continents)) {
      if (!cs) continue;
      const d = arr(cs.polys).map((p) => polyD(arr(p), P)).filter(Boolean).map((x) => x + "Z").join("");
      if (!d) continue;
      const node = gmSvg("path", { class: "gm-cont", d, "vector-effect": "non-scaling-stroke" });
      const wc = arr(world && world.continents).find((c) => c && c.id === cs.id);
      makeFocusable(node, "continent", { id: cs.id, name: contName(cs.id) }, wc && isPt(wc.labelAt) ? wc.labelAt : null, contName(cs.id));
      G.land.appendChild(node);
    }
    if (kind === "world") {
      for (const c of arr(world && world.continents)) if (c) label(G.regionLabels, c.labelAt, c.name, "gm-cont-label", fontBase + 2);
      G.regionLabels.setAttribute("data-always", "1");
    }
    for (const o of arr(world && world.oceans)) if (o && kind === "world") label(G.seaLabels, o.labelAt, o.name, "gm-sea-label gm-ocean-label", fontBase);
    // Lines across the world, by band (1.4): b1 the Equator as "the warm middle line"; b2 its name and the poles;
    // b3 the tropics, hemispheres and a 30-degree grid; b4 the polar circles and the Prime Meridian.
    const wantLine = (id) => {
      if (id === "equator") return true;
      if (id === "tropic-cancer" || id === "tropic-capricorn") return band >= 3;
      return band >= 4; // polar circles, prime meridian
    };
    const [w, s, e, n] = llBounds;
    for (const ln of arr(shapes && shapes.lines)) {
      if (!ln || !wantLine(ln.id)) continue;
      let pts;
      if (isFinite(ln.lat)) pts = [[-180, ln.lat], [180, ln.lat]];
      else if (isFinite(ln.lon)) pts = [[ln.lon, -90], [ln.lon, 90]];
      else continue;
      G.lines.appendChild(gmSvg("path", { class: `gm-wline gm-wline-${ln.id}`, d: polyD(pts, P), "vector-effect": "non-scaling-stroke" }));
      const name = ln.id === "equator" && band === 1 ? "The warm middle line" : ln.name;
      const at = isFinite(ln.lat) ? [Math.max(w, -180) + (e - w) * 0.02, ln.lat] : [ln.lon, Math.min(n, 90) - (n - s) * 0.08];
      label(G.lineLabels, at, name, "gm-wline-label", 10, isFinite(ln.lat) ? "start" : "middle", isFinite(ln.lat) ? 0 : 0, isFinite(ln.lat) ? -7 : 0);
    }
    if (kind === "world" && band >= 2) {
      label(G.lineLabels, [0, 86], "North Pole", "gm-pole-label", 10);
      label(G.lineLabels, [0, -87], "South Pole", "gm-pole-label", 10);
    }
    if (kind === "world" && band >= 3) {
      label(G.lineLabels, [178, 6], "Northern Hemisphere ↑", "gm-hemi-label", 10, "end");
      label(G.lineLabels, [178, -6], "Southern Hemisphere ↓", "gm-hemi-label", 10, "end");
    }
    for (let lon = -150; lon <= 150; lon += 30) G.grid.appendChild(gmSvg("path", { class: "gm-grid", d: polyD([[lon, -90], [lon, 90]], P), "vector-effect": "non-scaling-stroke" }));
    for (let lat = -60; lat <= 60; lat += 30) if (lat !== 0) G.grid.appendChild(gmSvg("path", { class: "gm-grid", d: polyD([[-180, lat], [180, lat]], P), "vector-effect": "non-scaling-stroke" }));
    // The open country, drawn in world units, so the locator can light it.
    const cm = country && country.map;
    if (cm) {
      const rings = [...arr(cm.outline), ...arr(cm.islands).map((i) => i && i.poly)];
      const d = rings.map((r) => polyD(arr(r), P)).filter(Boolean).map((x) => x + "Z").join("");
      if (d) {
        const node = gmSvg("path", { class: "gm-ctry", d, "vector-effect": "non-scaling-stroke", "data-kind": "country", "data-id": country.iso2 || "" });
        G.land.appendChild(node);
      }
    }
  }

  function applyLayers() {
    for (const [layer, groups] of Object.entries(LAYER_GROUPS)) {
      for (const gname of groups) {
        const g = G[gname];
        if (!g || g.getAttribute("data-always") === "1") continue;
        g.style.display = layers[layer] ? "" : "none";
      }
    }
  }
  applyLayers();

  // ---------- view ----------
  function svgRect() {
    const r = svg.getBoundingClientRect();
    // The area the viewBox is drawn in: "meet" letterboxes it when CSS (max-height) squeezes the box, so work out
    // the drawn part instead of trusting the element's own box (else taps land in the wrong place).
    if (r.width > 0 && r.height > 0) {
      const s = Math.min(r.width / base.w, r.height / base.h);
      const w = base.w * s, h = base.h * s;
      return { left: r.left + (r.width - w) / 2, top: r.top + (r.height - h) / 2, width: w, height: h };
    }
    const w = el.clientWidth || 360;
    return { left: 0, top: 0, width: w, height: w * base.h / base.w };
  }
  function ppu() { return svgRect().width / vb.w; }
  const viewFns = [];
  function relayout() {
    const s = 1 / ppu();
    for (const r of scalables) r.g.setAttribute("transform", `translate(${r.x} ${r.y}) scale(${s})`);
    for (const m of markers.values()) m.g.setAttribute("transform", `translate(${m.x} ${m.y}) scale(${s})`);
    const z = base.w / vb.w;
    if (zin) zin.disabled = z >= MAX_ZOOM - 1e-6;
    if (zout) zout.disabled = z <= 1 + 1e-6;
    if (zall) zall.disabled = z <= 1 + 1e-6;
    wrap.setAttribute("data-zoom", z.toFixed(2));
    // At 1x the map cannot pan, so let an up-and-down swipe scroll the page; zoomed in, every drag pans the map.
    if (interactive) svg.style.touchAction = z <= 1 + 1e-6 ? "pan-y" : "none";
    for (const f of viewFns) { try { f(); } catch { /* keep going */ } }
  }
  function clampVB(v) {
    const w = Math.max(base.w / MAX_ZOOM, Math.min(base.w, v.w));
    const h = w * base.h / base.w;
    const x = Math.max(base.x, Math.min(base.x + base.w - w, v.x));
    const y = Math.max(base.y, Math.min(base.y + base.h - h, v.y));
    return { x, y, w, h };
  }
  function setVB(v) {
    vb = clampVB(v);
    svg.setAttribute("viewBox", `${vb.x} ${vb.y} ${vb.w} ${vb.h}`);
    relayout();
  }
  let anim = 0;
  function animateTo(target, ms) {
    cancelAnimationFrame(anim);
    const to = clampVB(target);
    if (!ms || motionReduced(ctx)) { setVB(to); return Promise.resolve(); }
    const from = { ...vb }, t0 = performance.now();
    return new Promise((resolve) => {
      const step = (t) => {
        if (destroyed) return resolve();
        const k = Math.min(1, (t - t0) / ms), e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
        setVB({ x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e, w: from.w + (to.w - from.w) * e, h: from.h + (to.h - from.h) * e });
        if (k < 1) anim = requestAnimationFrame(step); else resolve();
      };
      anim = requestAnimationFrame(step);
    });
  }
  function zoomBy(f, aroundU, aroundV) {
    const u = aroundU != null ? aroundU : vb.x + vb.w / 2;
    const v = aroundV != null ? aroundV : vb.y + vb.h / 2;
    const w = Math.max(base.w / MAX_ZOOM, Math.min(base.w, vb.w / f));
    const h = w * base.h / base.w;
    const fx = (u - vb.x) / vb.w, fy = (v - vb.y) / vb.h;
    setVB({ x: u - fx * w, y: v - fy * h, w, h });
  }
  function clientToUV(cx, cy) {
    const r = svgRect();
    return [vb.x + (cx - r.left) / r.width * vb.w, vb.y + (cy - r.top) / r.height * vb.h];
  }
  function toScreen(ll) {
    if (!isPt(ll)) return [NaN, NaN];
    const [x, y] = P.to(ll);
    const r = svgRect();
    return [(x - vb.x) / vb.w * r.width, (y - vb.y) / vb.h * r.height];
  }

  // Zoom buttons (+, -, whole map).
  let zin = null, zout = null, zall = null;
  if (interactive) {
    const whole = kind === "country" ? "Whole country" : kind === "continent" ? "Whole continent" : "Whole world";
    zin = gmEl("button", { type: "button", class: "gm-zbtn", "aria-label": "Zoom in", onclick: () => zoomBy(1.6) }, "+");
    zout = gmEl("button", { type: "button", class: "gm-zbtn", "aria-label": "Zoom out", onclick: () => zoomBy(1 / 1.6) }, "−");
    zall = gmEl("button", { type: "button", class: "gm-zbtn gm-zall", onclick: () => animateTo(base, 350) }, whole);
    wrap.appendChild(gmEl("div", { class: "gm-zoom", role: "group", "aria-label": "Zoom" }, zin, zout, zall));
  }

  // ---------- hit testing ----------
  function visiblePlaces() { return layers.places && cmap ? arr(cmap.places).filter((p) => p && placePt(p) && shows(p)) : []; }
  function visibleLines() { return layers.lines && cmap ? arr(cmap.lines).filter((l) => l && shows(l) && arr(l.points).filter(isPt).length >= 2) : []; }
  function reachPx() { return Math.max(24, 0.06 * svgRect().width); }

  function hit(clientX, clientY) {
    const r = svgRect();
    const [u, v] = clientToUV(clientX, clientY);
    const lonlat = P.from([u, v]);
    const out = { lonlat, region: null, place: null, line: null, continent: null, sea: null, neighbour: null, habitat: null };
    const sx = clientX - r.left, sy = clientY - r.top;
    const reach = reachPx();
    if (kind === "country" && cmap) {
      let best = null, bd = Infinity;
      for (const p of visiblePlaces()) {
        const [px, py] = toScreen(placePt(p));
        const d = Math.hypot(px - sx, py - sy);
        if (d < bd) { bd = d; best = p; }
      }
      if (best && bd <= reach) out.place = best;
      let bl = null, bld = Infinity;
      for (const l of visibleLines()) {
        const pts = arr(l.points).filter(isPt).map(toScreen);
        for (let i = 1; i < pts.length; i++) {
          const d = distToSeg(sx, sy, pts[i - 1][0], pts[i - 1][1], pts[i][0], pts[i][1]);
          if (d < bld) { bld = d; bl = l; }
        }
      }
      if (bl && bld <= LINE_REACH) out.line = bl;
      let inside = false;
      try { inside = inOutline(lonlat, country); } catch { inside = false; }
      if (inside) { try { out.region = nearestRegion(country, lonlat) || null; } catch { out.region = null; } }
      if (!out.region) {
        // A soft circle (region with no poly) can sit off the coarse outline (Guna Yala's label is on its islands):
        // a tap inside the drawn circle still opens it.
        const softPx = Math.max(base.w, base.h) * 0.045 * (r.width / vb.w);
        let br = null, brd = Infinity;
        for (const rg of arr(cmap.regions)) {
          if (!rg || !isPt(rg.labelAt) || (Array.isArray(rg.poly) && rg.poly.length >= 3) || !shows(rg)) continue;
          const [px, py] = toScreen(rg.labelAt); const d = Math.hypot(px - sx, py - sy);
          if (d < brd) { brd = d; br = rg; }
        }
        if (br && brd <= softPx) out.region = br;
      }
      if (!inside) {
        const near = (list, at) => {
          let b = null, d0 = Infinity;
          for (const it of list) { const ll = at(it); if (!isPt(ll)) continue; const [px, py] = toScreen(ll); const d = Math.hypot(px - sx, py - sy); if (d < d0) { d0 = d; b = it; } }
          return d0 <= reach * 2 ? b : null;
        };
        if (layers.seas) out.sea = near(arr(cmap.seas).filter((s) => s && shows(s)), (s) => s.labelAt);
        if (layers.neighbours) out.neighbour = near(arr(cmap.neighbours).filter(Boolean), (n) => n.labelAt);
      }
      if (layers.habitats) {
        let bh = null, bhd = Infinity;
        for (const hb of arr(cmap.habitats)) { if (!hb || !isPt(hb.at)) continue; const [px, py] = toScreen(hb.at); const d = Math.hypot(px - sx, py - sy); if (d < bhd) { bhd = d; bh = hb; } }
        if (bh && bhd <= reach) out.habitat = bh;
      }
    } else {
      for (const cs of arr(shapes && shapes.continents)) {
        if (!cs) continue;
        let inPoly = false;
        for (const poly of arr(cs.polys)) { try { if (pointInPoly(lonlat, arr(poly))) { inPoly = true; break; } } catch { /* skip */ } }
        if (inPoly) {
          const wc = arr(world && world.continents).find((c) => c && c.id === cs.id);
          out.continent = wc || { id: cs.id, name: cs.id };
          break;
        }
      }
      if (!out.continent && world) {
        let b = null, d0 = Infinity;
        for (const o of arr(world.oceans)) { if (!o || !isPt(o.labelAt)) continue; const [px, py] = toScreen(o.labelAt); const d = Math.hypot(px - sx, py - sy); if (d < d0) { d0 = d; b = o; } }
        if (b && d0 <= reach * 2.5) out.sea = b;
      }
    }
    return out;
  }

  function emit(h) { for (const f of tapFns.slice()) { try { f(h); } catch (e) { console.warn("geo map tap:", e); } } }

  // ---------- pointer, wheel and keyboard ----------
  if (interactive) {
    const pts = new Map();
    let pinch = null, moved = false, downAt = 0, panFrom = null;
    const onDown = (e) => {
      if (e.button != null && e.button > 0) return;
      try { svg.setPointerCapture(e.pointerId); } catch { /* old browsers */ }
      pts.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (pts.size === 1) { moved = false; downAt = performance.now(); panFrom = { x: e.clientX, y: e.clientY, vb: { ...vb } }; }
      if (pts.size === 2) {
        const [a, b] = [...pts.values()];
        pinch = { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, vb: { ...vb }, mid: clientToUV((a.x + b.x) / 2, (a.y + b.y) / 2) };
        moved = true;
      }
    };
    const onMove = (e) => {
      if (!pts.has(e.pointerId)) return;
      pts.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (pts.size === 2 && pinch) {
        const [a, b] = [...pts.values()];
        const d = Math.hypot(a.x - b.x, a.y - b.y) || 1;
        const w = Math.max(base.w / MAX_ZOOM, Math.min(base.w, pinch.vb.w * pinch.d / d));
        const h = w * base.h / base.w;
        const fx = (pinch.mid[0] - pinch.vb.x) / pinch.vb.w, fy = (pinch.mid[1] - pinch.vb.y) / pinch.vb.h;
        setVB({ x: pinch.mid[0] - fx * w, y: pinch.mid[1] - fy * h, w, h });
        e.preventDefault();
        return;
      }
      if (pts.size === 1 && panFrom) {
        const dx = e.clientX - panFrom.x, dy = e.clientY - panFrom.y;
        if (!moved && Math.hypot(dx, dy) > TAP_SLOP) moved = true;
        if (moved) {
          const r = svgRect();
          setVB({ x: panFrom.vb.x - dx / r.width * panFrom.vb.w, y: panFrom.vb.y - dy / r.height * panFrom.vb.h, w: panFrom.vb.w, h: panFrom.vb.h });
          e.preventDefault();
        }
      }
    };
    const onUp = (e) => {
      if (!pts.has(e.pointerId)) return;
      const wasSingle = pts.size === 1;
      pts.delete(e.pointerId);
      if (pts.size < 2) pinch = null;
      if (pts.size === 1) { const [p] = [...pts.values()]; panFrom = { x: p.x, y: p.y, vb: { ...vb } }; }
      if (wasSingle && !moved && e.type === "pointerup" && performance.now() - downAt < 900) {
        const h = hit(e.clientX, e.clientY);
        h.keyboard = false;
        emit(h);
      }
      if (!pts.size) panFrom = null;
    };
    svg.addEventListener("pointerdown", onDown);
    svg.addEventListener("pointermove", onMove);
    svg.addEventListener("pointerup", onUp);
    svg.addEventListener("pointercancel", onUp);
    svg.addEventListener("wheel", (e) => {
      if (!e.ctrlKey) return;            // a plain wheel scrolls the page
      e.preventDefault();
      const [u, v] = clientToUV(e.clientX, e.clientY);
      zoomBy(e.deltaY < 0 ? 1.15 : 1 / 1.15, u, v);
    }, { passive: false });
    svg.addEventListener("keydown", (e) => {
      if (e.target !== svg) return;
      const step = 0.12;
      let used = true;
      if (e.key === "+" || e.key === "=") zoomBy(1.4);
      else if (e.key === "-" || e.key === "_") zoomBy(1 / 1.4);
      else if (e.key === "0" || e.key === "Home") animateTo(base, 0);
      else if (e.key === "ArrowLeft") setVB({ ...vb, x: vb.x - vb.w * step });
      else if (e.key === "ArrowRight") setVB({ ...vb, x: vb.x + vb.w * step });
      else if (e.key === "ArrowUp") setVB({ ...vb, y: vb.y - vb.h * step });
      else if (e.key === "ArrowDown") setVB({ ...vb, y: vb.y + vb.h * step });
      else used = false;
      if (used) e.preventDefault();
    });
  }

  let ro = null;
  if (typeof ResizeObserver === "function") { ro = new ResizeObserver(() => relayout()); ro.observe(svg); }
  relayout();
  requestAnimationFrame(() => { if (!destroyed) relayout(); });

  // "You are here" on world and continent maps (added at the end): drawn only, never sent anywhere.
  const home = ctx && ctx.home;

  // ---------- markers and paths ----------
  function addMarker({ id, lon, lat, label: text, pic: spec, kind: mk } = {}) {
    if (id == null || !isFinite(lon) || !isFinite(lat)) return null;
    removeMarker(id);
    const [x, y] = P.to([Number(lon), Number(lat)]);
    const g = gmSvg("g", { class: `gm-marker gm-mk-${mk || "dot"}`, "data-kind": "marker", "data-id": String(id) });
    const inner = gmSvg("g", { class: "gm-mk-inner" });
    if (spec) {
      const fo = gmSvg("foreignObject", { x: -20, y: -36, width: 40, height: 40, class: "gm-mk-pic" });
      let picEl = null;
      try { picEl = pic(spec, 40); } catch { picEl = null; }
      if (picEl) fo.appendChild(picEl);
      inner.appendChild(gmSvg("ellipse", { class: "gm-mk-shadow", cx: 0, cy: 3, rx: 10, ry: 3 }));
      inner.appendChild(fo);
    } else {
      inner.appendChild(gmSvg("circle", { class: "gm-mk-dot", r: 7 }));
    }
    if (text) inner.appendChild(gmSvg("text", { class: "gm-label gm-mk-label", x: 0, y: spec ? 16 : 20, "text-anchor": "middle", "font-size": fontBase }, text));
    g.appendChild(inner);
    if (text) { g.setAttribute("role", "img"); g.setAttribute("aria-label", text); } else g.setAttribute("aria-hidden", "true");
    G.markers.appendChild(g);
    const m = { g, inner, x, y, raf: 0 };
    markers.set(String(id), m);
    g.setAttribute("transform", `translate(${x} ${y}) scale(${1 / ppu()})`);
    return g;
  }
  function removeMarker(id) {
    const m = markers.get(String(id));
    if (!m) return;
    cancelAnimationFrame(m.raf);
    m.g.remove();
    markers.delete(String(id));
  }
  function moveMarker(id, ll, { ms = 700, hop = false } = {}) {
    const m = markers.get(String(id));
    if (!m || !isPt(ll)) return Promise.resolve();
    const [tx, ty] = P.to(ll);
    cancelAnimationFrame(m.raf);
    if (!ms || motionReduced(ctx)) { m.x = tx; m.y = ty; relayout(); return Promise.resolve(); }
    const fx = m.x, fy = m.y, t0 = performance.now();
    if (hop) m.inner.classList.add("gm-hopping");
    return new Promise((resolve) => {
      const step = (t) => {
        if (destroyed) return resolve();
        const k = Math.min(1, (t - t0) / ms), e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
        m.x = fx + (tx - fx) * e; m.y = fy + (ty - fy) * e;
        m.g.setAttribute("transform", `translate(${m.x} ${m.y}) scale(${1 / ppu()})`);
        if (k < 1) m.raf = requestAnimationFrame(step);
        else { m.inner.classList.remove("gm-hopping"); resolve(); }
      };
      m.raf = requestAnimationFrame(step);
    });
  }
  const paths = new Map();
  function addPath(id, points, { dashed = false } = {}) {
    removePath(id);
    const d = polyD(arr(points), P);
    if (!d) return null;
    const p = gmSvg("path", { class: `gm-path${dashed ? " gm-dashed" : ""}`, d, "vector-effect": "non-scaling-stroke", "data-kind": "path", "data-id": String(id) });
    G.paths.appendChild(p);
    paths.set(String(id), p);
    return p;
  }
  function removePath(id) { const p = paths.get(String(id)); if (p) { p.remove(); paths.delete(String(id)); } }

  function zoomTo(b, { ms = 400 } = {}) {
    if (!Array.isArray(b) || b.length !== 4) return Promise.resolve();
    const a = P.to([b[0], b[3]]), c = P.to([b[2], b[1]]);
    let x = Math.min(a[0], c[0]), y = Math.min(a[1], c[1]), w = Math.abs(c[0] - a[0]), h = Math.abs(c[1] - a[1]);
    const asp = base.w / base.h;
    if (w / Math.max(h, 1e-9) > asp) { const nh = w / asp; y -= (nh - h) / 2; h = nh; } else { const nw = h * asp; x -= (nw - w) / 2; w = nw; }
    if (w < base.w / MAX_ZOOM) { const cx = x + w / 2, cy = y + h / 2; w = base.w / MAX_ZOOM; h = w / asp; x = cx - w / 2; y = cy - h / 2; }
    return animateTo({ x, y, w, h }, ms);
  }

  function highlight(kindName, id) {
    for (const n of svg.querySelectorAll(`[data-kind="${kindName}"].gm-lit`)) n.classList.remove("gm-lit");
    if (id == null) return null;
    const esc = String(id).replace(/"/g, '\\"');
    const node = svg.querySelector(`[data-kind="${kindName}"][data-id="${esc}"]`);
    if (node) node.classList.add("gm-lit");
    return node;
  }

  function setLayers(next) {
    Object.assign(layers, next || {});
    applyLayers();
  }

  const api = {
    el: wrap,
    svg,
    get layers() { return { ...layers }; },
    setLayers, highlight, addMarker, removeMarker, moveMarker, addPath, removePath, zoomTo,
    reset: () => animateTo(base, 0),
    hit, toScreen,
    onTap(fn) { if (typeof fn === "function") tapFns.push(fn); return () => { const i = tapFns.indexOf(fn); if (i >= 0) tapFns.splice(i, 1); }; },
    onView(fn) { if (typeof fn === "function") viewFns.push(fn); return () => { const i = viewFns.indexOf(fn); if (i >= 0) viewFns.splice(i, 1); }; },
    // Pixels per degree of longitude at the map's middle latitude, and km per pixel there (used by the scale bar).
    kmPerPx() {
      const r = svgRect();
      const midU = vb.x + vb.w / 2, midV = vb.y + vb.h / 2;
      const a = P.from([midU, midV]), b = P.from([midU + vb.w / r.width * 100, midV]);
      return haversineKm(a, b) / 100;
    },
    find(kindName, id) {
      const esc = String(id).replace(/"/g, '\\"');
      return svg.querySelector(`[data-kind="${kindName}"][data-id="${esc}"]`);
    },
    destroy() {
      destroyed = true;
      cancelAnimationFrame(anim);
      for (const m of markers.values()) cancelAnimationFrame(m.raf);
      for (const t of timers) clearTimeout(t);
      for (const c of cleanups) { try { c(); } catch { /* ignore */ } }
      if (ro) ro.disconnect();
      tapFns.length = 0;
      wrap.remove();
    },
  };

  if (kind !== "country" && home && isFinite(home.lon) && isFinite(home.lat) && opts.home !== false) {
    addMarker({ id: "home", lon: Number(home.lon), lat: Number(home.lat), label: "You are here", kind: "home" });
  }
  return api;
}

// ---------- the two-step "Where is it?" picture ----------
export function locator(el, ctx, { lon, lat, zoom } = {}) {
  const world = ctx && ctx.world;
  const country = ctx && ctx.country;
  const cont = arr(world && world.continents).find((c) => c && c.id === zoom);
  const contName = (cont && cont.name) || "";
  const box = gmEl("div", { class: "gm-locator" });
  el.appendChild(box);
  const maps = [];
  const fig = (cap) => {
    const f = gmEl("figure", { class: "gm-loc-step" });
    const holder = gmEl("div", { class: "gm-loc-map" });
    f.appendChild(holder);
    f.appendChild(gmEl("figcaption", { class: "gm-loc-cap" }, cap));
    box.appendChild(f);
    return holder;
  };
  const hasShapes = !!(ctx && ctx.shapes && arr(ctx.shapes.continents).length);
  if (hasShapes) {
    const m1 = createMap(fig(contName ? `The world: ${contName} is lit.` : "The world"), {
      kind: "world", ctx, interactive: false, home: false, label: contName ? `The world, with ${contName} lit` : "The world",
    });
    if (zoom) m1.highlight("continent", zoom);
    if (country) m1.highlight("country", country.iso2);
    maps.push(m1);
    box.appendChild(gmEl("div", { class: "gm-loc-arrow", "aria-hidden": "true" }, "→"));
    if (zoom) {
      const cname = (country && country.name) || "";
      const m2 = createMap(fig(cname && contName ? `${contName}: ${cname} is lit.` : contName), {
        kind: "continent", continent: zoom, ctx, country, interactive: false, home: false,
        label: cname && contName ? `${contName}, with ${cname} lit` : contName,
      });
      if (country) m2.highlight("country", country.iso2);
      if (isFinite(lon) && isFinite(lat)) m2.addMarker({ id: "here", lon: Number(lon), lat: Number(lat), kind: "pin" });
      maps.push(m2);
    }
  } else if (country) {
    // No world shapes: the country's own outline is still a picture.
    const m = createMap(fig(country.name || ""), { kind: "country", ctx, country, interactive: false, layers: { regions: false, places: false, lines: false, areas: false, seas: false, neighbours: true } });
    maps.push(m);
  }
  return () => { for (const m of maps) m.destroy(); box.remove(); };
}

// ---------- the outline as one path, scaled to fit a box (for compare.js and stamps) ----------
export function outlinePath(country, width, height) {
  const cm = country && country.map;
  if (!cm) return "";
  const rings = [...arr(cm.outline), ...arr(cm.islands).map((i) => i && i.poly)].map((r) => arr(r).filter(isPt)).filter((r) => r.length >= 3);
  if (!rings.length) return "";
  const b = lonLatBoundsOfPolys(rings);
  const pad = Math.min(12, Math.max(1, Math.min(width, height) * 0.05));
  const F = fit(b, cm.projection || { lon0: 0, lat0: 0, k: 1 }, width, height, pad);
  return rings.map((r) => r.map((p, i) => { const [x, y] = F.toScreen(p); return (i ? "L" : "M") + x.toFixed(1) + " " + y.toFixed(1); }).join("") + "Z").join("");
}

// ---------- a compass rose drawn in code ----------
export function compassRose(size, points = 8) {
  const s = gmSvg("svg", { class: `gm-rose gm-rose-${points === 4 ? 4 : 8}`, viewBox: "-50 -50 100 100", width: size, height: size, role: "img", "aria-label": "Compass rose. North is up." });
  s.appendChild(gmSvg("circle", { class: "gm-rose-ring", r: 46 }));
  const spike = (deg, long, cls) => {
    const a = (deg - 90) * Math.PI / 180, L = long ? 31 : 21, W = long ? 7 : 5;
    const tip = [L * Math.cos(a), L * Math.sin(a)];
    const l = [W * Math.cos(a - Math.PI / 2), W * Math.sin(a - Math.PI / 2)];
    const r = [W * Math.cos(a + Math.PI / 2), W * Math.sin(a + Math.PI / 2)];
    s.appendChild(gmSvg("polygon", { class: `gm-rose-spike ${cls}`, points: `${tip[0].toFixed(2)},${tip[1].toFixed(2)} ${l[0].toFixed(2)},${l[1].toFixed(2)} 0,0` }));
    s.appendChild(gmSvg("polygon", { class: `gm-rose-spike ${cls} gm-rose-dark`, points: `${tip[0].toFixed(2)},${tip[1].toFixed(2)} ${r[0].toFixed(2)},${r[1].toFixed(2)} 0,0` }));
  };
  if (points !== 4) for (const d of [45, 135, 225, 315]) spike(d, false, "gm-rose-minor");
  for (const d of [0, 90, 180, 270]) spike(d, true, d === 0 ? "gm-rose-north" : "gm-rose-major");
  const letter = (t, x, y) => s.appendChild(gmSvg("text", { class: "gm-rose-letter", x, y, "text-anchor": "middle", "dominant-baseline": "central", "aria-hidden": "true" }, t));
  letter("N", 0, -40); letter("E", 41, 0); letter("S", 0, 41); letter("W", -41, 0);
  s.appendChild(gmSvg("circle", { class: "gm-rose-hub", r: 3 }));
  return s;
}
