// Temperature, wind and air-quality map layers. No free map tiles exist for these, so the app draws them itself:
// an 8 x 6 grid of points over the visible map, one Open-Meteo request for all 48 points, and a smooth colour
// field (bilinear between the points) on a canvas that sits in Leaflet's overlay pane and moves with the map.
import { ENDPOINTS } from "./data.js";
import { num } from "./util.js";

export const COLS = 8, ROWS = 6;
const TTL = 10 * 60e3;
const cache = new Map(); // key -> { t, values }
const pending = new Map(); // key -> promise, so two calls for the same view share one request

// ---------------- Scales (colour stops plus words, so colour is never the only signal) ----------------
// Temperature stops are in °C; labels are shown in the app's units.
export const TEMP_STOPS = [[-20, "#3b2f8f"], [-10, "#2f5fd0"], [0, "#5fb0f0"], [10, "#5cc8a8"], [20, "#f2d24a"], [30, "#f08a2c"], [40, "#c8231f"]];
export const TEMP_TICKS = [[0, "Freezing"], [10, "Cool"], [20, "Warm"], [30, "Hot"], [40, "Very hot"]];
// Wind stops are in km/h; labels in the app's units.
export const WIND_STOPS = [[0, "#d8f0e6"], [12, "#8fd3b0"], [30, "#f2d24a"], [50, "#f08a2c"], [75, "#c92f6e"], [100, "#6a1f8f"]];
export const WIND_TICKS = [[0, "Calm"], [12, "Light breeze"], [30, "Breezy"], [50, "Windy"], [75, "Very windy"]];
// US AQI: the standard colours and category names.
export const AQI_CATS = [
  [50, "#00e400", "Good", "Great air for playing outside."],
  [100, "#ffff00", "Moderate", "The air is okay for most people."],
  [150, "#ff7e00", "Unhealthy for sensitive groups", "Some people may want to take it easy outside."],
  [200, "#ff0000", "Unhealthy", "The air is not clean today. Ask a grown-up before playing outside."],
  [300, "#8f3f97", "Very unhealthy", "The air is not clean today. Ask a grown-up before playing outside."],
  [Infinity, "#7e0023", "Hazardous", "The air is not clean today. Listen to the grown-ups and local officials."],
];
export const aqiCat = (v) => AQI_CATS.find((c) => v <= c[0]) || AQI_CATS[AQI_CATS.length - 1];

const hex = (h) => [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)];
function ramp(stops, v) {
  if (v <= stops[0][0]) return hex(stops[0][1]);
  for (let i = 1; i < stops.length; i++) {
    if (v <= stops[i][0]) {
      const [a, ca] = stops[i - 1], [b, cb] = stops[i], t = (v - a) / (b - a), A = hex(ca), B = hex(cb);
      return [0, 1, 2].map((k) => Math.round(A[k] + (B[k] - A[k]) * t));
    }
  }
  return hex(stops[stops.length - 1][1]);
}
// Values arrive in the app's units; the colour scales are in °C and km/h, so imperial values are converted first.
export function colourFor(kind, v, units = "metric") {
  const imp = units !== "metric";
  if (kind === "temp") return ramp(TEMP_STOPS, imp ? ((v - 32) * 5) / 9 : v);
  if (kind === "wind") return ramp(WIND_STOPS, imp ? v * 1.609 : v);
  // AQI: each category keeps its standard colour (the value between points is still smooth).
  return hex(aqiCat(v)[1]);
}

// ---------------- Grid ----------------
const mercY = (lat) => Math.log(Math.tan(Math.PI / 4 + (lat * Math.PI) / 360));
const unMercY = (y) => ((2 * Math.atan(Math.exp(y)) - Math.PI / 2) * 180) / Math.PI;
const snap = (v, up) => (up ? Math.ceil(v * 10) : Math.floor(v * 10)) / 10;
const wrapLon = (lo) => ((((lo + 180) % 360) + 360) % 360) - 180;

// Rounded-out bounds (0.1°), so panning back to the same view gives the same key and the same request.
export function snapBounds(b) {
  const s = Math.max(-84, snap(b.getSouth(), false)), n = Math.min(84, snap(b.getNorth(), true));
  let w = snap(b.getWest(), false), e = snap(b.getEast(), true);
  if (e - w > 359) { w = -180; e = 180; }
  return { s, n, w, e };
}
export const boundsKey = (b) => [b.s, b.w, b.n, b.e].map((v) => v.toFixed(1)).join(",");

// Rows are evenly spaced on the map (Mercator), columns evenly in longitude. Row 0 is the north edge.
export function gridPoints(b) {
  const yN = mercY(b.n), yS = mercY(b.s), pts = [];
  for (let r = 0; r < ROWS; r++) {
    const lat = unMercY(yN + ((yS - yN) * r) / (ROWS - 1));
    for (let c = 0; c < COLS; c++) pts.push([lat, b.w + ((b.e - b.w) * c) / (COLS - 1)]);
  }
  return pts;
}

