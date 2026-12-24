// Geography Animals: the reward stage (spec 3.10, 5.2). A strip along the bottom of a quiz or an activity with up to
// three of the country's animals, drawn with the app's own sprites. cheer(n) plays trick n mod 4:
//   hop       cells 1 and 2 take turns, with a small jump
//   special   cell 4 (the animal's special thing) held for 1.5 s
//   spin      one turn
//   together  all of them hop in a wave
// With reduced motion nothing moves: cell 4 is shown and then put back. Every trick is also said in words for screen
// readers. No counting, nothing to lose.
//
// When motion is allowed and the language section's animated stage (../langplus/stage.js mountStage) loads, it is
// shown above the sprite strip and the same trick names are mapped onto its levels; the interface stays the same.
// Tests (and anyone who wants the light version) set window.__wfGeoPlainStage = true to keep the sprite strip only.
//
// This file also holds the few small helpers shared by W4's own files (quiz.js, act/journey.js, act/habitat.js), so
// that they do not depend on more than they must.
import { animalById, landscapeById, spriteStyle, landImage, CELL } from "../animals.js";
import { S } from "../state.js";

export const TRICKS = ["hop", "special", "spin", "together"];
const SPECIAL_MS = 1500;
const HOP_MS = 600;

// ---------------- small helpers (W4's own files use these) ----------------

/** h(tag, attrs, ...children): attrs may hold class, text, on<Event> functions, dataset {} and any attribute. */
export function el(tag, attrs, ...kids) {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k === "class") n.className = v;
    else if (k === "text") n.textContent = v;
    else if (k === "dataset") Object.assign(n.dataset, v);
    else if (k === "style" && typeof v === "string") n.style.cssText = v;
    else if (k.startsWith("on") && typeof v === "function") n.addEventListener(k.slice(2).toLowerCase(), v);
    else n.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of kids.flat()) { if (c == null || c === false) continue; n.append(c.nodeType ? c : document.createTextNode(String(c))); }
  return n;
}
const SVGNS = "http://www.w3.org/2000/svg";
export function sv(tag, attrs, ...kids) {
  const n = document.createElementNS(SVGNS, tag);
  for (const [k, v] of Object.entries(attrs || {})) { if (v == null || v === false) continue; if (k === "text") n.textContent = v; else n.setAttribute(k, String(v)); }
  for (const c of kids.flat()) { if (c == null || c === false) continue; n.append(c.nodeType ? c : document.createTextNode(String(c))); }
  return n;
}

