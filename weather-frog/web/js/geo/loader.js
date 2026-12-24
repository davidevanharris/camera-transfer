// Geography Animals: the data files (docs/geography-animals-spec.md 4 and 5.2). Only the app's own files are asked
// for: data/geo/world.json, world-shapes.json, countries/<iso2>.json and, standing in for a country file that is
// not written yet, country-template.json. Readers never trust a key to be there.

export const GEO_DATA = "data/geo/";
const asked = new Map();   // path -> Promise<doc | null>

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
  // A failed answer (offline, say) is not kept, so the next visit asks again.
  p.then((doc) => { if (doc == null) asked.delete(path); });
  return p;
}

const arr = (v) => (Array.isArray(v) ? v : []);

export function validWorld(doc) {
  return !!doc && typeof doc === "object" && Array.isArray(doc.countries) && doc.countries.length > 0 &&
    Array.isArray(doc.continents) && Array.isArray(doc.oceans);
}

export function validCountry(doc, iso2) {
  if (!doc || typeof doc !== "object" || doc.format !== 1 || typeof doc.iso2 !== "string") return false;
  if (iso2 != null && doc.iso2.toLowerCase() !== String(iso2).toLowerCase()) return false;
  return !!doc.map && typeof doc.map === "object" && Array.isArray(doc.map.outline) && !!doc.parts && typeof doc.parts === "object";
}

const validShapes = (doc) => !!doc && typeof doc === "object" && Array.isArray(doc.continents);

export async function loadWorld() { const d = await getDoc("world.json"); return validWorld(d) ? d : null; }
export async function loadShapes() { const d = await getDoc("world-shapes.json"); return validShapes(d) ? d : null; }

const countries = new Map();
// countries/<iso2>.json; while that file does not exist, the template when its iso2 matches.
export function loadCountry(iso2) {
  const c = String(iso2 || "").trim().toLowerCase();
  if (!/^[a-z]{2}$/.test(c)) return Promise.resolve(null);
  if (countries.has(c)) return countries.get(c);
  const p = (async () => {
    const own = await getDoc(`countries/${c}.json`);
    if (validCountry(own, c)) return own;
    const tpl = await getDoc("country-template.json");
    return validCountry(tpl, c) ? tpl : null;
  })();
  countries.set(c, p);
  p.then((doc) => { if (!doc) countries.delete(c); });
  return p;
}

export function countryByA2(world, a2) {
  const k = String(a2 || "").trim().toUpperCase();
  if (!k || !world) return null;
  return arr(world.countries).find((e) => e && String(e.a2).toUpperCase() === k) || null;
}

export function isCountry(entry) { return !!entry && (entry.status === "un-member" || entry.status === "un-observer"); }

export function isReady(world, a2) {
  const k = String(a2 || "").trim().toLowerCase();
  return !!k && arr(world && world.ready).some((r) => String(r).toLowerCase() === k);
}

const byName = (a, b) => String(a.name || "").localeCompare(String(b.name || ""), "en");

// { subregions: [{ id, name, countries }], territories, others, alsoHere } for one continent. Subregions keep the
// file's order; every list is sorted by name; empty subregions are left out. alsoHere (an extra): countries listed
// under another continent whose "spans" include this one.
export function countriesIn(world, continentId) {
  const out = { subregions: [], territories: [], others: [], alsoHere: [] };
  if (!world) return out;
  const here = arr(world.countries).filter((e) => e && e.continent === continentId);
  const groups = arr(world.subregions).filter((s) => s && s.continent === continentId)
    .map((s) => ({ id: s.id, name: s.name, countries: here.filter((e) => isCountry(e) && e.subregion === s.id).sort(byName) }));
  const known = new Set(groups.map((g) => g.id));
  const loose = here.filter((e) => isCountry(e) && !known.has(e.subregion)).sort(byName);
  if (loose.length) groups.push({ id: "more", name: "More countries", countries: loose });
  out.subregions = groups.filter((g) => g.countries.length);
  out.territories = here.filter((e) => e.status === "territory").sort(byName);
  out.others = here.filter((e) => !isCountry(e) && e.status !== "territory").sort(byName);
  out.alsoHere = arr(world.countries).filter((e) => e && e.continent !== continentId && arr(e.spans).includes(continentId)).sort(byName);
  return out;
}

// The child's own country, worked out on the device from the place already saved in the app (never sent).
// place.cc when it is there; else the last part of place.region ("Oregon, United States" -> "United States").
const ALIASES = { "united states": "US", "usa": "US", "uk": "GB", "great britain": "GB", "england": "GB", "scotland": "GB", "wales": "GB",
  "northern ireland": "GB", "turkey": "TR", "czech republic": "CZ", "russian federation": "RU", "south korea": "KR", "north korea": "KP",
  "vietnam": "VN", "laos": "LA", "ivory coast": "CI", "cape verde": "CV", "swaziland": "SZ", "burma": "MM", "holland": "NL" };
export function homeCountry(world, place) {
  if (!world || !place || typeof place !== "object") return null;
  if (typeof place.cc === "string" && place.cc.trim()) { const e = countryByA2(world, place.cc); if (e) return e; }
  const last = String(place.region || "").split(",").pop().trim().toLowerCase();
  if (!last) return null;
  const all = arr(world.countries);
  return all.find((e) => e && String(e.name).toLowerCase() === last) ||
    (ALIASES[last] ? countryByA2(world, ALIASES[last]) : null) ||
    all.find((e) => e && String(e.name).toLowerCase().startsWith(last + " ")) || null;
}

// Rounded to two significant figures, in words a child can read: 4520000 -> "about 4.5 million",
// 75417 -> "about 75,000", 1417000000 -> "about 1.4 billion", 0.49 -> "about 0.5".
export function aboutNumber(n) {
  const v = Math.abs(+n);
  if (!isFinite(v)) return "";
  if (v === 0) return "0";
  const r = Number(v.toPrecision(2));
  const trim = (x) => String(Number(x.toFixed(1)));
  if (r >= 1e9) return `about ${trim(r / 1e9)} billion`;
  if (r >= 1e6) return `about ${trim(r / 1e6)} million`;
  if (r >= 1000) return `about ${Math.round(r).toLocaleString("en-US")}`;
  if (r >= 10) return `about ${Math.round(r)}`;
  return `about ${trim(r)}`;
}
