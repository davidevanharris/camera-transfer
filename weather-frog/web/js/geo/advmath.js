// Geography Animals, "Going further" (docs/geography-advanced-spec.md 6.2): the arithmetic for the advanced tools.
// Pure functions: no DOM, and only geomath.js (itself pure) is imported, so node can test this file. Points are
// [lon, lat] in degrees. Everything is worked out on the device; nothing is sent anywhere.
import { EARTH_KM, haversineKm, makeProjection } from "./geomath.js";

export const ADV_BANDS = [5, 6, 7];
const RAD = Math.PI / 180;
const isNum = (v) => typeof v === "number" && isFinite(v);
const isPt = (p) => Array.isArray(p) && p.length >= 2 && isNum(+p[0]) && isNum(+p[1]);
const pts = (list) => (Array.isArray(list) ? list.filter(isPt).map((p) => [+p[0], +p[1]]) : []);

// A band-text object {b5, b6?, b7?} (or a plain string) -> the band's own text, else the nearest lower one, else b5.
export function advText(text, band) {
  if (typeof text === "string") return text;
  if (!text || typeof text !== "object") return "";
  const b = ADV_BANDS.includes(band) ? band : band > 7 ? 7 : 5;
  for (let i = b; i >= 5; i--) { const t = text["b" + i]; if (typeof t === "string" && t.trim()) return t; }
  return "";
}

export function advShows(item, band) {
  if (!item || typeof item !== "object") return false;
  const b = isNum(band) ? band : 5;
  return (item.minBand || 5) <= b && b <= (item.maxBand || 7);
}

// Area of a ring on the sphere (radius 6371 km): |sum (lon2 - lon1)(2 + sin lat1 + sin lat2)| * R^2 / 2, radians.
export function polyAreaKm2(points) {
  const p = pts(points);
  if (p.length < 3) return 0;
  let s = 0;
  for (let i = 0; i < p.length; i++) {
    const a = p[i], b = p[(i + 1) % p.length];
    let dLon = (b[0] - a[0]);
    if (dLon > 180) dLon -= 360; else if (dLon < -180) dLon += 360;
    s += dLon * RAD * (2 + Math.sin(a[1] * RAD) + Math.sin(b[1] * RAD));
  }
  return Math.abs(s) * EARTH_KM * EARTH_KM / 2;
}

export function pathKm(points) {
  const p = pts(points);
  let km = 0;
  for (let i = 1; i < p.length; i++) km += haversineKm(p[i - 1], p[i]);
  return km;
}

export function perimeterKm(points, closed = true) {
  const p = pts(points);
  if (p.length < 2) return 0;
  return pathKm(p) + (closed && p.length >= 3 ? haversineKm(p[p.length - 1], p[0]) : 0);
}

// The same ring measured flat on the app's projected map (shoelace in projected degrees), as km2.
export function projectedAreaKm2(points, proj) {
  const P = makeProjection(proj);
  const p = pts(points).map((q) => P.to(q));
  if (p.length < 3) return 0;
  let s = 0;
  for (let i = 0; i < p.length; i++) { const a = p[i], b = p[(i + 1) % p.length]; s += a[0] * b[1] - b[0] * a[1]; }
  const kmPerDeg = Math.PI * EARTH_KM / 180;
  return Math.abs(s) / 2 * kmPerDeg * kmPerDeg;
}

// East-west scale of the app's equirectangular map at a latitude, compared with the sphere: cos(lat) / k.
export function scaleFactorEW(lat, proj) {
  const P = makeProjection(proj);
  return Math.cos(+lat * RAD) / P.k;
}

const twelve = (m) => Array.isArray(m) && m.length === 12 && m.every((x) => isNum(x));

export function annualTotal(months) { return twelve(months) ? months.reduce((a, b) => a + b, 0) : null; }

export function wettestDriest(months) {
  if (!twelve(months)) return null;
  let wet = 0, dry = 0;
  months.forEach((x, i) => { if (x > months[wet]) wet = i; if (x < months[dry]) dry = i; });
  return { wet: wet + 1, dry: dry + 1 };
}