/** The band text: ctx.t when the hub gives one, else the nearest lower band, then b1 (the same rule as store.bandText). */
export function tOf(ctx, text) {
  if (ctx && typeof ctx.t === "function") { try { return String(ctx.t(text) || ""); } catch (e) { /* fall through */ } }
  if (text == null) return "";
  if (typeof text === "string") return text;
  const band = bandOf(ctx);
  for (let b = band; b >= 1; b--) if (typeof text["b" + b] === "string" && text["b" + b]) return text["b" + b];
  return typeof text.b1 === "string" ? text.b1 : "";
}
export function bandOf(ctx) { const b = Math.floor(Number(ctx && ctx.band)); return b >= 1 && b <= 4 ? b : 1; }
/** (item.minBand || 1) <= band <= (item.maxBand || 4) */
export function showsAt(item, band) {
  if (!item) return false;
  const lo = Number.isFinite(item.minBand) ? item.minBand : 1, hi = Number.isFinite(item.maxBand) ? item.maxBand : 4;
  return lo <= band && band <= hi;
}
export function showsOf(ctx, item) {
  if (ctx && typeof ctx.shows === "function") { try { return !!ctx.shows(item); } catch (e) { /* fall through */ } }
  return showsAt(item, bandOf(ctx));
}
/** Reduced motion: the hub's ctx, a test override, the device setting, or the app's "Still" movement choice. */
export function stillOf(ctx) {
  const forced = typeof window !== "undefined" ? window.__wfGeoMotion : null;
  if (forced === "still") return true;
  if (forced === "full") return false;
  if (ctx) {
    const r = ctx.reducedMotion;
    try { if (typeof r === "function" ? r() : r === true) return true; } catch (e) { /* ignore */ }
  }
  try { if (typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches) return true; } catch (e) { /* ignore */ }
  try { if (S.calm || !(S.speed > 0) || document.documentElement.classList.contains("calm")) return true; } catch (e) { /* ignore */ }
  return false;
}
/** The animal's everyday name without the bracketed part ("Panamanian golden frog"). */
export function animalName(a) {
  const s = typeof a === "string" ? animalById(a) : a;
  return s && s.common ? String(s.common).replace(/\s*\([^)]*\)\s*/g, " ").trim() : "";
}
/** Says something politely to screen readers: ctx.announce when there is one, else a live region inside `host`. */
export function sayTo(ctx, host, text) {
  if (!text) return;
  if (ctx && typeof ctx.announce === "function") { try { ctx.announce(text); return; } catch (e) { /* fall through */ } }
  if (!host) return;
  let live = host.querySelector(":scope > .gp-live");
  if (!live) { live = el("div", { class: "gp-live gp-sr", role: "status", "aria-live": "polite" }); host.appendChild(live); }
  live.textContent = ""; setTimeout(() => { live.textContent = text; }, 30);
}
/** A sprite <div> for an animal in a given cell (aria-hidden: the words beside it say who it is). */
export function spriteEl(animalId, cell = CELL.rest, cls = "") {
  const a = animalById(animalId);
  const d = el("div", { class: ("gp-sprite " + cls).trim(), "aria-hidden": "true", dataset: { animal: animalId || "", cell: String(cell) } });
  if (a) d.style.cssText = spriteStyle(a, cell);
  return d;
}
export function setCell(sprite, animalId, cell) {
  const a = animalById(animalId);
  if (!sprite || !a) return;
  sprite.style.cssText = spriteStyle(a, cell);
  sprite.dataset.cell = String(cell);
}
/** <pic> spec -> element: "animal:<id>:<cell>" | "land:<landscape id>" | "emoji:<one emoji>"; unknown -> empty span. */
export function picEl(spec, size = 48) {
  const box = el("span", { class: "gp-pic", "aria-hidden": "true", style: `width:${size}px;height:${size}px` });
  const s = typeof spec === "string" ? spec : "";
  if (s.startsWith("animal:")) {
    const [, id, cell] = s.split(":");
    const c = Math.max(0, Math.min(9, Math.floor(Number(cell) || 0)));
    if (animalById(id)) box.appendChild(spriteEl(id, c));
  } else if (s.startsWith("land:")) {
    const land = landscapeById(s.slice(5));
    if (land) { box.classList.add("gp-pic-land"); box.style.backgroundImage = `url(${landImage(land)})`; }
  } else if (s.startsWith("emoji:")) {
    box.classList.add("gp-pic-emoji"); box.style.fontSize = Math.round(size * 0.7) + "px"; box.textContent = s.slice(6);
  }
  return box;
}
/** A "read it to me" button from ui.js when it is there and the device can speak; otherwise nothing. */
let uiMod;
function ui() { if (!uiMod) uiMod = import("./ui.js").catch(() => null); return uiMod; }
export function readSlot(text) {
  const slot = el("span", { class: "gp-read" });
  if (!text) return slot;
  ui().then((m) => {
    if (!m || typeof m.readButton !== "function") return;
    try { const b = m.readButton(text); if (b) slot.appendChild(b); } catch (e) { /* no voice */ }
  });
  return slot;
}
/** The country's animals that the app can draw: ids from parts.animals.list, in order, without repeats. */
export function countryAnimals(country, max = 3) {
  const list = country && country.parts && country.parts.animals && Array.isArray(country.parts.animals.list) ? country.parts.animals.list : [];
  const out = [];
  for (const e of list) { const id = e && e.animal; if (id && animalById(id) && !out.includes(id)) out.push(id); }
  return out.slice(0, max);
}

// ---------------- the stage ----------------

/** The trick for a cheer number: TRICKS[n mod 4] (negative and odd input made safe). */
export function trickFor(n) { const k = Math.floor(Number(n) || 0); return TRICKS[((k % 4) + 4) % 4]; }

/** What a screen reader hears for a trick. */
export function trickWords(trick, names) {
  const list = (names || []).filter(Boolean);
  const one = list[0] ? `The ${list[0]}` : "The animal";
  if (trick === "together") return list.length > 1 ? "The animals hop together." : `${one} hops.`;
  if (trick === "special") return `${one} does its special move.`;
  if (trick === "spin") return `${one} spins around.`;
  return `${one} hops.`;
}

// The animated stage's levels (stage-tricks.js STAGE_LEVELS) for our four tricks.
const SCENE_LEVEL = { hop: 1, spin: 2, special: 3, together: 4 };

/**
 * makeStage(el, ctx, animalIds) -> { el, cheer(n = 0) -> trick name, rest(), destroy(), info() }
 * animalIds: up to three ids from animals.js; unknown ids are left out. With none, the strip is empty but still works.
 */
