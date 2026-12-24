// Geography Animals: the hub (docs/geography-animals-spec.md 1.1, 2.1, 5.2 hub.js and ctx).
// The age card, World, Continent, the small fact card for countries without a page, the Passport, the routing and
// the ctx every part and activity receives. app.js imports this file statically, so nothing here (or in the W1
// files it imports) may throw while loading. Other builders' modules are reached only through registry use().
// Note for every geo screen: app.js has one click handler for the whole page. Geo buttons must not carry the data
// names it reacts to (data-tab, -action, -card, -animal, -act, -sel, -up, -down, -del, -add, -day, -alert, -mood,
// -gloss, -album ...) nor the classes "critter", "spot", "hour", "day", "favrow", "actrow". data-learn is used on
// purpose: it opens an animal's card.
import { S, currentPlace, currentWeather } from "../state.js";
import { store as appStore } from "../util.js";
import * as St from "./store.js";
import { loadWorld, loadShapes, loadCountry, countryByA2, countriesIn, isReady, isCountry, homeCountry, aboutNumber } from "./loader.js";
import { use, loadParts, loadActs, part as partModule, act as actModule, ACTS_OF, PART_FILES, ACT_FILES, partOfAct } from "./registry.js";
import { h, svg, pic, factCard, readButton, sectionTitle, announce, reducedMotion, stopGeoReading } from "./ui.js";
import { canSpeak } from "../read-it-to-me.js";

const SCREENS = ["age", "world", "continent", "country", "part", "act", "passport"];
let world = null, shapes = null, ready = false, loading = null, failed = false;
let route = { screen: "world" };
const trail = [];
let cleanups = [];
let drawNo = 0;
let partsList = [], actsList = [];
let countryModule = false;   // country.js answered with mountCountry

const $ = (id) => (typeof document !== "undefined" ? document.getElementById(id) : null);
const arr = (v) => (Array.isArray(v) ? v : []);
const safe = (fn, fallback = null) => { try { return fn(); } catch (e) { return fallback; } };
const lower = (s) => String(s || "").toLowerCase();

function rootEl() { return $("geoRoot"); }
function screenEl() {
  const root = rootEl();
  if (!root) return null;
  let el = root.querySelector(":scope > .geo-screen");
  if (!el) { el = h("div", { class: "geo-screen" }); root.prepend(el); }
  if (!$("geoLive")) root.appendChild(h("div", { id: "geoLive", class: "sr", "aria-live": "polite", role: "status" }));
  return el;
}

// ---------------- Words that come from the data ----------------
const continentName = (id) => (arr(world && world.continents).find((c) => c.id === id) || {}).name || "";
const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;
function band() { return St.getBand() || 1; }
function areaText(km2, b, units) {
  if (!(+km2 > 0) || b <= 1) return "";
  const km = `${aboutNumber(km2)} square kilometres`, mi = `${aboutNumber(km2 * 0.386102)} square miles`;
  if (units === "imperial") return b >= 4 ? `${mi} (${km})` : mi;
  return b >= 4 ? `${km} (${mi})` : km;
}
function popText(entry, b) {
  if (!(+entry.pop > 0) || b <= 1) return "";
  return `${aboutNumber(entry.pop)}${entry.popYear ? ` (${entry.popYear})` : ""}`;
}

// ---------------- Routing ----------------
function go(r) {
  if (!r || !SCREENS.includes(r.screen)) return;
  trail.push(route);
  route = { ...r };
  draw(true);
}
function back() {
  route = trail.pop() || { screen: "world" };
  draw(true);
}
export function geoBackTarget() { return trail.length > 0; }
export function geoBack() { back(); }

function runCleanups() {
  const list = cleanups; cleanups = [];
  for (const fn of list) { try { fn(); } catch (e) { /* a screen's own trouble */ } }
}

// ---------------- ctx ----------------
function homeOf() {
  const place = safe(() => currentPlace());
  if (!place || !isFinite(+place.lat) || !isFinite(+place.lon)) return null;
  return { name: place.name || "", lat: +place.lat, lon: +place.lon, entry: homeCountry(world, place) };
}

