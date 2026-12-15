// Animal cards and the "animals met" record. The card shows a large drawing in the current outfit,
// both names, the animal's group, all ten outfits and, when js/animals.js has a checked fact, that fact with its source.
import { SPECIES, MOOD_ORDER, spriteStyle, dayNumber, factFor } from "./animals.js";
import { esc, store } from "./util.js";

export const OUTFIT_LABELS = { sunny: "Sunny", clearNight: "Clear night", cloudy: "Cloudy", foggy: "Fog", rainy: "Rain", stormy: "Storm", snowy: "Snow", windy: "Wind", hot: "Heat", cold: "Cold" };
const GROUPS = { "Glass frog": "Glass frogs", Sloth: "Sloths", Koala: "Koalas", Panda: "Pandas and red pandas", Capybara: "Capybaras and cousins", Bat: "Bats", Snake: "Snakes" };

export const speciesById = (id) => SPECIES.find((s) => s.id === id) || null;

// Today's guest follows the same rule as roster(): one wildcard per day, in turn.
export function todaysGuest(date = new Date()) {
  const wild = SPECIES.filter((s) => s.kind === "Wildcard");
  return wild.length ? wild[dayNumber(date) % wild.length] : null;
}
export function groupName(s, date = new Date()) {
  if (s.kind === "Wildcard") { const g = todaysGuest(date); return g && g.id === s.id ? "Today's guest" : "Daily guests"; }
  return GROUPS[s.kind] || s.kind;
}

// ---------------- Animals met on this device ----------------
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

function sourceHTML(src) {
  const s = String(src || "").trim();
  if (!s) return "";
  if (/^https?:\/\//i.test(s)) {
    let host = s; try { host = new URL(s).hostname.replace(/^www\./, ""); } catch (e) { /* keep the text */ }
    return `<a href="${esc(s)}" target="_blank" rel="noopener">${esc(host)}</a>`;
  }
  return esc(s);
}

// The card body. `fact` is factFor(id): {text, source, home} or null (then nothing is shown).
export function cardHTML(s, mood, fact = factFor(s.id), date = new Date()) {
  const m = MOOD_ORDER.includes(mood) ? mood : "sunny";
  const factPart = fact && fact.text ? `<section class="afact" aria-labelledby="h-afact"><h3 id="h-afact">Did you know?</h3><p>${esc(fact.text)}</p>` +
    (fact.home ? `<p class="small"><b>Lives in:</b> ${esc(fact.home)}</p>` : "") +
    (fact.source ? `<p class="small">Source: ${sourceHTML(fact.source)}</p>` : "") + "</section>" : "";
  const grid = MOOD_ORDER.map((k) => `<li class="${k === m ? "now" : ""}"><span class="othumb" aria-hidden="true" style="${spriteStyle(s, k)}"></span><span class="olab">${OUTFIT_LABELS[k]}${k === m ? '<span class="sr">, wearing now</span>' : ""}</span></li>`).join("");
  return `<div class="acard">` +
    `<div class="ahero"><div class="asprite" role="img" aria-label="Drawing of a ${esc(s.common)} dressed for ${esc(OUTFIT_LABELS[m].toLowerCase())}" style="${spriteStyle(s, m)}"></div></div>` +
    `<p class="aname"><span class="sr">${esc(s.common)}, </span><i lang="la">${esc(s.latin)}</i></p>` +
    `<p class="agroup">${esc(groupName(s, date))}</p>` + factPart +
    `<h3 id="h-outfits">Outfits for every weather</h3><ul class="outfits" aria-labelledby="h-outfits">${grid}</ul></div>`;
}

export function animalSheet(id, mood) {
  const s = speciesById(id);
  if (!s) return null;
  return { title: s.common, body: cardHTML(s, mood) };
}