function listParams(pts) {
  return `latitude=${pts.map((p) => p[0].toFixed(2)).join(",")}&longitude=${pts.map((p) => wrapLon(p[1]).toFixed(2)).join(",")}`;
}
export function gridURL(kind, pts, units) {
  if (kind === "air") return `${ENDPOINTS.air}?${listParams(pts)}&current=us_aqi&timezone=GMT`;
  const m = units === "metric";
  return `${ENDPOINTS.forecast}?${listParams(pts)}&current=temperature_2m,wind_speed_10m,wind_direction_10m&temperature_unit=${m ? "celsius" : "fahrenheit"}&wind_speed_unit=${m ? "kmh" : "mph"}&timezone=GMT`;
}

// One object per point, in order; a single object is accepted too (then every point gets its value).
export function parseGrid(kind, raw, n) {
  const arr = Array.isArray(raw) ? raw : raw && typeof raw === "object" ? [raw] : [];
  if (!arr.length) throw new Error("empty grid");
  const pick = (o) => {
    const c = (o && o.current) || {};
    return kind === "air" ? { aqi: num(c.us_aqi) } : { temp: num(c.temperature_2m), wind: num(c.wind_speed_10m), dir: num(c.wind_direction_10m) };
  };
  const vals = arr.map(pick);
  const out = [];
  for (let i = 0; i < n; i++) out.push(vals[arr.length === 1 ? 0 : i] || (kind === "air" ? { aqi: null } : { temp: null, wind: null, dir: null }));
  const field = kind === "air" ? "aqi" : "temp";
  if (!out.some((v) => v[field] != null)) throw new Error("no values");
  return out;
}

// Sample values for the design demo: plausible, smooth, and made without any network request.
export function sampleGrid(kind, pts, units) {
  const imp = units !== "metric";
  return pts.map(([lat, lon]) => {
    const w = Math.sin(lat * 0.35) + Math.cos(lon * 0.3);
    if (kind === "air") return { aqi: Math.round(Math.max(5, 45 + 30 * Math.sin(lat * 0.5 + lon * 0.4))) };
    const c = 27 - 0.45 * Math.abs(lat) + 4 * w, k = Math.max(2, 16 + 10 * Math.sin(lon * 0.5 + lat * 0.2));
    return { temp: Math.round((imp ? c * 9 / 5 + 32 : c) * 10) / 10, wind: Math.round(imp ? k / 1.609 : k), dir: Math.round(((240 + 40 * w) % 360 + 360) % 360) };
  });
}

// kind "air" or "wx" (temperature and wind share one request).
export async function fetchGrid(kind, b, { demo = false, units = "metric", getJSON } = {}) {
  const pts = gridPoints(b), key = `${kind}:${kind === "air" ? "" : units}:${demo ? "demo:" : ""}${boundsKey(b)}`;
  const hit = cache.get(key);
  if (hit && Date.now() - hit.t < TTL) return { pts, values: hit.values, cached: true, sample: hit.sample };
  if (demo) { const values = sampleGrid(kind, pts, units); cache.set(key, { t: Date.now(), values, sample: true }); return { pts, values, sample: true }; }
  if (!pending.has(key)) {
    pending.set(key, getJSON(gridURL(kind, pts, units)).then((raw) => {
      const values = parseGrid(kind, raw, pts.length);
      cache.set(key, { t: Date.now(), values });
      return values;
    }).finally(() => pending.delete(key)));
  }
  return { pts, values: await pending.get(key) };
}
export const clearGridCache = () => cache.clear();

// Bilinear value at grid coordinates (gx 0..COLS-1, gy 0..ROWS-1), skipping missing corners.
export function sampleAt(grid, gx, gy) {
  const c0 = Math.max(0, Math.min(COLS - 2, Math.floor(gx))), r0 = Math.max(0, Math.min(ROWS - 2, Math.floor(gy)));
  const tx = Math.max(0, Math.min(1, gx - c0)), ty = Math.max(0, Math.min(1, gy - r0));
  const corners = [[c0, r0, (1 - tx) * (1 - ty)], [c0 + 1, r0, tx * (1 - ty)], [c0, r0 + 1, (1 - tx) * ty], [c0 + 1, r0 + 1, tx * ty]];
  let s = 0, wsum = 0;
  for (const [c, r, w] of corners) { const v = grid[r * COLS + c]; if (v != null && w > 0) { s += v * w; wsum += w; } }
  if (wsum === 0) for (const [c, r] of corners) { const v = grid[r * COLS + c]; if (v != null) return v; }
  return wsum > 0 ? s / wsum : null;
}

// Where a lat/lon falls in grid coordinates for these bounds (null when outside).
export function gridCoords(b, lat, lon) {
  if (lat < b.s || lat > b.n || lon < b.w || lon > b.e) return null;
  return [((lon - b.w) / (b.e - b.w)) * (COLS - 1), ((mercY(b.n) - mercY(lat)) / (mercY(b.n) - mercY(b.s))) * (ROWS - 1)];
}