// Walsh and Lawler's seasonality index: sum |x - R/12| / R, R the yearly total. null when R <= 0.
export function seasonalityIndex(rainMm) {
  const R = annualTotal(rainMm);
  if (R == null || R <= 0) return null;
  return rainMm.reduce((s, x) => s + Math.abs(x - R / 12), 0) / R;
}

const SI_CLASSES = ["very equable", "equable but with a definite wetter season", "rather seasonal with a short drier season", "seasonal",
  "markedly seasonal with a long drier season", "most rain in 3 months or less", "extreme, almost all rain in 1-2 months"];
const SI_BREAKS = [0.20, 0.40, 0.60, 0.80, 1.00, 1.20];
export function seasonalityClass(si) {
  if (!isNum(si)) return "";
  let i = 0;
  while (i < SI_BREAKS.length && si > SI_BREAKS[i] - 1e-12) i++;
  return SI_CLASSES[i];
}

// n + 1 ascending edges from the finite values: "equal" steps between min and max, or "quantile" (about the same
// number of values in each class).
export function classBreaks(values, n = 5, method = "equal") {
  const v = (Array.isArray(values) ? values : []).filter(isNum).sort((a, b) => a - b);
  const k = Math.max(1, Math.round(+n) || 5);
  if (!v.length) return [];
  const lo = v[0], hi = v[v.length - 1], out = [];
  if (method === "quantile") {
    for (let i = 0; i <= k; i++) {
      const pos = (v.length - 1) * i / k, a = Math.floor(pos), f = pos - a;
      out.push(a + 1 < v.length ? v[a] + (v[a + 1] - v[a]) * f : v[a]);
    }
  } else {
    for (let i = 0; i <= k; i++) out.push(lo + (hi - lo) * i / k);
  }
  out[0] = lo; out[k] = hi;
  return out;
}

export function classOf(value, breaks) {
  if (!isNum(value) || !Array.isArray(breaks) || breaks.length < 2) return -1;
  const n = breaks.length - 1;
  if (value < breaks[0] || value > breaks[n]) return -1;
  for (let i = 0; i < n; i++) if (value <= breaks[i + 1]) return i;
  return n - 1;
}

export function deriveRate(num, den) {
  const out = {};
  if (!num || typeof num !== "object" || !den || typeof den !== "object") return out;
  for (const id of Object.keys(num)) {
    const a = num[id], b = den[id];
    if (isNum(a) && isNum(b) && b > 0) out[id] = a / b;
  }
  return out;
}

// The canal water budget, a teaching model (spec 6.2). p: plain numbers keyed as tools.waterBudget.defaults.
export function waterBudget(p) {
  const g = (k, d = 0) => (p && isNum(+p[k]) && p[k] !== null && p[k] !== "" ? +p[k] : d);
  const inflow = g("basinKm2") * 1e6 * g("basinRainMm") / 1000 * g("runoffFrac");
  const evap = g("lakeKm2") * 1e6 * g("evapMm") / 1000;
  const panamax = g("m3PerPanamax");
  const neo = panamax * g("neoVolumeRatio", 1) * (1 - g("neoSaving"));
  const share = Math.max(0, Math.min(1, g("neoShare")));
  const locks = g("transitsPerDay") * 365 * ((1 - share) * panamax + share * neo);
  const town = g("townM3PerDay") * 365;
  const balance = inflow - evap - locks - town;
  const lakeM2 = g("lakeKm2") * 1e6;
  return {
    inflowKm3: inflow / 1e9, evapKm3: evap / 1e9, locksKm3: locks / 1e9, townKm3: town / 1e9, balanceKm3: balance / 1e9,
    lakeCmPerDay: lakeM2 > 0 ? balance / 365 / lakeM2 * 100 : 0,
  };
}

export function toImperialArea(km2) { return (+km2 || 0) * 0.386102; }