export function makeCtx(country) {
  const b = band();
  const iso2 = country && typeof country.iso2 === "string" ? country.iso2.toLowerCase() : null;
  const ctx = {
    world, shapes, country: country || null,
    band: b,
    t: (text) => St.bandText(text, b),
    shows: (item) => St.shows(item, b),
    units: S.units === "imperial" ? "imperial" : "metric",
    home: homeOf(),
    hereWeather: () => safe(() => currentWeather() || null),
    use,
    go, back,
    openPart: (id) => { if (iso2) go({ screen: "part", iso2, part: id }); },
    openAct: (id, arg) => { if (iso2) go({ screen: "act", iso2, act: id, arg: arg ?? null, part: partOfAct(id) || route.part || null }); },
    seen: (partId) => seenNow(country, partId),
    done: () => actDone(country),
    quizFor: (partId) => arr(country && country.quiz && country.quiz[partId]).filter((it) => St.shows(it, b)),
    announce,
    reducedMotion: reducedMotion(),
    openLanguage: (code) => {
      if (typeof code === "string" && code) appStore.set("wf-lang", code);
      const btn = $("openLanguage");
      if (btn) btn.click();
    },
  };
  return ctx;
}

function partTitle(country, id) {
  const p = country && country.parts && country.parts[id];
  const m = partModule(id);
  return (p && typeof p.title === "string" && p.title) || (m && m.title) || id;
}

// A part has been explored. True when that made the stamp newly collected. When country.js is not there (or this
// is not the country page), the hub shows the stamp moment itself: one plain line.
function seenNow(country, partId) {
  if (!country || typeof country.iso2 !== "string") return false;
  St.setStampNeed(country.iso2, country.stamp && country.stamp.need);
  const fresh = St.markSeen(country.iso2, partId);
  if (fresh) {
    const root = rootEl();
    if (root) root.dispatchEvent(new CustomEvent("geo:stamp", { detail: { iso2: country.iso2.toLowerCase() } }));
    if (route.screen !== "country" || !countryModule) stampLine(country);
  }
  return fresh;
}

function stampLine(country) {
  const el = screenEl();
  if (!el) return;
  const line = St.bandText(country.stamp && country.stamp.line, band()) || `${country.name}: stamp collected.`;
  const box = h("div", { class: "geo-stampline", role: "status" },
    pic((country.stamp && country.stamp.pic) || "emoji:🌍", 48),
    h("p", null, line),
    h("button", { type: "button", class: "geo-btn", onclick: () => go({ screen: "passport" }) }, "See my passport"));
  el.prepend(box);
  announce(line);
}

function actDone(country) {
  if (route.screen !== "act") return;
  const p = route.part || partOfAct(route.act);
  if (p) seenNow(country, p);
  const el = screenEl();
  if (!el || el.querySelector(".geo-done")) return;
  const btn = h("button", { type: "button", class: "geo-btn geo-btn-big", onclick: back }, `Back to ${p ? partTitle(country, p) : country ? country.name : "the map"}`);
  el.appendChild(h("div", { class: "geo-done" }, h("p", null, "You finished this one."), btn));
  btn.focus();
}

// ---------------- Drawing ----------------
export function initGeo() {
  try {
    const root = rootEl();
    if (typeof window !== "undefined") window.__wfGeo = snapshot;
    if (!root || root.dataset.geoWired) return;
    root.dataset.geoWired = "1";
    // Any button inside #geoRoot with data-geo-go='{"screen":"passport"}' moves to that screen.
    root.addEventListener("click", (e) => {
      const t = e.target && e.target.closest ? e.target.closest("[data-geo-go]") : null;
      if (!t) return;
      const r = safe(() => JSON.parse(t.getAttribute("data-geo-go")));
      if (r && SCREENS.includes(r.screen)) { e.preventDefault(); go(r); }
    });
  } catch (e) { /* never stop the app from starting */ }
}

function snapshot() {
  const raw = safe(() => JSON.parse(localStorage.getItem(St.GEO_KEY) || "null"));
  return { ready, band: St.getBand(), route: { ...route }, parts: PART_FILES.filter((id) => partModule(id)), acts: ACT_FILES.filter((id) => actModule(id)),
    stamps: St.stamps().map((s) => s.iso2), seen: (raw && raw.seen) || {} };
}

export function showGeo() {
  const el = screenEl();
  if (!el) return;
  if (world) { draw(false); return; }
  if (loading) return;
  el.replaceChildren(h("p", { class: "geo-note" }, "Opening the world…"));
  failed = false;
  loading = Promise.all([loadWorld(), loadShapes(), loadParts(), loadActs()]).then(([w, s, p, a]) => {
    loading = null;
    world = w; shapes = s; partsList = arr(p); actsList = arr(a);
    ready = !!w; failed = !w;
    draw(false);
  }).catch(() => { loading = null; failed = true; draw(false); });
}

