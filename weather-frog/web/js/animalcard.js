// Animals met on this device, and the name of an animal's home landscape.
import { animalById, landscapeById } from "./animals.js";
import { store } from "./util.js";

export const speciesById = animalById;
// The line under an animal's name: the landscape it lives in, in this app.
export function homeName(s) { const l = s && landscapeById(s.landscape); return l ? l.title : ""; }

let met = null;
export function metIds() {
  if (!met) { const v = store.get("wf-met", []); met = new Set(Array.isArray(v) ? v.filter((x) => typeof x === "string") : []); }
  return met;
}
export function markMet(ids) {
  const m = metIds(); let added = false;
  for (const id of ids) if (!m.has(id)) { m.add(id); added = true; }
  if (added) store.set("wf-met", [...m]);
}
