// Language Animals levels 3 to 6: what is kept on this device (nothing is ever sent anywhere).
//
// In the shared settings ("wf-lang-settings:v1", through store.js):
//   learner:     { band: "u11" | "s1" | "s2" | "ug" | "gr", by: "card" | "grownup" }   one value for the device
//   adv:         { "<code>": { level, said, placed } }   the study level per language; never lowered by mistakes
//   learnerLine: false when a grown-up has hidden the "I am 11 or older" line on the level card
// In its own record per language, "wf-lang-adv:v1:<code>":
//   { v: 1, units: { <unit id>: { read: [text ids], sets: n, wrote: [writing ids], grammar: [ids] } },
//     drafts: { <writing id>: { text, ticks: [bool], at } }, mine: ["v4:<word id>"] }
import * as St from "../store.js";
import { store as ls } from "../../util.js";
import { BANDS, OLDER } from "./core.js";

export const advKey = (code) => "wf-lang-adv:v1:" + code;
const isObj = (v) => !!v && typeof v === "object" && !Array.isArray(v);

function settings() { try { return St.settings(); } catch (e) { return {}; } }
function setSetting(name, value) { try { St.setSetting(name, value); } catch (e) { /* storage off: lasts for this visit */ } }

/** The device's band ("u11" when nothing is set or the value is damaged). */
export function band() { const l = settings().learner; return isObj(l) && BANDS.includes(l.band) ? l.band : "u11"; }
export const isOlder = () => OLDER.includes(band());
export function setBand(b, by = "card") {
  if (!BANDS.includes(b) || b === "u11") { setSetting("learner", null); return "u11"; }
  setSetting("learner", { band: b, by: by === "grownup" ? "grownup" : "card" });
  return b;
}
export const lineShown = () => settings().learnerLine !== false;
export const setLineShown = (on) => setSetting("learnerLine", on === false ? false : null);

/** The study level kept for a language: { level, said, placed } or null. */
export function advOf(code) { const a = settings().adv; const x = isObj(a) ? a[code] : null; return isObj(x) && Number.isInteger(Number(x.level)) ? { level: Number(x.level), said: Number(x.said) || null, placed: x.placed === true } : null; }
/** setAdv(code, { level, said, placed }): keeps the level a learner chose (or the level check found). */
export function setAdv(code, { level, said, placed = false } = {}) {
  const a = isObj(settings().adv) ? { ...settings().adv } : {};
  const n = Number(level);
  if (!Number.isInteger(n) || n < 1 || n > 6) return null;
  a[code] = { level: n, said: Number(said) || n, placed: placed === true };
  setSetting("adv", a);
  return a[code];
}
export function clearAdv(code) {
  const a = isObj(settings().adv) ? { ...settings().adv } : {};
  if (code == null) { setSetting("adv", null); return; }
  delete a[code]; setSetting("adv", a);
}

// ---------------- the per-language record ----------------
function fresh() { return { v: 1, units: {}, drafts: {}, mine: [] }; }
export function rec(code) {
  let r = null;
  try { r = ls.get(advKey(code), null); } catch (e) { r = null; }
  if (!isObj(r)) r = fresh();
  if (!isObj(r.units)) r.units = {};
  if (!isObj(r.drafts)) r.drafts = {};
  if (!Array.isArray(r.mine)) r.mine = [];
  r.v = 1;
  return r;
}
function save(code, r) { try { ls.set(advKey(code), r); } catch (e) { /* full or off */ } }
function unit(r, id) { const u = isObj(r.units[id]) ? r.units[id] : (r.units[id] = {}); for (const f of ["read", "wrote", "grammar"]) if (!Array.isArray(u[f])) u[f] = []; u.sets = Math.max(0, Math.floor(Number(u.sets) || 0)); return u; }
export function unitState(code, id) { return unit(rec(code), id); }
function addTo(code, id, field, value) { const r = rec(code), u = unit(r, id); if (!u[field].includes(value)) { u[field].push(value); save(code, r); } }
export const markRead = (code, unitId, textId) => addTo(code, unitId, "read", textId);
export const markWrote = (code, unitId, wId) => addTo(code, unitId, "wrote", wId);
export const markGrammar = (code, unitId, gId) => addTo(code, unitId, "grammar", gId);
export function markSet(code, unitId) { const r = rec(code), u = unit(r, unitId); u.sets++; save(code, r); }

export function draft(code, wId) { const d = rec(code).drafts[wId]; return isObj(d) ? { text: String(d.text || ""), ticks: Array.isArray(d.ticks) ? d.ticks.map((x) => x === true) : [], at: Number(d.at) || 0 } : { text: "", ticks: [], at: 0 }; }
export function saveDraft(code, wId, { text, ticks }) { const r = rec(code); r.drafts[wId] = { text: String(text || ""), ticks: Array.isArray(ticks) ? ticks.map((x) => x === true) : [], at: Date.now() }; save(code, r); }
export function deleteDraft(code, wId) { const r = rec(code); if (r.drafts[wId]) { delete r.drafts[wId]; save(code, r); } }
export function clearDrafts(code) { const r = rec(code); r.drafts = {}; save(code, r); }
export const draftCount = (code) => Object.keys(rec(code).drafts).filter((k) => String(rec(code).drafts[k].text || "").trim()).length;

export const isMine = (code, key) => rec(code).mine.includes(key);
export function toggleMine(code, key) { const r = rec(code), i = r.mine.indexOf(key); if (i >= 0) r.mine.splice(i, 1); else r.mine.push(key); save(code, r); return i < 0; }

/** Progress in the shared store (the Leitner schedule): words "v<N>:<id>", grammar "g:<id>". */
export function record(code, key, result, skill = "r") {
  try { return St.record(code, key, { skill, result }); } catch (e) { return null; }
}