async function draw(focus) {
  const no = ++drawNo, el = screenEl(), root = rootEl();
  if (!el) return;
  runCleanups();
  stopGeoReading();
  el.replaceChildren();
  const backBtn = $("geoBack");
  if (failed || !world) {
    el.append(h("p", { class: "geo-note" }, "The world could not be opened just now."),
      h("button", { type: "button", class: "geo-btn", onclick: () => { failed = false; showGeo(); } }, "Try again"));
    if (root) root.dataset.ready = "1";
    return;
  }
  if (St.getBand() == null && route.screen !== "age") { route = { screen: "age" }; trail.length = 0; }
  if (!SCREENS.includes(route.screen)) route = { screen: "world" };
  if (backBtn) backBtn.textContent = trail.length ? "‹ Back" : "‹ Forecast";
  el.dataset.screen = route.screen;
  const live = () => no === drawNo;
  try {
    if (route.screen === "age") drawAge(el);
    else if (route.screen === "world") await drawWorld(el, live);
    else if (route.screen === "continent") await drawContinent(el, live, route.continent);
    else if (route.screen === "country") await drawCountry(el, live, route.iso2);
    else if (route.screen === "part") await drawPart(el, live, route.iso2, route.part);
    else if (route.screen === "act") await drawAct(el, live, route.iso2, route.act, route.arg);
    else if (route.screen === "passport") await drawPassport(el, live);
  } catch (e) {
    if (!live()) return;
    el.replaceChildren(sectionTitle("This page could not open"), h("p", { class: "geo-note" }, "Something went wrong here. The rest of the app still works."),
      h("button", { type: "button", class: "geo-btn", onclick: () => { route = { screen: "world" }; trail.length = 0; draw(true); } }, "Back to the world"));
  }
  if (!live()) return;
  if (root) root.dataset.ready = "1";
  if (focus) {
    const t = el.querySelector(".geo-title");
    if (t) t.focus();
    if (typeof window !== "undefined" && window.scrollTo) window.scrollTo(0, 0);
  }
}

// ---------------- 1.1 The age card ----------------
function drawAge(el) {
  const pick = St.getPick();
  const pressed = (kind, value) => String(!!pick && pick.kind === kind && String(pick.value) === String(value));
  const choose = (p) => {
    const b = St.setPick(p);
    if (b == null) return;
    trail.length = 0;
    route = { screen: "world" };
    draw(true);
  };
  const title = sectionTitle("How old are you?");
  title.id = "geoAgeTitle";
  const ages = h("div", { class: "geo-age-col", role: "group", "aria-labelledby": "geoAgeTitle" },
    h("div", { class: "geo-age-grid" }, St.AGES.map((a) => h("button", { type: "button", class: "geo-age-btn", "aria-pressed": pressed("age", a),
      "aria-label": `${a} years old`, "data-geo-age": String(a), onclick: () => choose({ kind: "age", value: a }) }, String(a)))));
  const grades = h("div", { class: "geo-age-col", role: "group", "aria-labelledby": "geoGradeTitle" },
    h("h3", { id: "geoGradeTitle", class: "geo-age-or" }, "Or, what grade are you in?"),
    h("div", { class: "geo-age-grid" }, St.GRADES.map((g) => h("button", { type: "button", class: "geo-age-btn", "aria-pressed": pressed("grade", g),
      "aria-label": g === "K" ? "Kindergarten" : `Grade ${g}`, "data-geo-grade": String(g), onclick: () => choose({ kind: "grade", value: g }) }, String(g)))));
  const card = h("div", { class: "geo-card geo-agecard" }, title,
    h("div", { class: "geo-age-cols" }, ages, grades),
    h("button", { type: "button", class: "geo-age-btn geo-age-older", "aria-pressed": String(!!pick && pick.kind === "older"), "data-geo-older": "1",
      onclick: () => choose({ kind: "older", value: null }) }, "Older"),
    h("p", { class: "geo-note" }, "This helps the app choose the right words and maps for you. You can change it any time. It stays on this device."));
  el.append(card);
  // Going further (docs/geography-advanced-spec.md section 8): advanced.js adds its choices for older learners, when it is there.
  use("advanced").then((a) => { if (a && typeof a.ageCardExtras === "function" && card.isConnected) safe(() => a.ageCardExtras(card, () => { trail.length = 0; route = { screen: "world" }; draw(true); })); });
}

