// Geography Animals: projection and sphere arithmetic (docs/geography-animals-spec.md 4.3 and 5.2).
// Pure functions: no DOM, no imports, so tests can run this file with node. Points are [lon, lat] in degrees,
// east and north positive. Distances and directions are always worked out on the sphere, never read off a map.

export const EARTH_KM = 6371;
const RAD = Math.PI / 180;
const isNum = (v) => typeof v === "number" && isFinite(v);
const isPt = (p) => Array.isArray(p) && p.length >= 2 && isNum(+p[0]) && isNum(+p[1]);

// Equirectangular: x = (lon - lon0) * k, y = -(lat - lat0), k = cos(lat0) when the file does not give it.
// shift360: the file keeps its longitudes in 0..360 (a country across the antimeridian); a point given in -180..0
// is moved into the same range before projecting. from() answers in the file's own range.
export function makeProjection(proj) {
  const p = proj || {};
  const lon0 = isNum(+p.lon0) ? +p.lon0 : 0, lat0 = isNum(+p.lat0) ? +p.lat0 : 0;
  const k = isNum(+p.k) && +p.k > 0 ? +p.k : (Math.cos(lat0 * RAD) || 1);
  const shift = p.shift360 === true;
  return {
    lon0, lat0, k, shift360: shift,
    to(pt) { let lon = +pt[0]; if (shift && lon < 0) lon += 360; return [(lon - lon0) * k, -(+pt[1] - lat0)]; },
    from(xy) { return [+xy[0] / k + lon0, lat0 - +xy[1]]; },
  };
}

// Fits [west, south, east, north] into width x height (pixels) with the same scale on both axes, centred.
export function fit(bounds, proj, width, height, pad = 12) {
  const P = makeProjection(proj);
  const b = Array.isArray(bounds) && bounds.length === 4 ? bounds.map(Number) : [-180, -90, 180, 90];
  const [x0, y0] = P.to([b[0], b[3]]), [x1, y1] = P.to([b[2], b[1]]);
  const spanX = Math.max(1e-9, Math.abs(x1 - x0)), spanY = Math.max(1e-9, Math.abs(y1 - y0));
  const w = Math.max(1, (+width || 1) - 2 * pad), hgt = Math.max(1, (+height || 1) - 2 * pad);
  const scale = Math.min(w / spanX, hgt / spanY);
  const left = Math.min(x0, x1), top = Math.min(y0, y1);
  const dx = pad + (w - spanX * scale) / 2 - left * scale;
  const dy = pad + (hgt - spanY * scale) / 2 - top * scale;
  return {
    scale, dx, dy,
    toScreen(pt) { const [x, y] = P.to(pt); return [x * scale + dx, y * scale + dy]; },
    toLonLat(px) { return P.from([(+px[0] - dx) / scale, (+px[1] - dy) / scale]); },
  };
}