// Draws the field on `canvas` (already sized to the bounds in CSS pixels): colour, then arrows (wind) and a few numbers.
export function drawField(canvas, kind, values, fmt, units) {
  const cx = canvas.getContext("2d"), W = canvas.width, H = canvas.height;
  cx.clearRect(0, 0, W, H);
  const key = kind === "air" ? "aqi" : kind;
  const grid = values.map((v) => (v ? v[key] : null));
  // Colour on a small canvas, then scaled up with smoothing (cheap, and smooth to the eye).
  const SW = (COLS - 1) * 24 + 1, SH = (ROWS - 1) * 24 + 1, small = document.createElement("canvas");
  small.width = SW; small.height = SH;
  const sx = small.getContext("2d"), img = sx.createImageData(SW, SH);
  for (let y = 0; y < SH; y++) for (let x = 0; x < SW; x++) {
    const v = sampleAt(grid, (x / (SW - 1)) * (COLS - 1), (y / (SH - 1)) * (ROWS - 1)), o = (y * SW + x) * 4;
    if (v == null) continue;
    const c = colourFor(kind, v, units);
    img.data[o] = c[0]; img.data[o + 1] = c[1]; img.data[o + 2] = c[2]; img.data[o + 3] = 255;
  }
  sx.putImageData(img, 0, 0);
  cx.save(); cx.globalAlpha = 0.6; cx.imageSmoothingEnabled = true; cx.drawImage(small, 0, 0, W, H); cx.restore();
  const at = (c, r) => [(c / (COLS - 1)) * W, (r / (ROWS - 1)) * H];
  if (kind === "wind") {
    // Arrows point where the wind is going (the feed gives where it comes from).
    cx.save(); cx.lineCap = "round"; cx.lineJoin = "round";
    values.forEach((v, i) => {
      if (!v || v.dir == null) return;
      const c = i % COLS, r = Math.floor(i / COLS);
      if (c === 0 || c === COLS - 1 || r === 0 || r === ROWS - 1) return; // keep arrows off the very edge
      const [x, y] = at(c, r), a = ((v.dir + 180) * Math.PI) / 180, L = 16;
      const dx = Math.sin(a) * L, dy = -Math.cos(a) * L;
      for (const [col, wdt] of [["rgba(0,0,0,.65)", 5], ["#fff", 2.4]]) {
        cx.strokeStyle = col; cx.lineWidth = wdt; cx.beginPath();
        cx.moveTo(x - dx / 2, y - dy / 2); cx.lineTo(x + dx / 2, y + dy / 2);
        const hx = x + dx / 2, hy = y + dy / 2, ha = 0.55, hl = 7;
        cx.moveTo(hx, hy); cx.lineTo(hx - hl * Math.sin(a - ha), hy + hl * Math.cos(a - ha));
        cx.moveTo(hx, hy); cx.lineTo(hx - hl * Math.sin(a + ha), hy + hl * Math.cos(a + ha));
        cx.stroke();
      }
    });
    cx.restore();
  }
  // A few numbers on the map, so the values can be read without colour.
  cx.save(); cx.font = "700 14px system-ui, sans-serif"; cx.textAlign = "center"; cx.textBaseline = "middle"; cx.lineJoin = "round";
  for (const r of [1, 3]) for (const c of [2, 4, 6]) {
    const v = grid[r * COLS + c];
    if (v == null) continue;
    const [x, y0] = at(c, r), y = kind === "wind" ? y0 + 18 : y0, t = fmt(v);
    cx.lineWidth = 4; cx.strokeStyle = "rgba(0,0,0,.75)"; cx.strokeText(t, x, y);
    cx.fillStyle = "#fff"; cx.fillText(t, x, y);
  }
  cx.restore();
}

// A Leaflet layer holding one canvas over fixed bounds (works like L.ImageOverlay, but with a canvas).
export function makeCanvasLayer(L) {
  return L.Layer.extend({
    initialize(bounds, canvas) { this._bounds = L.latLngBounds(bounds); this._canvas = canvas; },
    onAdd(map) {
      const cv = this._canvas;
      cv.classList.add("leaflet-zoom-animated", "wf-field");
      this.getPane().appendChild(cv);
      this._reset();
    },
    onRemove() { this._canvas.remove(); },
    getEvents() { return { zoom: this._reset, viewreset: this._reset, zoomanim: this._animateZoom }; },
    setBounds(b) { this._bounds = L.latLngBounds(b); if (this._map) this._reset(); return this; },
    _animateZoom(e) {
      const scale = this._map.getZoomScale(e.zoom), offset = this._map._latLngBoundsToNewLayerBounds(this._bounds, e.zoom, e.center).min;
      L.DomUtil.setTransform(this._canvas, offset, scale);
    },
    _reset() {
      const cv = this._canvas, m = this._map;
      const tl = m.latLngToLayerPoint(this._bounds.getNorthWest()), br = m.latLngToLayerPoint(this._bounds.getSouthEast());
      L.DomUtil.setPosition(cv, tl);
      cv.style.width = br.x - tl.x + "px"; cv.style.height = br.y - tl.y + "px";
    },
  });
}