// ---------------- Flags on tiles (flag.js when it is there; a coloured dot when not) ----------------
async function flagFor(country, width, live) {
  const flag = country && country.parts && country.parts.flag;
  const mod = await use("flag");
  if (!live()) return null;
  if (mod && typeof mod.flagSVG === "function" && flag) {
    const el = safe(() => mod.flagSVG(flag, { width }));
    if (el) { el.setAttribute("aria-hidden", "true"); el.classList.add("geo-flag"); return el; }
  }
  const colours = flag && flag.colors && typeof flag.colors === "object" ? Object.values(flag.colors).filter((c) => typeof c === "string") : [];
  return h("span", { class: "geo-dot", "aria-hidden": "true", style: `background:${colours[1] || colours[0] || "var(--accent)"}` });
}

// ---------------- World ----------------
async function drawWorld(el, live) {
  const b = band(), ctx = makeCtx(null);
  el.append(sectionTitle("The world"));
  el.append(h("div", { class: "geo-row geo-toprow" },
    h("button", { type: "button", class: "geo-btn geo-small", id: "geoChangeAge", onclick: () => go({ screen: "age" }) }, "Change my age"),
    h("button", { type: "button", class: "geo-btn geo-small", id: "geoPassportBtn", onclick: () => go({ screen: "passport" }) }, "🛂 My passport")));

  const readyCodes = arr(world.ready).map(lower).filter((c) => countryByA2(world, c));
  const startBox = h("div", { class: "geo-start" });
  el.append(startBox);
  const mapBox = h("div", { class: "geo-mapbox" });
  el.append(mapBox);

  if (ctx.home && ctx.home.entry && b >= 2) {
    el.append(h("p", { class: "geo-note geo-home" }, `Your place is in ${ctx.home.entry.name}, in ${continentName(ctx.home.entry.continent)}.`));
  }

  const conts = arr(world.continents).slice().sort((a, c) => (+c.area || 0) - (+a.area || 0));
  el.append(h("h3", { class: "geo-sub" }, "Continents"),
    h("ul", { class: "geo-list geo-continents" }, conts.map((c) => {
      const n = countriesIn(world, c.id).subregions.reduce((s, g) => s + g.countries.length, 0);
      const extra = [b >= 2 && n ? plural(n, "country", "countries") : "", b >= 3 && +c.area > 0 ? areaText(c.area, b, ctx.units) : ""].filter(Boolean).join(" · ");
      return h("li", null, h("button", { type: "button", class: "geo-bigbtn", "data-geo-continent": c.id, onclick: () => go({ screen: "continent", continent: c.id }) },
        h("b", null, c.name), extra ? h("small", null, extra) : null, h("span", { "aria-hidden": "true", class: "geo-chev" }, "›")));
    })));

  const oceans = arr(world.oceans).slice().sort((a, c) => (+c.area || 0) - (+a.area || 0));
  el.append(h("h3", { class: "geo-sub" }, "Oceans"),
    h("ul", { class: "geo-list geo-oceans" }, oceans.map((o) => {
      const card = h("div", { class: "geo-card geo-ocean-card", id: `geoOcean-${o.id}`, hidden: true });
      const btn = h("button", { type: "button", class: "geo-bigbtn geo-ocean", "aria-expanded": "false", "aria-controls": card.id, "data-geo-ocean": o.id },
        h("b", null, o.name), h("span", { "aria-hidden": "true", class: "geo-chev" }, "▾"));
      btn.addEventListener("click", () => {
        const open = btn.getAttribute("aria-expanded") !== "true";
        btn.setAttribute("aria-expanded", String(open)); card.hidden = !open;
        if (open && !card.firstChild) {
          const line = b >= 3 && +o.area > 0 ? `${o.name}: ${areaText(o.area, b, ctx.units)}.` : `${o.name}: one of the ${oceans.length} oceans on this map.`;
          card.append(h("p", null, line), b <= 2 ? readButton(line) : null);
        }
      });
      return h("li", null, btn, card);
    })));

  el.append(grownUps());

  // The "Start here" card (while one country is ready) and the map, when their modules answer.
  if (readyCodes.length) {
    const tiles = [];
    for (const c of readyCodes) {
      const country = await loadCountry(c);
      if (!live()) return;
      const entry = countryByA2(world, c);
      const flag = await flagFor(country, 64, live);
      if (!live()) return;
      tiles.push(h("button", { type: "button", class: "geo-start-tile", "data-geo-country": c, onclick: () => go({ screen: "country", iso2: c }) },
        flag, h("span", null, h("b", null, readyCodes.length === 1 ? `Start here: ${entry.name}` : entry.name), h("small", null, "Explore")),
        h("span", { "aria-hidden": "true", class: "geo-chev" }, "›")));
    }
    startBox.append(...tiles);
  }
  const map = await use("map");
  if (!live() || !map || typeof map.createMap !== "function") return;
  const m = safe(() => map.createMap(mapBox, { kind: "world", ctx, label: "World map. The continents are also in the list below." }));
  if (!m) return;
  cleanups.push(() => m.destroy && m.destroy());
  safe(() => m.onTap && m.onTap((hit) => { if (hit && hit.continent) go({ screen: "continent", continent: typeof hit.continent === "string" ? hit.continent : hit.continent.id }); }));
  if (ctx.home) safe(() => m.addMarker && m.addMarker({ id: "home", lon: ctx.home.lon, lat: ctx.home.lat, label: "You are here", kind: "home" }));
}