export function makeStage(host, ctx, animalIds) {
  const ids = (animalIds || []).filter((id) => animalById(id)).filter((id, i, a) => a.indexOf(id) === i).slice(0, 3);
  const names = ids.map(animalName);
  const root = el("div", { class: "gp-stage", dataset: { gpStage: "1", trick: "" } });
  const strip = el("div", { class: "gp-stage-strip", "aria-hidden": "true" });
  const live = el("div", { class: "gp-live gp-sr", role: "status", "aria-live": "polite" });
  const actors = ids.map((id, i) => {
    const sprite = spriteEl(id, CELL.rest);
    const box = el("div", { class: "gp-actor", dataset: { id }, style: `--i:${i}` }, sprite, el("span", { class: "gp-actor-name", text: names[i] }));
    strip.appendChild(box);
    return { id, box, sprite };
  });
  root.append(strip, live);
  if (host) host.appendChild(root);

  let timers = [], last = null, count = 0, dead = false, scene = null;
  const clear = () => { timers.forEach(clearTimeout); timers = []; };
  const later = (fn, ms) => { const t = setTimeout(() => { if (!dead) fn(); }, ms); timers.push(t); };
  const still = () => stillOf(ctx);

  function rest() {
    clear();
    for (const a of actors) { a.box.classList.remove("gp-hop", "gp-spin", "gp-special"); a.box.style.removeProperty("animation-delay"); setCell(a.sprite, a.id, CELL.rest); }
    root.dataset.trick = "";
  }
  function hopOne(a, delay = 0) {
    later(() => {
      a.box.classList.remove("gp-hop"); void a.box.offsetWidth; a.box.classList.add("gp-hop");
      setCell(a.sprite, a.id, CELL.moveA);
      later(() => setCell(a.sprite, a.id, CELL.moveB), HOP_MS / 2);
      later(() => { setCell(a.sprite, a.id, CELL.rest); a.box.classList.remove("gp-hop"); }, HOP_MS);
    }, delay);
  }
  function cheer(n = 0) {
    if (dead) return null;
    const trick = trickFor(n);
    rest();
    last = trick; count++;
    root.dataset.trick = trick;
    const hero = actors.length ? actors[(count - 1) % actors.length] : null;
    const heroName = hero ? names[actors.indexOf(hero)] : "";
    if (still()) {
      // Pictures, not movement: every animal shows its special cell for a moment.
      for (const a of actors) setCell(a.sprite, a.id, CELL.special);
      later(rest, SPECIAL_MS);
    } else if (trick === "together") {
      actors.forEach((a, i) => hopOne(a, i * 160));
    } else if (hero && trick === "hop") {
      hopOne(hero);
    } else if (hero && trick === "special") {
      hero.box.classList.add("gp-special"); setCell(hero.sprite, hero.id, CELL.special);
      later(() => { hero.box.classList.remove("gp-special"); setCell(hero.sprite, hero.id, CELL.rest); }, SPECIAL_MS);
    } else if (hero && trick === "spin") {
      hero.box.classList.remove("gp-spin"); void hero.box.offsetWidth; hero.box.classList.add("gp-spin");
      setCell(hero.sprite, hero.id, CELL.moveA);
      later(() => { hero.box.classList.remove("gp-spin"); setCell(hero.sprite, hero.id, CELL.rest); }, 900);
    }
    if (scene) { try { scene.cheer(SCENE_LEVEL[trick] || 1); } catch (e) { /* the quiz goes on */ } }
    const words = actors.length ? trickWords(trick, trick === "together" ? names : [heroName]) : "";
    if (words) { live.textContent = ""; later(() => { live.textContent = words; }, 30); }
    return trick;
  }

  // The language section's animated stage, when motion is allowed and it loads. Never needed; never fatal.
  const plain = typeof window !== "undefined" && window.__wfGeoPlainStage === true;
  if (!plain && !still() && ids.length) {
    import("../langplus/stage.js").then((m) => {
      if (dead || !m || typeof m.mountStage !== "function") return;
      try {
        scene = m.mountStage(root, { animals: ids, mood: "sunny", height: 130 }, { before: strip });
        root.classList.add("gp-stage-scene");
      } catch (e) { scene = null; }
    }).catch(() => {});
  }

  return {
    el: root,
    cheer,
    rest,
    destroy() {
      if (dead) return; dead = true; clear();
      if (scene) { try { scene.unmount(); } catch (e) { /* gone */ } scene = null; }
      if (root.parentNode) root.parentNode.removeChild(root);
    },
    info() {
      return { animals: ids.slice(), last, scene: !!scene, still: still(), cells: actors.map((a) => Number(a.sprite.dataset.cell)), classes: actors.map((a) => a.box.className) };
    },
  };
}
