// Geography Animals: finds the parts, activities and shared modules by file (docs/geography-animals-spec.md 5.1, 5.2).
// Other builders' files are only ever reached through here, and a missing or broken file simply resolves to null
// (or is left out of a list), so every screen still works without it.
// Tests may set window.__wfGeoOnly = { parts: [...], acts: [...], libs: [...] }: only those files are asked for
// (a list that is not given means none of that kind).

export const PART_FILES = ["where", "map", "land", "climate", "animals", "people", "landuse", "history", "flag", "words"];
export const ACT_FILES = ["findit", "compass", "compare", "flagpaint", "climategraph", "journey", "habitat"];
export const ACTS_OF = { where: ["compass", "compare"], map: ["findit"], climate: ["climategraph"], animals: ["habitat"], landuse: ["journey"], flag: ["flagpaint"] };
export const LIBS = { map: "./map.js", country: "./country.js", flag: "./flag.js", weather: "./weather.js", quiz: "./quiz.js", reward: "./reward.js",
  advanced: "./advanced.js" };   // "Going further" for older learners (docs/geography-advanced-spec.md section 8)

function allowed(kind, name) {
  const only = typeof window !== "undefined" ? window.__wfGeoOnly : null;
  if (!only || typeof only !== "object") return true;
  return Array.isArray(only[kind]) && only[kind].includes(name);
}

const url = (rel) => new URL(rel, import.meta.url).href;
async function importOr(rel) { try { return await import(url(rel)); } catch (e) { return null; } }

// Shared modules (map, country, flag, weather, quiz, reward): the module, or null. Asked for once per name.
const libs = new Map();
const libsByHand = new Map();
export function use(name) {
  if (libsByHand.has(name)) return Promise.resolve(libsByHand.get(name));
  if (libs.has(name)) return libs.get(name);
  const p = !Object.prototype.hasOwnProperty.call(LIBS, name) || !allowed("libs", name) ? Promise.resolve(null) : importOr(LIBS[name]);
  libs.set(name, p);
  return p;
}

const ok = (f, kind) => !!f && typeof f === "object" && typeof f.id === "string" && typeof f.mount === "function" && (!f.kind || f.kind === kind);

const loaded = { part: new Map(), act: new Map() };
const byHand = { part: new Map(), act: new Map() };
const asked = { part: null, act: null };

function loadKind(kind) {
  if (asked[kind]) return asked[kind];
  const files = kind === "part" ? PART_FILES : ACT_FILES, folder = kind === "part" ? "./parts/" : "./act/", key = kind === "part" ? "parts" : "acts";
  asked[kind] = Promise.all(files.map(async (id) => {
    if (!allowed(key, id)) return;
    const m = await importOr(`${folder}${id}.js`);
    const f = m && m.default;
    if (ok(f, kind) && f.id === id) loaded[kind].set(id, f);
  })).then(() => list(kind));
  return asked[kind];
}

function list(kind) {
  const files = kind === "part" ? PART_FILES : ACT_FILES, out = [];
  for (const id of files) { const f = byHand[kind].get(id) || loaded[kind].get(id); if (f) out.push(f); }
  for (const [id, f] of byHand[kind]) if (!files.includes(id)) out.push(f);
  return out;
}

export function loadParts() { return loadKind("part"); }
export function loadActs() { return loadKind("act"); }
export function part(id) { return byHand.part.get(id) || loaded.part.get(id) || null; }
export function act(id) { return byHand.act.get(id) || loaded.act.get(id) || null; }

// Tests: add a part, an activity or a shared module by hand. kind "part" | "act": feature is the module's default
// export; kind "lib": feature is { id: "<LIBS name>", module }. Returns a function that takes it away again.
export function register(kind, feature) {
  if (kind === "lib" && feature && typeof feature.id === "string") {
    libsByHand.set(feature.id, feature.module || null);
    return () => libsByHand.delete(feature.id);
  }
  if ((kind === "part" || kind === "act") && ok(feature, kind)) {
    byHand[kind].set(feature.id, feature);
    return () => { if (byHand[kind].get(feature.id) === feature) byHand[kind].delete(feature.id); };
  }
  return () => {};
}

// The part an activity hangs from ("findit" -> "map"); null when it hangs from none.
export function partOfAct(actId) {
  for (const [p, acts] of Object.entries(ACTS_OF)) if (acts.includes(actId)) return p;
  return null;
}