function grownUps() {
  const reset = h("button", { type: "button", class: "geo-btn geo-small", id: "geoStartAgain" }, "Start again");
  const note = h("p", { class: "geo-note", id: "geoStartAgainNote", "aria-live": "polite" });
  let armed = false, timer = null;
  reset.addEventListener("click", () => {
    if (!armed) {
      armed = true; note.textContent = "Tap “Start again” once more to clear the age and the stamps.";
      clearTimeout(timer); timer = setTimeout(() => { armed = false; note.textContent = ""; }, 8000);
      return;
    }
    clearTimeout(timer); armed = false;
    St.resetGeo();
    trail.length = 0; route = { screen: "age" };
    draw(true);
  });
  cleanups.push(() => clearTimeout(timer));
  return h("div", { class: "geo-grownups" },
    h("h3", { class: "geo-sub" }, "For grown-ups"),
    h("p", { class: "geo-note" }, "Geography Animals keeps only the age or grade chosen and the stamps collected, on this device. Start again clears them."),
    reset, note,
    world.src ? h("p", { class: "geo-note geo-src" }, `Where the facts come from: ${world.src}`) : null,
    world.srcNote ? h("p", { class: "geo-note geo-src" }, world.srcNote) : null);
}

// ---------------- Continent ----------------
async function drawContinent(el, live, id) {
  const cont = arr(world.continents).find((c) => c.id === id);
  if (!cont) { route = { screen: "world" }; return drawWorld(el, live); }
  const b = band(), ctx = makeCtx(null), groups = countriesIn(world, id);
  const n = groups.subregions.reduce((s, g) => s + g.countries.length, 0);
  el.append(sectionTitle(cont.name));
  if (n) el.append(h("p", { class: "geo-count" }, plural(n, "country", "countries")));
  if (groups.alsoHere.length) el.append(h("p", { class: "geo-note" }, `Partly in ${cont.name} too: ${groups.alsoHere.map((e) => e.name).join(", ")}.`));
  const mapBox = h("div", { class: "geo-mapbox" });
  el.append(mapBox);

  const readyTiles = [];
  const row = (entry) => {
    const a2 = lower(entry.a2);
    if (isReady(world, a2)) {
      const tile = h("li", { class: "geo-ready" });
      readyTiles.push([tile, entry]);
      return tile;
    }
    const card = h("div", { class: "geo-card geo-entry-card", id: `geoEntry-${a2}`, hidden: true });
    const sub = entry.status === "territory" && entry.of ? `Belongs with ${(countryByA2(world, entry.of) || {}).name || entry.of}` : "";
    const btn = h("button", { type: "button", class: "geo-row-btn", "aria-expanded": "false", "aria-controls": card.id, "data-geo-entry": a2 },
      h("span", null, entry.name, sub ? h("small", null, sub) : null), h("span", { "aria-hidden": "true", class: "geo-chev" }, "▾"));
    btn.addEventListener("click", () => {
      const open = btn.getAttribute("aria-expanded") !== "true";
      btn.setAttribute("aria-expanded", String(open)); card.hidden = !open;
      if (open && !card.firstChild) card.append(entryCard(entry, b, ctx.units));
    });
    return h("li", null, btn, card);
  };
  for (const g of groups.subregions) el.append(h("h3", { class: "geo-sub" }, g.name), h("ul", { class: "geo-list geo-countries" }, g.countries.map(row)));
  if (groups.territories.length) el.append(h("h3", { class: "geo-sub" }, "Territories"), h("ul", { class: "geo-list geo-territories" }, groups.territories.map(row)));
  if (groups.others.length) el.append(h("h3", { class: "geo-sub" }, "Other places"), h("ul", { class: "geo-list geo-others" }, groups.others.map(row)));

  for (const [li, entry] of readyTiles) {
    const a2 = lower(entry.a2);
    const country = await loadCountry(a2);
    if (!live()) return;
    const flag = await flagFor(country, 72, live);
    if (!live()) return;
    li.append(h("button", { type: "button", class: "geo-country-tile", "data-geo-country": a2, onclick: () => go({ screen: "country", iso2: a2 }) },
      flag, h("span", null, h("b", null, entry.name), h("small", null, "Explore")), h("span", { "aria-hidden": "true", class: "geo-chev" }, "›")));
  }
  const map = await use("map");
  if (!live() || !map || typeof map.createMap !== "function") return;
  const m = safe(() => map.createMap(mapBox, { kind: "continent", ctx, continent: id, label: `Map of ${cont.name}. The countries are also in the list below.` }));
  if (m) cleanups.push(() => m.destroy && m.destroy());
}