// Even-odd rule. poly is a ring of [lon, lat] (closed or not).
export function pointInPoly(pt, poly) {
  if (!isPt(pt) || !Array.isArray(poly) || poly.length < 3) return false;
  const x = +pt[0], y = +pt[1];
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const a = poly[i], b = poly[j];
    if (!isPt(a) || !isPt(b)) continue;
    const xi = +a[0], yi = +a[1], xj = +b[0], yj = +b[1];
    if ((yi > y) !== (yj > y) && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

const mapOf = (country) => (country && country.map && typeof country.map === "object" ? country.map : {});
const list = (v) => (Array.isArray(v) ? v : []);
const shown = (item, band) => !band || ((item.minBand || 1) <= band && band <= (item.maxBand || 4));

// Inside any mainland ring of map.outline or any island.
export function inOutline(pt, country) {
  const m = mapOf(country);
  if (list(m.outline).some((ring) => pointInPoly(pt, ring))) return true;
  return list(m.islands).some((isl) => isl && pointInPoly(pt, isl.poly));
}

// The region whose poly holds pt; when none does (regions with poly: null), the region with the nearest labelAt.
export function nearestRegion(country, pt) {
  if (!isPt(pt)) return null;
  const regions = list(mapOf(country).regions).filter((r) => r && typeof r === "object");
  const holder = regions.find((r) => Array.isArray(r.poly) && pointInPoly(pt, r.poly));
  if (holder) return holder;
  let best = null, bestKm = Infinity;
  for (const r of regions) {
    if (!isPt(r.labelAt)) continue;
    const km = haversineKm(pt, r.labelAt);
    if (km < bestKm) { bestKm = km; best = r; }
  }
  return best;
}

// The nearest place shown at this band (all places when band is not given): { place, km } or null.
export function nearestPlace(country, pt, band) {
  if (!isPt(pt)) return null;
  let best = null;
  for (const p of list(mapOf(country).places)) {
    if (!p || !isNum(+p.lon) || !isNum(+p.lat) || !shown(p, band)) continue;
    const km = haversineKm(pt, [+p.lon, +p.lat]);
    if (!best || km < best.km) best = { place: p, km };
  }
  return best;
}

export function haversineKm(a, b) {
  if (!isPt(a) || !isPt(b)) return NaN;
  const la1 = +a[1] * RAD, la2 = +b[1] * RAD, dLa = la2 - la1, dLo = (+b[0] - +a[0]) * RAD;
  const s = Math.sin(dLa / 2) ** 2 + Math.cos(la1) * Math.cos(la2) * Math.sin(dLo / 2) ** 2;
  return 2 * EARTH_KM * Math.asin(Math.min(1, Math.sqrt(s)));
}

// Initial great-circle bearing from a to b: 0 = north, 90 = east, in 0..360.
export function bearingDeg(a, b) {
  if (!isPt(a) || !isPt(b)) return NaN;
  const la1 = +a[1] * RAD, la2 = +b[1] * RAD, dLo = (+b[0] - +a[0]) * RAD;
  const y = Math.sin(dLo) * Math.cos(la2);
  const x = Math.cos(la1) * Math.sin(la2) - Math.sin(la1) * Math.cos(la2) * Math.cos(dLo);
  return ((Math.atan2(y, x) / RAD) % 360 + 360) % 360;
}

const norm = (deg) => ((+deg % 360) + 360) % 360;
export function compass4(deg) { return ["N", "E", "S", "W"][Math.round(norm(deg) / 90) % 4]; }
export function compass8(deg) { return ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Math.round(norm(deg) / 45) % 8]; }
export const COMPASS_WORDS = { N: "north", NE: "north-east", E: "east", SE: "south-east", S: "south", SW: "south-west", W: "west", NW: "north-west" };

// [west, south, east, north] of any nesting of [lon, lat] points. grow: a fraction of the width (and height) added
// on each side, so grow = 0.1 makes the box 20% wider and 20% taller.
export function boundsOf(points, grow = 0) {
  let w = Infinity, s = Infinity, e = -Infinity, n = -Infinity;
  const walk = (v) => {
    if (isPt(v) && !Array.isArray(v[0])) { const lo = +v[0], la = +v[1]; if (lo < w) w = lo; if (lo > e) e = lo; if (la < s) s = la; if (la > n) n = la; return; }
    if (Array.isArray(v)) v.forEach(walk);
  };
  walk(points);
  if (!isFinite(w)) return null;
  const gx = (e - w) * (+grow || 0), gy = (n - s) * (+grow || 0);
  return [w - gx, s - gy, e + gx, n + gy];
}

// The point a fraction t (0..1) of the way along a line of points, by length (in degrees, which is plenty for
// moving a ship along a short route).
export function alongPath(points, t) {
  const pts = list(points).filter(isPt).map((p) => [+p[0], +p[1]]);
  if (!pts.length) return null;
  if (pts.length === 1) return pts[0].slice();
  const segs = [];
  let total = 0;
  for (let i = 1; i < pts.length; i++) { const d = Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]); segs.push(d); total += d; }
  const tt = Math.max(0, Math.min(1, +t || 0));
  if (total === 0) return pts[0].slice();
  let want = tt * total;
  for (let i = 0; i < segs.length; i++) {
    if (want <= segs[i] || i === segs.length - 1) {
      const f = segs[i] ? Math.min(1, want / segs[i]) : 0, a = pts[i], b = pts[i + 1];
      return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
    }
    want -= segs[i];
  }
  return pts[pts.length - 1].slice();
}

// A distance rounded to 2 significant figures: { n, unit, text: "about 5,200 km" }.
export function roundKm(km, imperial) {
  const v = Math.abs(+km || 0) * (imperial ? 0.621371 : 1);
  const n = v === 0 ? 0 : Number(v.toPrecision(2));
  const unit = imperial ? "miles" : "km";
  const figure = n >= 1000 ? Math.round(n).toLocaleString("en-US") : String(n);
  const word = imperial && n === 1 ? "mile" : unit;
  return { n, unit, text: `about ${figure} ${word}` };
}