// ---------------- The small fact card for a place without its own page (only from world.json) ----------------
function entryCard(entry, b, units) {
  const rows = [], said = [];
  // Band 1 hears the notes on a tap; when the device cannot read aloud they are printed instead (spec 4.1).
  const printNotes = b >= 2 || !safe(() => canSpeak(), false);
  const add = (label, value, note) => {
    if (!value) return;
    rows.push(h("div", { class: "geo-fact-row" }, h("dt", null, label), h("dd", null, value, note && printNotes ? h("small", { class: "geo-fact-note" }, note) : null)));
    said.push(`${label}: ${value}.`);
    if (note) said.push(note);
  };
  const ownerName = entry.of ? (countryByA2(world, entry.of) || {}).name || entry.of : "";
  if (entry.status === "territory" && ownerName) add("Belongs with", ownerName);
  add("Capital", entry.capital, entry.capitalNote);
  const spans = arr(entry.spans).filter((c) => c !== entry.continent).map(continentName).filter(Boolean);
  add("Continent", [continentName(entry.continent), ...spans].filter(Boolean).join(" and "));
  add(arr(entry.languages).length === 1 ? "Language" : "Languages", arr(entry.languages).join(", "), entry.languageNote);
  if (b >= 2) add("Money", entry.currency && entry.currency.name);
  add("Area", areaText(entry.area, b, units));
  add("People", popText(entry, b));
  const note = typeof entry.note === "string" && entry.note ? entry.note : "";
  if (note) said.push(note);
  const coming = isCountry(entry) ? "More about this country is coming." : "More about this place is coming.";
  said.push(coming);
  // Band 1: the notes are read aloud on a tap, not printed in full (printed when the device cannot read aloud).
  const reader = b <= 2 ? readButton(`${entry.name}. ${said.join(" ")}`) : null;
  const printNote = note && (b >= 2 || !reader);
  return h("div", { class: "geo-entry", "data-a2": entry.a2 },
    h("h4", { class: "geo-entry-name" }, entry.name),
    h("dl", { class: "geo-facts" }, rows),
    printNote ? h("p", { class: "geo-entry-note" }, note) : null,
    h("p", { class: "geo-note" }, coming),
    reader);
}

// ---------------- Country (country.js when it is there) ----------------
function bandButtons(onChange) {
  const b = band();
  const easier = h("button", { type: "button", class: "geo-btn geo-small", id: "geoEasier", disabled: b <= 1 }, "Easier words");
  const more = h("button", { type: "button", class: "geo-btn geo-small", id: "geoMore", disabled: b >= 4 }, "More detail");
  const move = async (by, id) => { St.nudgeBand(by); await onChange(); const again = $(id); if (again && !again.disabled) again.focus(); else { const t = screenEl().querySelector(".geo-title"); if (t) t.focus(); } announce(by < 0 ? "Easier words." : "More detail."); };
  easier.addEventListener("click", () => move(-1, "geoEasier"));
  more.addEventListener("click", () => move(1, "geoMore"));
  return h("div", { class: "geo-row geo-bandbtns", role: "group", "aria-label": "How much to read" }, easier, more);
}

function available(f, ctx) {
  if (!f) return false;
  if ((f.minBand || 1) > ctx.band) return false;
  if (typeof f.available !== "function") return true;
  return !!safe(() => f.available(ctx), false);
}

async function drawCountry(el, live, iso2) {
  const code = lower(iso2), entry = countryByA2(world, code);
  const country = await loadCountry(code);
  if (!live()) return;
  if (!country) {
    el.append(sectionTitle(entry ? entry.name : "Not ready yet"), h("p", { class: "geo-note" }, "This page is not ready yet."));
    if (entry) el.append(h("div", { class: "geo-card" }, entryCard(entry, band(), makeCtx(null).units)));
    return;
  }
  St.setStampNeed(code, country.stamp && country.stamp.need);
  const ctx = makeCtx(country);
  const mod = await use("country");
  if (!live()) return;
  if (mod && typeof mod.mountCountry === "function") {
    countryModule = true;
    const box = h("div", { class: "geo-country-box" });
    el.append(box);
    const u = mod.mountCountry(box, ctx);
    if (typeof u === "function") cleanups.push(u);
    // country.js draws its own heading; make sure there is something to focus.
    if (!el.querySelector(".geo-title")) { const t = box.querySelector("h2, h1"); if (t) { t.classList.add("geo-title"); if (!t.hasAttribute("tabindex")) t.setAttribute("tabindex", "-1"); } }
    return;
  }
  // No country.js: a plain page with the parts as buttons.
  const title = sectionTitle(country.name || (entry && entry.name) || code.toUpperCase());
  if (country.nameLocal && country.nameLocal !== country.name) title.append(" ", h("span", { class: "geo-local", lang: country.nameLocalLang || null }, `(${country.nameLocal})`));
  el.append(title, bandButtons(() => draw(false)));
  const parts = PART_FILES.map(partModule).filter((p) => available(p, ctx));   // read live, so parts added by hand (tests) show
  const seen = St.seenParts(code);
  if (parts.length) {
    el.append(h("ul", { class: "geo-list geo-parts" }, parts.map((p) => h("li", null,
      h("button", { type: "button", class: "geo-bigbtn", "data-geo-part": p.id, onclick: () => ctx.openPart(p.id) },
        pic(p.icon, 40), h("b", null, partTitle(country, p.id)), seen.includes(p.id) ? h("small", null, "Explored") : null,
        h("span", { "aria-hidden": "true", class: "geo-chev" }, "›"))))));
  } else {
    el.append(h("p", { class: "geo-note" }, "The pages for this country are on their way."));
  }
  if (entry) el.append(h("div", { class: "geo-card" }, entryCard({ ...entry }, band(), ctx.units)));
  if (St.hasStamp(code)) el.append(h("p", { class: "geo-note" }, "Its stamp is in your passport."));
}

// ---------------- A part or an activity on its own screen ----------------
async function countryFor(iso2, live) {
  const country = await loadCountry(iso2);
  return live() ? country : null;
}

async function drawPart(el, live, iso2, id) {
  const country = await countryFor(iso2, live);
  if (!live()) return;
  const mod = partModule(id);
  if (!country || !mod) { el.append(sectionTitle("This part is not ready yet"), h("button", { type: "button", class: "geo-btn", onclick: back }, "Back")); return; }
  St.setStampNeed(iso2, country.stamp && country.stamp.need);
  const ctx = makeCtx(country);
  el.append(sectionTitle(partTitle(country, id)), bandButtons(() => draw(false)));
  const box = h("div", { class: "geo-part-box", "data-part": id });
  el.append(box);
  const u = mod.mount(box, ctx);
  if (typeof u === "function") cleanups.push(u);

  // Activities that hang from this part, and its gentle quiz.
  const acts = arr(ACTS_OF[id]).map(actModule).filter((a) => available(a, ctx));
  const tools = h("div", { class: "geo-acts" });
  for (const a of acts) {
    tools.append(h("button", { type: "button", class: "geo-bigbtn", "data-geo-act": a.id, onclick: () => ctx.openAct(a.id) },
      pic(a.icon, 40), h("b", null, a.title || a.id), h("span", { "aria-hidden": "true", class: "geo-chev" }, "›")));
  }
  el.append(tools);
  const items = ctx.quizFor(id);
  if (items.length) {
    const quiz = await use("quiz");
    if (!live()) return;
    if (quiz && typeof quiz.runQuiz === "function") {
      const qbox = h("div", { class: "geo-quiz-box" });
      const start = h("button", { type: "button", class: "geo-bigbtn", "data-geo-quiz": id }, pic("emoji:❓", 40), h("b", null, "Gentle quiz"));
      start.addEventListener("click", () => {
        start.hidden = true;
        const stop = safe(() => quiz.runQuiz(qbox, ctx, items, { title: partTitle(country, id), onDone: () => ctx.seen(id) }));
        if (typeof stop === "function") cleanups.push(stop);
      });
      el.append(start, qbox);
    }
  }
  // Scrolled to the end: the part counts as explored.
  const end = h("div", { class: "geo-end", "aria-hidden": "true" });
  el.append(end);
  if (typeof IntersectionObserver === "function") {
    const io = new IntersectionObserver((list) => { if (list.some((x) => x.isIntersecting)) { io.disconnect(); ctx.seen(id); } });
    io.observe(end);
    cleanups.push(() => io.disconnect());
  }
}

async function drawAct(el, live, iso2, id, arg) {
  const country = await countryFor(iso2, live);
  if (!live()) return;
  const mod = actModule(id);
  const p = route.part || partOfAct(id);
  const backLabel = `Back to ${p ? partTitle(country, p) : country ? country.name : "the world"}`;
  el.append(h("button", { type: "button", class: "geo-btn geo-small geo-backto", onclick: back }, backLabel));
  if (!country || !mod) { el.append(sectionTitle("This activity is not ready yet")); return; }
  St.setStampNeed(iso2, country.stamp && country.stamp.need);
  const ctx = makeCtx(country);
  ctx.arg = arg ?? null;
  el.append(sectionTitle(mod.title || id));
  const box = h("div", { class: "geo-act-box", "data-act": id });
  el.append(box);
  const u = mod.mount(box, ctx);
  if (typeof u === "function") cleanups.push(u);
}

// ---------------- Passport ----------------
const dayWords = (day) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day || "");
  if (!m) return "";
  return safe(() => new Intl.DateTimeFormat("en-US", { day: "numeric", month: "long", year: "numeric" }).format(new Date(+m[1], +m[2] - 1, +m[3])), day);
};

let stampNo = 0;
function stampFallback(name, day, spec) {
  const id = `geoStampArc${++stampNo}`;
  const drawing = svg("svg", { viewBox: "0 0 120 120", width: 120, height: 120, class: "geo-stamp-svg", "aria-hidden": "true" },
    svg("circle", { cx: 60, cy: 60, r: 56, fill: "none", stroke: "currentColor", "stroke-width": 3 }),
    svg("circle", { cx: 60, cy: 60, r: 45, fill: "none", stroke: "currentColor", "stroke-width": 1.5, "stroke-dasharray": "3 3" }),
    svg("path", { id, d: "M 14 60 A 46 46 0 0 1 106 60", fill: "none" }),
    svg("text", { class: "geo-stamp-name", "font-size": 12, "text-anchor": "middle" }, svg("textPath", { href: `#${id}`, startOffset: "50%" }, String(name).toUpperCase())),
    svg("text", { x: 60, y: 96, "font-size": 9, "text-anchor": "middle" }, day || ""));
  return h("div", { class: "geo-stamp-fallback" }, drawing, h("span", { class: "geo-stamp-pic" }, pic(spec || "emoji:🌍", 40)));
}

async function drawPassport(el, live) {
  el.append(sectionTitle("My passport"));
  const list = St.stamps();
  if (!list.length) { el.append(h("p", { class: "geo-note" }, "When you explore a country, its stamp is kept here.")); return; }
  const ul = h("ul", { class: "geo-stamps" });
  el.append(ul);
  const countryMod = await use("country");
  if (!live()) return;
  for (const s of list) {
    const country = await loadCountry(s.iso2);
    if (!live()) return;
    const entry = countryByA2(world, s.iso2);
    const name = (country && country.name) || (entry && entry.name) || s.iso2.toUpperCase();
    let drawing = null;
    if (country && countryMod && typeof countryMod.stampSVG === "function") drawing = safe(() => countryMod.stampSVG(country, s.day, 120));
    if (drawing) drawing.setAttribute("aria-hidden", "true");
    else drawing = stampFallback(name, s.day, country && country.stamp && country.stamp.pic);
    ul.append(h("li", { class: "geo-stamp", "data-iso2": s.iso2 }, drawing,
      h("p", null, h("b", null, name), h("small", null, `Collected ${dayWords(s.day)}`))));
  }
}
