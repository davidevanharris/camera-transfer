// Weather Frog for the web: boot, tabs, places, settings and events.
import { movementChoice, movementValues, movementAnnouncement, showMovement } from "./movement-choice.js";
import { startScene, sendTo, setArtStyle } from "./scene.js";
import { ART_STYLES, artStyle } from "./artstyles.js";
import { initGate } from "./gate.js";
import { initDiary, renderDiary } from "./diary.js";
import { backOnline, wantsRetry } from "./auto-retry.js";
import { initPretend } from "./pretend-weather.js";
import { S, persist, currentPlace, currentWeather, CARD_KEYS } from "./state.js";
import { $, esc, ago, deg, fmtTime, fmtWeekday, localDay, store } from "./util.js";
import { ANIMALS, LANDSCAPES, animalById, spriteStyle } from "./animals.js";
import { loadWeather, searchPlaces, sampleWeather, cached, MOODS } from "./data.js";
import { condTitle, condIcon, verdict, nowOf, todayIndex } from "./brain.js";
import { renderScene, renderBody, renderSkeleton, toggleDays, daySheet, alertSheet, stripLength, startParticles, renderWear, applyOrder, sceneMood, CARD_NAMES } from "./forecast.js";
import { renderPlan, openDetail, closeDetail, toggleFav, detailId, toggleShowAll, setLeaving, customForm, readCustomForm, addCustom, deleteCustom } from "./plan.js";
import { setCustom } from "./planner.js";
import { metIds } from "./animalcard.js";
import { initAlbum, renderAlbum, albumClick } from "./album.js";
import { glossClick } from "./glossary.js";
import { learnSheet, wirePhotos } from "./learn.js";
import { initRadar, showRadar, stopRadar, radarUnitsChanged, radarStillChanged } from "./radar.js";
import { initLanguage, showLanguage } from "./language.js";
import { initGeo, showGeo, geoBackTarget, geoBack } from "./geo/hub.js";   // Geography Animals (docs/geography-animals-spec.md)
import "./voice-ui.js";   // Settings: the "Animal sounds" switch and the recording credits (draws itself)

const announcer = document.createElement("div");
announcer.className = "sr"; announcer.setAttribute("aria-live", "polite"); announcer.id = "announce";
document.body.appendChild(announcer);
function announce(text) { announcer.textContent = ""; setTimeout(() => { announcer.textContent = text; }, 30); }
const LOC_NOTE = $("locNote").textContent; // the usual words under "Use my location", put back after a try that works

// ---------------- Rendering ----------------
function render() {
  const w = currentWeather(), place = currentPlace();
  const welcome = !S.demo && !place;
  $("welcome").hidden = !welcome;
  $("forecastBody").hidden = welcome;
  if (welcome) renderWelcome();
  renderScene(w);
  if (w) renderBody(w); else if (place) renderSkeleton();
  renderStatus(w);
  renderPlan(w);
  renderPlaces();
  renderDiary();
  if (S.demo) renderDemo();
}

let locMessage = "";
// First run (once): what the app does, then the two ways to start. After that, a plain "No place yet".
const firstRun = () => !store.get("wf-welcomed", false);
function renderWelcome() {
  const first = firstRun();
  $("welcome").innerHTML = `<section class="welcome${first ? " first" : ""}" aria-labelledby="h-welcome">` +
    (first ? `<h2 id="h-welcome">Welcome to Weather Frog</h2><ul class="wlines">
      <li><span aria-hidden="true">🐸</span>The weather, in a real wild place with its animals. A new place every day.</li>
      <li><span aria-hidden="true">🗓️</span>The best times for things to do outside.</li>
      <li><span aria-hidden="true">🐼</span>Meet animals that need our help, and find out why.</li>
      <li><span aria-hidden="true">🔒</span>Free weather data. No accounts, ads or tracking.</li></ul>
`
    : `<h2 id="h-welcome">No place yet</h2>
    <p>Use your location, or add a place to see its weather. Your location goes only to the weather services, to get the forecast. It stays on this device.</p>`) +
    `${locMessage ? `<p role="alert"><b>${esc(locMessage)}</b></p>` : ""}
    <div class="btns"><button type="button" class="btn" data-action="locate">Use my location</button><button type="button" class="btn alt" data-action="search">Search for a place</button></div>` +
    (first ? `<p class="small">If you use your location, it goes only to the weather services, to get your forecast. It stays on this device.</p>` : "") + `</section>`;
}

function renderStatus(w) {
  const place = currentPlace(), out = [];
  const retry = '<button type="button" class="chip-dark" data-action="retry">Try again</button>';
  if (S.demo) out.push('<div class="banner"><p>Design demo: sample data, not a live forecast.</p></div>');
  else if (place && S.loading.has(place.id) && w) out.push(`<div class="banner"><p>Updating…</p></div>`);
  if (w && !S.demo && !S.loading.has(place && place.id)) {
    // Only after an update has failed (a saved copy shown while loading has no error).
    if (w.errors.forecast && w.source === "cache") out.push(`<div class="banner warn"><p>No internet. This is the forecast from ${esc(savedWhen(w))}.</p>${retry}</div>`);
    else if (w.errors.forecast && w.source === "sample") out.push(`<div class="banner warn"><p>Couldn't get the forecast. Check the internet, then try again. Showing pretend weather for now, not a real forecast.</p>${retry}</div>`);
    else {
      const miss = [];
      if (w.errors.air) miss.push("air quality and pollen");
      if (w.errors.alerts) miss.push("weather alerts");
      if (miss.length) out.push(`<div class="banner"><p>Couldn't load ${miss.join(" or ")}.${w.errors.alerts ? " Check your local weather service for warnings." : ""}</p>${retry}</div>`);
    }
  }
  $("status").innerHTML = out.join("");
}

// "today at 3:04 PM" or "Thursday at 3:04 PM", in the place's own time.
function savedWhen(w) {
  const day = localDay(w.fetchedAt, w.offset) === localDay(Date.now(), w.offset) ? "today" : fmtWeekday(w.fetchedAt, w.offset);
  return `${day} at ${fmtTime(w.fetchedAt, w.offset)}`;
}

function renderDemo() {
  $("demoBar").hidden = false;
  $("moodChips").innerHTML = Object.keys(MOODS).map((k) => `<button type="button" class="chip" data-mood="${k}" aria-pressed="${k === S.demoMood}">${MOODS[k].label}</button>`).join("");
  const d = new Date(Date.now() + S.demoOffset * 3600e3), h = d.getHours();
  $("hourLabel").textContent = (S.demoOffset === 0 ? "Now, " : d.toLocaleDateString("en-US", { weekday: "short" }) + " ") + ((h % 12) || 12) + (h < 12 ? " AM" : " PM");
}

// ---------------- Loading ----------------
// The saved forecast is named from where the place is and the units, not from its id: "My location" keeps one id
// wherever the device goes, and a saved forecast for the last town must never be shown under the new town's name.
const cacheSpot = (p, units) => ({ ...p, id: `${p.lat.toFixed(2)}_${p.lon.toFixed(2)}-${units}` });
function saved(p, units = S.units) {
  const w = cached(cacheSpot(p, units));
  return w ? { ...w, place: p } : null;
}
async function fetchWeather(p, units) {
  const w = await loadWeather(cacheSpot(p, units), units);
  return { ...w, place: p };
}
// False when the units changed, or the place moved or was removed, while its forecast loaded: the answer is dropped.
const stillWanted = (p, units) => S.units === units && S.places.some((x) => x.id === p.id && x.lat === p.lat && x.lon === p.lon);
// Saved copies from before they were named by place (wf-cache:<id>) are never read again.
try { Object.keys(localStorage).filter((k) => k.startsWith("wf-cache:") && !/^wf-cache:-?[\d.]+_-?[\d.]+-(metric|imperial)$/.test(k)).forEach((k) => localStorage.removeItem(k)); } catch (e) { /* ignore */ }

const generation = new Map(); // place id -> number of the latest refresh, so an older answer never wins
async function refresh(place = currentPlace()) {
  if (S.demo) { S.weather.set("sample", sampleWeather({ mood: S.demoMood, units: S.units, place: currentPlace() })); render(); return; }
  if (!place) { render(); return; }
  if (!S.weather.has(place.id)) {
    const old = saved(place);
    if (old) S.weather.set(place.id, { ...old, source: "cache", errors: {} });
  }
  const units = S.units, g = (generation.get(place.id) || 0) + 1;
  generation.set(place.id, g);
  S.loading.add(place.id);
  if (place === currentPlace()) render();
  const w = await fetchWeather(place, units);
  if (generation.get(place.id) !== g) return; // a newer refresh for this place is under way
  S.loading.delete(place.id);
  if (!stillWanted(place, units)) { render(); return; }
  S.weather.set(place.id, w);
  if (place.id === (currentPlace() || {}).id) {
    render();
    announce(w.errors.forecast ? (w.source === "cache" ? "Showing a saved forecast." : "Showing pretend weather for now, not a real forecast.") : `Forecast updated for ${place.name}. ${verdict(w, nowOf(w))}`);
  }
}

function selectPlace(i) {
  if (i < 0 || i >= S.places.length) return;
  S.sel = i; S.preview = null; persist();
  render();
  const p = currentPlace(), w = currentWeather();
  if (!w || w.source !== "live" || Date.now() - w.fetchedAt > 15 * 60e3) refresh(p);
  else announce(`${p.name}. ${verdict(w, nowOf(w))}`);
}

// ---------------- Tabs ----------------
const TABS = ["forecast", "plan", "radar", "places"];
const SCREENS = TABS.concat("settings", "language", "album", "geo"); // Language Animals is a screen opened from Forecast, not a tab
function showTab(name, focusTab) {
  S.tab = name;
  const tabName = name === "settings" ? "places" : name === "language" || name === "album" || name === "geo" ? "forecast" : name;
  document.body.classList.toggle("on-forecast", name === "forecast");
  document.body.classList.toggle("on-plain", name !== "forecast");
  document.querySelectorAll('[role="tab"]').forEach((b) => {
    const on = b.dataset.tab === tabName;
    b.setAttribute("aria-selected", String(on)); b.tabIndex = on ? 0 : -1;
    if (on && focusTab) b.focus();
  });
  SCREENS.forEach((t) => { const s = $("tab-" + t), on = t === name; s.classList.toggle("on", on); s.hidden = !on; });
  if (name === "radar") { const w = currentWeather(); showRadar(currentPlace(), w ? w.offset : 0); } else stopRadar();
  if (name === "forecast") requestAnimationFrame(() => renderScene(currentWeather()));
  if (name === "settings") renderSettings();
  if (name === "album") renderAlbum();
  if (name === "language") showLanguage();
  if (name === "geo") showGeo();
  if (name === "places") { renderPlaces(); loadOthers(); }
  window.scrollTo(0, 0);
}

// ---------------- Places ----------------
function renderPlaces() {
  const list = $("placeList");
  if (!S.places.length) list.innerHTML = '<li><p class="empty">No saved places yet. Use your location or search above.</p></li>';
  else list.innerHTML = S.places.map((p, i) => {
    const w = S.weather.get(p.id) || saved(p);
    const info = w && w.source !== "sample" ? `${condIcon(w.current.code, w.current.isDay)} ${deg(w.current.temp)}` : "";
    const sub = i === S.sel ? "Showing now" : p.region || (p.id === "here" ? "Where you are" : "");
    const line = [info, sub].filter(Boolean).join(". ");
    return `<li><div class="placeitem"><button type="button" class="row" data-sel="${i}" aria-current="${i === S.sel}"><span class="grow"><b>${esc(p.name)}</b><small>${esc(line)}</small></span><span class="check" aria-hidden="true">${i === S.sel ? "✓" : ""}</span></button>` +
      `<button type="button" class="iconbtn" data-up="${i}" aria-label="Move ${esc(p.name)} up" ${i === 0 ? "disabled" : ""}>▲</button>` +
      `<button type="button" class="iconbtn" data-down="${i}" aria-label="Move ${esc(p.name)} down" ${i === S.places.length - 1 ? "disabled" : ""}>▼</button>` +
      `<button type="button" class="iconbtn del" data-del="${i}" aria-label="Remove ${esc(p.name)}">Remove</button></div></li>`;
  }).join("");
  renderRightNow();
  renderCompareForm();
}

// ---------------- Right now, every saved place ----------------
const fresh = (w) => w && w.source === "live" && Date.now() - w.fetchedAt < 30 * 60e3;
const inflight = new Set();
function renderRightNow() {
  const box = $("rightNow");
  if (!S.places.length) { box.innerHTML = '<p class="empty">Saved places show here side by side.</p>'; return; }
  const rows = S.places.map((p) => {
    const w = S.weather.get(p.id) || saved(p);
    if (!w || w.source === "sample") return `<tr><th scope="row">${esc(p.name)}</th><td colspan="2" class="muted">${inflight.has(p.id) || S.loading.has(p.id) ? "Loading…" : "Not available"}</td></tr>`;
    const now = nowOf(w), t = w.daily[todayIndex(w, now)] || {}, old = !fresh(w) && w.source !== "live";
    const cond = condTitle(w.current.code, w.current.isDay);
    return `<tr><th scope="row">${esc(p.name)}${old ? `<small>Saved ${esc(ago(w.fetchedAt, Date.now()))}</small>` : ""}</th>` +
      `<td><span class="rnt">${deg(w.current.temp)}</span> <span aria-hidden="true">${condIcon(w.current.code, w.current.isDay)}</span> ${esc(cond)}</td>` +
      `<td class="num">${t.pop == null ? "–" : Math.round(t.pop) + "%"}</td></tr>`;
  }).join("");
  box.innerHTML = `<table class="rn"><caption class="sr">Weather right now in your saved places</caption><thead><tr><th scope="col">Place</th><th scope="col">Now</th><th scope="col" class="num">Rain today</th></tr></thead><tbody>${rows}</tbody></table>` +
    (S.places.length === 1 ? '<p class="empty">Add more places to compare them here.</p>' : "");
}
// Loads saved places that have no fresh forecast, a few at a time, while Places is open.
async function loadOthers() {
  const todo = S.places.filter((p) => !fresh(S.weather.get(p.id)) && !inflight.has(p.id) && !S.loading.has(p.id));
  if (!todo.length) return;
  todo.forEach((p) => inflight.add(p.id));
  renderRightNow();
  const one = async (p) => {
    const units = S.units, w = await fetchWeather(p, units);
    inflight.delete(p.id);
    if (!stillWanted(p, units)) return;
    // Never put sample weather in this table: without a real or saved forecast the row says "Not available".
    if (w.source !== "sample") S.weather.set(p.id, w);
    if (S.tab === "places") renderPlaces();
  };
  for (let i = 0; i < todo.length; i += 3) await Promise.all(todo.slice(i, i + 3).map(one));
}

function addPlace(p) {
  let i = S.places.findIndex((x) => x.id === p.id || (Math.abs(x.lat - p.lat) < 0.01 && Math.abs(x.lon - p.lon) < 0.01 && x.id !== "here"));
  if (i < 0) { S.places.push(p); i = S.places.length - 1; }
  persist();
  $("searchResults").innerHTML = ""; $("searchInput").value = "";
  announce(`Added ${p.name}.`);
  selectPlace(i);
  showTab("forecast");
}

function locate() {
  const set = (m) => { locMessage = m; $("locNote").innerHTML = esc(m); $("locNote").classList.add("err"); render(); announce(m); };
  if (!("geolocation" in navigator)) { set("This browser can't share your location. You can search for a place instead."); return; }
  const buttons = (off) => document.querySelectorAll('[data-action="locate"]').forEach((b) => { b.disabled = off; });
  $("useLocation").disabled = true; buttons(true);
  $("locNote").textContent = "Finding where you are…"; $("locNote").classList.remove("err");
  announce("Finding where you are…");
  navigator.geolocation.getCurrentPosition((pos) => {
    $("useLocation").disabled = false; buttons(false); locMessage = "";
    $("locNote").textContent = LOC_NOTE; $("locNote").classList.remove("err");
    // Two decimals (about 1 km) is plenty for a forecast, and matches the watch.
    const p = { id: "here", name: "My location", region: "Where you are", lat: +pos.coords.latitude.toFixed(2), lon: +pos.coords.longitude.toFixed(2), cc: "" };
    const i = S.places.findIndex((x) => x.id === "here");
    if (i >= 0) S.places[i] = p; else S.places.unshift(p);
    S.weather.delete("here");
    persist();
    selectPlace(S.places.findIndex((x) => x.id === "here"));
    showTab("forecast");
  }, (err) => {
    $("useLocation").disabled = false; buttons(false);
    set(err && err.code === 1 ? "Location is turned off for Weather Frog. You can search for a place instead. Or ask a grown-up to turn on location in the browser settings." : "Couldn't find your location just now. Try again, or search for a place.");
  }, { timeout: 15000, maximumAge: 10 * 60e3 });
}

let lastResults = [], searchNo = 0;
async function doSearch(q) {
  const out = $("searchResults"), mine = ++searchNo; // only the latest search may write its answer
  q = q.trim();
  if (q.length < 2) { lastResults = []; out.innerHTML = '<p class="groupfoot">Type at least two letters.</p>'; return; }
  out.innerHTML = '<p class="groupfoot">Searching…</p>';
  let found;
  try {
    found = await searchPlaces(q);
  } catch (e) {
    if (mine !== searchNo) return;
    lastResults = [];
    out.innerHTML = `<p class="groupfoot err">Can't search right now. Check your internet connection.</p>`; return;
  }
  if (mine !== searchNo) return;
  lastResults = found;
  if (!lastResults.length) { out.innerHTML = `<p class="groupfoot">No places match "${esc(q)}". Check the spelling or try a nearby town.</p>`; return; }
  out.innerHTML = `<ul class="group list" aria-label="Search results">${lastResults.map((r, i) => `<li><button type="button" class="row" data-add="${i}"><span class="grow"><b>${esc(r.name)}</b><small>${esc(r.region)}</small></span><span aria-hidden="true">＋</span><span class="sr">Add</span></button></li>`).join("")}</ul>`;
}

// ---------------- Compare two places ----------------
function renderCompareForm() {
  const box = $("compare");
  if (S.places.length < 2) { box.innerHTML = '<p class="empty">Save two places to compare them side by side.</p>'; return; }
  const opts = (sel) => S.places.map((p, i) => `<option value="${i}" ${i === sel ? "selected" : ""}>${esc(p.name)}</option>`).join("");
  const a = Math.min(S.sel, S.places.length - 1), b = a === 0 ? 1 : 0;
  const keep = box.querySelector("#cmpOut");
  box.innerHTML = `<div class="cmpform"><label class="sr" for="cmpA">First place</label><select id="cmpA">${opts(a)}</select><label class="sr" for="cmpB">Second place</label><select id="cmpB">${opts(b)}</select><button type="button" class="btn" id="cmpGo">Compare</button></div><div id="cmpOut" aria-live="polite"></div>`;
  if (keep && keep.innerHTML) $("cmpOut").innerHTML = keep.innerHTML;
}
async function doCompare() {
  const ia = +$("cmpA").value, ib = +$("cmpB").value, out = $("cmpOut");
  if (ia === ib) { out.innerHTML = '<p class="empty">Pick two different places.</p>'; return; }
  out.innerHTML = '<p class="empty">Getting both forecasts…</p>';
  const get = async (p) => { const w = S.weather.get(p.id); if (w && w.source === "live" && Date.now() - w.fetchedAt < 30 * 60e3) return w; const units = S.units, n = await fetchWeather(p, units); if (stillWanted(p, units) && n.source !== "sample") S.weather.set(p.id, n); return n; };
  const [A, B] = await Promise.all([get(S.places[ia]), get(S.places[ib])]);
  // Never show sample weather under a real place name.
  const bad = [[A, ia], [B, ib]].filter(([w]) => w.source === "sample").map(([, i]) => (S.places[i] || {}).name || "that place");
  if (bad.length) { out.innerHTML = `<p class="empty err">Couldn't get the forecast for ${esc(bad.join(" and "))}. Check the internet, then try again.</p>`; return; }
  const col = (w) => {
    const now = nowOf(w), t = w.daily[todayIndex(w, now)] || {};
    return [condTitle(w.current.code, w.current.isDay) + ", " + deg(w.current.temp), deg(w.current.feels), `${deg(t.hi)} / ${deg(t.lo)}`, t.pop == null ? "–" : Math.round(t.pop) + "%",
      w.current.wind == null ? "–" : Math.round(w.current.wind) + (w.units === "metric" ? " km/h" : " mph"), verdict(w, now) + (w.source === "cache" ? " (saved forecast)" : "")];
  };
  const ca = col(A), cb = col(B), labels = ["Now", "Feels like", "High / low today", "Rain chance today", "Wind", "In a sentence"];
  out.innerHTML = `<table class="cmp"><caption class="sr">Comparison</caption><thead><tr><td></td><th scope="col">${esc(S.places[ia].name)}</th><th scope="col">${esc(S.places[ib].name)}</th></tr></thead><tbody>${labels.map((l, i) => `<tr><th scope="row">${l}</th><td>${esc(ca[i])}</td><td>${esc(cb[i])}</td></tr>`).join("")}</tbody></table>`;
}

// ---------------- Settings ----------------
function applyCalm() { document.documentElement.classList.toggle("calm", S.calm); }
function renderSettings() {
  if (!$("artStyle").options.length) $("artStyle").innerHTML = ART_STYLES.map((s) => `<option value="${s.id}">${s.name}</option>`).join("");
  $("artStyle").value = artStyle(S.art).id; $("artAbout").textContent = artStyle(S.art).about;
  showMovement(document, S.calm, S.speed);
  $("unitList").innerHTML = [["imperial", "°F, mph, inches"], ["metric", "°C, km/h, mm"]].map(([v, l]) =>
    `<label class="row"><input type="radio" name="units" value="${v}" ${S.units === v ? "checked" : ""} style="width:22px;height:22px;accent-color:var(--accent)"><span class="grow">${l}</span></label>`).join("");
  renderOrder();
  renderLibrary();
}
function renderOrder() {
  const n = S.order.length;
  $("orderList").innerHTML = S.order.map((k, i) => `<li><div class="placeitem"><span class="row grow">${esc(CARD_NAMES[k])}</span>` +
    `<button type="button" class="iconbtn" data-oup="${i}" aria-label="Move ${esc(CARD_NAMES[k])} up" ${i === 0 ? "disabled" : ""}>▲</button>` +
    `<button type="button" class="iconbtn" data-odown="${i}" aria-label="Move ${esc(CARD_NAMES[k])} down" ${i === n - 1 ? "disabled" : ""}>▼</button></div></li>`).join("");
  $("orderReset").hidden = S.order.join() === CARD_KEYS.join();
}
function moveCard(i, j) {
  const o = S.order; if (j < 0 || j >= o.length) return;
  [o[i], o[j]] = [o[j], o[i]];
  persist(); renderOrder(); applyOrder();
  announce(`Moved ${CARD_NAMES[o[j]]} ${j < i ? "up" : "down"}. Now ${j + 1} of ${o.length}.`);
}
function renderLibrary() {
  const met = metIds();
  $("metCount").textContent = `You've met ${ANIMALS.filter((s) => met.has(s.id)).length} of ${ANIMALS.length} animals on this device. A check mark shows the animals you have met.`;
  // Grouped by the wild place they live in.
  $("library").innerHTML = LANDSCAPES.map((l) => {
    const members = l.animals.map(animalById).filter(Boolean);
    return `<h2 class="grouphead">${esc(l.title)}</h2><ul class="group list">${members.map((s) => { const m = met.has(s.id); return `<li><button type="button" class="row" data-animal="${s.id}" aria-haspopup="dialog" aria-label="${esc(s.common)}, ${esc(s.latin)}${m ? ", met" : ""}"><span class="thumb" style="${spriteStyle(s, 0)}" aria-hidden="true"></span><span class="grow">${esc(s.common)}<small><i>${esc(s.latin)}</i></small></span><span class="met${m ? "" : " no"}" aria-hidden="true">${m ? "✓" : ""}</span></button></li>`; }).join("")}</ul>`;
  }).join("");
}

// ---------------- Sheet ----------------
let opener = null; // [selector, fallback selector] to put focus back when the sheet closes
function openSheet({ title, body, kind }, back = null) {
  opener = back;
  $("sheetTitle").textContent = title; $("sheetBody").innerHTML = body;
  const d = $("sheet");
  d.classList.toggle("learnsheet", kind === "learn");
  if (kind === "learn") wirePhotos($("sheetBody"));
  if (typeof d.showModal === "function") d.showModal(); else d.setAttribute("open", "");
  $("sheetBody").scrollTop = 0;
}

// ---------------- Hourly strip preview ----------------
function setPreview(i) {
  const n = stripLength();
  if (i == null || i <= 0 || i >= n) i = null;
  if (S.preview === i) return;
  S.preview = i;
  renderScene(currentWeather());
  renderWear(currentWeather());
  document.querySelectorAll("#strip .hour").forEach((b) => { const on = +b.dataset.i === (i ?? 0); b.setAttribute("aria-pressed", String(on)); b.tabIndex = on ? 0 : -1; });
  const chart = $("chart");
  if (chart) {
    let sel = chart.querySelector(".sel");
    if (i == null) { if (sel) sel.remove(); }
    else {
      if (!sel) { sel = document.createElementNS("http://www.w3.org/2000/svg", "rect"); sel.setAttribute("class", "sel"); sel.setAttribute("rx", "8"); sel.setAttribute("y", "0"); sel.setAttribute("height", chart.getAttribute("height")); sel.setAttribute("width", "54"); chart.insertBefore(sel, chart.firstChild); }
      sel.setAttribute("x", String(i * 58 + 2));
    }
  }
}

// ---------------- Events ----------------
function wire() {
  document.addEventListener("click", (e) => {
    const t = e.target.closest("button, [data-action], .tag[data-card]");
    if (!t) return;
    const d = t.dataset;
    if (d.tab) return showTab(d.tab);
    if (albumClick(t, { showTab, openCard })) return;   // the Animal album: its button, its way back, its animals (album.js)
    if (glossClick(t, { openSheet, weather: currentWeather })) return;   // tap-a-word glossary: a dotted word opens its meaning (glossary.js)
    if (d.action === "retry") return refresh();
    if (d.retry === "radar") { const w = currentWeather(); return showRadar(currentPlace(), w ? w.offset : 0); }
    if (d.action === "locate" || t.id === "useLocation") { store.set("wf-welcomed", true); return locate(); }
    if (d.action === "search") { store.set("wf-welcomed", true); showTab("places"); $("searchInput").focus(); return; }
    if (t.classList.contains("critter")) {
      // A tap or click makes it hop. Keyboard and screen-reader activation (no pointer first) opens its card.
      if (e.detail === 0 && !(lastPointer[1] === t && Date.now() - lastPointer[0] < 800)) return openCard(d.id, `#animals .critter[data-id="${d.id}"]`);
      t.classList.remove("hop"); void t.offsetWidth; t.classList.add("hop"); return;
    }
    if (t.classList.contains("spot")) { sendTo(+d.spot, e.detail > 0 ? e.clientX : null); return; }
    if (d.card) return openCard(d.card, `#animals .critter[data-id="${d.card}"]`, `#meetList [data-learn="${d.card}"]`);
    if (d.learn) return openCard(d.learn, `#meetList [data-learn="${d.learn}"]`);
    if (d.animal) return openCard(d.animal, `#library [data-animal="${d.animal}"]`);
    if (d.planAct) { $("sheet").close(); openDetail(d.planAct); showTab("plan"); renderPlan(currentWeather()); if ($("planTitle")) $("planTitle").focus(); return; }
    if (d.openact) { openDetail(d.openact); renderPlan(currentWeather()); window.scrollTo(0, 0); if ($("planTitle")) $("planTitle").focus(); return; }
    if (t.id === "addCustom") { openSheet({ title: "Add your own activity", body: customForm(S.units) }, ["#addCustom"]); $("cName").focus(); return; }
    if (d.delcustom) {
      const c = S.custom.find((x) => x.id === d.delcustom); deleteCustom(d.delcustom); renderPlan(currentWeather()); const w = currentWeather(); if (w) renderBody(w);
      announce(`Deleted ${c ? c.name : "the activity"}.`); focusSoon("[data-delcustom]", "#addCustom"); return;
    }
    if (d.oup != null) { const i = +d.oup; moveCard(i, i - 1); focusSoon(`[data-oup="${i - 1}"]`, `[data-odown="${i - 1}"]`); return; }
    if (d.odown != null) { const i = +d.odown; moveCard(i, i + 1); focusSoon(`[data-odown="${i + 1}"]`, `[data-oup="${i + 1}"]`); return; }
    if (t.id === "orderReset") { S.order = CARD_KEYS.slice(); persist(); renderOrder(); applyOrder(); announce("Forecast cards are back in the usual order."); $("orderList").querySelector("button:not([disabled])").focus(); return; }
    if (t.classList.contains("hour")) return setPreview(+d.i === (S.preview ?? 0) ? null : +d.i);
    if (t.id === "previewBack") { setPreview(null); const b = document.querySelector('#strip .hour[data-i="0"]'); if (b) b.focus(); return; }
    if (d.day != null && t.classList.contains("day")) return openSheet(daySheet(currentWeather(), +d.day));
    if (d.alert != null) return openSheet(alertSheet(currentWeather(), +d.alert));
    if (t.classList.contains("favrow")) { openDetail(d.act); showTab("plan"); renderPlan(currentWeather()); if ($("planTitle")) $("planTitle").focus(); return; }
    if (t.classList.contains("actrow")) { openDetail(d.act); renderPlan(currentWeather()); window.scrollTo(0, 0); $("planTitle").focus(); return; }
    if (t.id === "planBack") { const id = detailId(); closeDetail(); renderPlan(currentWeather()); const row = document.querySelector(`#planList .actrow[data-act="${id}"]`); if (row) { row.focus(); row.scrollIntoView({ block: "center" }); } return; }
    if (t.id === "pinAct") {
      const actId = detailId(); if (!actId) return;
      toggleFav(actId); renderPlan(currentWeather()); renderBody(currentWeather());
      const pin = $("pinAct"); pin.focus(); announce(pin.getAttribute("aria-pressed") === "true" ? "Pinned to Forecast." : "Removed from Forecast.");
      return;
    }
    if (t.id === "prevPlace") return selectPlace((S.sel - 1 + S.places.length) % S.places.length);
    if (t.id === "nextPlace") return selectPlace((S.sel + 1) % S.places.length);
    if (d.sel != null) { selectPlace(+d.sel); showTab("forecast"); return; }
    if (d.up != null) { const i = +d.up; if (i > 0) { swap(i, i - 1); focusSoon(`[data-up="${i - 1}"]`, `[data-down="${i - 1}"]`); } return; }
    if (d.down != null) { const i = +d.down; if (i < S.places.length - 1) { swap(i, i + 1); focusSoon(`[data-down="${i + 1}"]`, `[data-up="${i + 1}"]`); } return; }
    if (d.del != null) { const i = +d.del, p = S.places[i]; S.places.splice(i, 1); S.weather.delete(p.id); if (S.sel >= S.places.length) S.sel = Math.max(0, S.places.length - 1); else if (i < S.sel) S.sel--; persist(); render(); announce(`Removed ${p.name}.`); focusSoon("[data-del]", "#searchInput"); if (S.places.length && !currentWeather()) refresh(); return; }
    if (d.add != null) return addPlace(lastResults[+d.add]);
    if (t.id === "cmpGo") return doCompare();
    if (t.id === "sheetClose") return $("sheet").close();
    if (t.id === "placeBtn") return showTab("places");
    if (t.id === "openSettings") { showTab("settings"); $("h-settings").focus(); return; }
    if (t.id === "settingsBack") { showTab("places"); $("openSettings").focus(); return; }
    if (t.id === "openLanguage") { showTab("language"); $("h-language").focus(); return; }
    if (t.id === "languageBack") { showTab("forecast"); $("openLanguage").focus(); return; }
    if (t.id === "openGeo") { showTab("geo"); $("h-geo").focus(); return; }
    if (t.id === "geoBack") { if (geoBackTarget()) geoBack(); else { showTab("forecast"); $("openGeo").focus(); } return; }
    if (t.id === "moreDays") { toggleDays(); renderBody(currentWeather()); $("moreDays").focus(); return; }
    if (t.id === "showAllActs") { toggleShowAll(); renderPlan(currentWeather()); $("showAllActs").focus(); return; }
    if (d.mood) { S.demoMood = d.mood; refresh(); return; }
    if (t.id === "nextHour" || t.id === "prevHour") { S.demoOffset += t.id === "nextHour" ? 1 : -1; S.preview = null; renderScene(currentWeather()); renderDemo(); return; }
  });
  $("searchForm").addEventListener("submit", (e) => { e.preventDefault(); doSearch($("searchInput").value); });
  // Text shortened below two letters (or cleared): no "Searching…" left behind, and a late answer is dropped.
  $("searchInput").addEventListener("input", (e) => { if (e.target.value.trim().length < 2) { searchNo++; lastResults = []; $("searchResults").innerHTML = ""; } });
  document.addEventListener("pointerdown", (e) => { lastPointer = [Date.now(), e.target.closest && e.target.closest(".critter")]; }, true);
  document.addEventListener("submit", (e) => {
    if (e.target.id !== "customForm") return;
    e.preventDefault();
    const r = readCustomForm(e.target, S.units);
    if (r.error) { $("cErr").textContent = r.error; const f = $(r.field); if (f) { f.setAttribute("aria-invalid", "true"); f.focus(); } return; }
    addCustom(r.item); opener = null; $("sheet").close();
    renderPlan(currentWeather());
    announce(`Added ${r.item.name}.`);
    const row = document.querySelector(`#planList [data-openact="${r.item.id}"]`); if (row) row.focus();
  });
  $("sheet").addEventListener("close", () => {
    const o = opener; opener = null;
    if (!o || (document.activeElement && document.activeElement !== document.body && !$("sheet").contains(document.activeElement))) return;
    for (const sel of o) { const el = sel && document.querySelector(sel); if (el && el.offsetParent !== null) { el.focus(); return; } }
  });
  $("artStyle").innerHTML = ART_STYLES.map((s) => `<option value="${s.id}">${s.name}</option>`).join(""); $("artStyle").value = artStyle(S.art).id;
  $("artStyle").addEventListener("change", (e) => { setArtStyle(e.target.value); $("artAbout").textContent = artStyle(S.art).about; persist(); announce(`Art style: ${artStyle(S.art).name}.`); });
  // Movement: Still, Gentle or Lively (js/movement-choice.js) writes the saved "keep still" and speed values.
  $("movement").addEventListener("change", (e) => {
    if (e.target.name !== "movement") return;
    const wasStill = S.calm, v = movementValues(e.target.value, S.speed);
    S.calm = v.calm; S.speed = v.speed; persist(); applyCalm(); radarStillChanged(); renderScene(currentWeather());
    announce(movementAnnouncement(movementChoice(S.calm, S.speed), wasStill));
  });
  document.addEventListener("change", (e) => { if (e.target.id === "leavingAt") { setLeaving(+e.target.value); renderPlan(currentWeather()); $("leavingAt").focus(); } });
  document.addEventListener("keydown", (e) => {
    // Escape goes back only when no dialog (the sheet or the "Ask a grown-up" check) is open.
    if (e.key === "Escape" && S.tab === "plan" && detailId() && !document.querySelector("dialog[open]")) { e.preventDefault(); $("planBack").click(); }
    if (e.key === "Escape" && S.tab === "settings" && !document.querySelector("dialog[open]")) { e.preventDefault(); $("settingsBack").click(); }
    if (e.key === "Escape" && S.tab === "language" && !document.querySelector("dialog[open]")) { e.preventDefault(); $("languageBack").click(); }
    if (e.key === "Escape" && S.tab === "geo" && !document.querySelector("dialog[open]")) { e.preventDefault(); $("geoBack").click(); }
  });
  $("unitList").addEventListener("change", (e) => { if (e.target.name === "units") { S.units = e.target.value; persist(); S.weather.clear(); refresh(); radarUnitsChanged(); announce(e.target.value === "metric" ? "Using °C, km/h and mm." : "Using °F, mph and inches."); } });
  $("sheet").addEventListener("click", (e) => { if (e.target === $("sheet")) $("sheet").close(); });
  // Tabs: arrow keys move between them.
  document.querySelector(".tabs").addEventListener("keydown", (e) => {
    const i = TABS.indexOf(S.tab);
    const i2 = i < 0 ? 3 : i, L = TABS.length;
    const n = e.key === "ArrowRight" ? (i2 + 1) % L : e.key === "ArrowLeft" ? (i2 + L - 1) % L : e.key === "Home" ? 0 : e.key === "End" ? L - 1 : -1;
    if (n >= 0) { e.preventDefault(); showTab(TABS[n], true); }
  });
  // Hourly strip: arrow keys move the preview.
  $("strip").addEventListener("keydown", (e) => {
    if (!e.target.classList.contains("hour")) return;
    const i = +e.target.dataset.i, n = stripLength();
    const j = e.key === "ArrowRight" ? Math.min(n - 1, i + 1) : e.key === "ArrowLeft" ? Math.max(0, i - 1) : e.key === "Home" ? 0 : e.key === "End" ? n - 1 : -1;
    if (j < 0) return;
    e.preventDefault(); setPreview(j);
    const b = document.querySelector(`#strip .hour[data-i="${j}"]`); if (b) { b.focus(); b.scrollIntoView({ block: "nearest", inline: "nearest" }); }
  });
  // Drag across the chart to scrub.
  let scrubbing = false;
  const scrubAt = (e) => { const c = $("chart"); if (!c) return; const r = c.getBoundingClientRect(); setPreview(Math.max(0, Math.min(stripLength() - 1, Math.floor((e.clientX - r.left) / 58)))); };
  $("strip").addEventListener("pointerdown", (e) => { if (e.target.closest("#chart")) { scrubbing = true; e.target.closest("#chart").setPointerCapture(e.pointerId); scrubAt(e); } });
  $("strip").addEventListener("pointermove", (e) => { if (scrubbing) scrubAt(e); });
  const endScrub = () => { scrubbing = false; };
  $("strip").addEventListener("pointerup", endScrub); $("strip").addEventListener("pointercancel", endScrub);
  // Swipe the scene to change place.
  let sx = null, sy = 0;
  $("scene").addEventListener("pointerdown", (e) => { if (e.pointerType !== "mouse") { sx = e.clientX; sy = e.clientY; } });
  $("scene").addEventListener("pointerup", (e) => {
    if (sx == null || S.places.length < 2 || S.demo) return;
    const dx = e.clientX - sx, dy = e.clientY - sy; sx = null;
    if (Math.abs(dx) > 60 && Math.abs(dy) < 50) selectPlace((S.sel + (dx < 0 ? 1 : -1) + S.places.length) % S.places.length);
  });
  let rt = 0;
  window.addEventListener("resize", () => { clearTimeout(rt); rt = setTimeout(() => { if (S.tab === "forecast") renderScene(currentWeather()); }, 120); });
  // The internet is back: get a new forecast by itself, at most once every 30 seconds (js/auto-retry.js).
  window.addEventListener("online", backOnline(() => refresh(), () => { const p = currentPlace(); return !S.demo && !!p && !S.loading.has(p.id) && wantsRetry(currentWeather(), Date.now()); }));
  // Back at the front: restart the rain, and get a new forecast when the one on screen is over 15 minutes old.
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) return;
    if (S.tab === "forecast") startParticles();
    const w = currentWeather(), p = currentPlace();
    if (!S.demo && p && !S.loading.has(p.id) && (!w || Date.now() - w.fetchedAt > 15 * 60e3)) refresh();
  });
}
let lastPointer = [0, null]; // time and animal of the last pointer press
function openCard(id, ...back) {
  const sheet = learnSheet(id, sceneMood());
  if (sheet) openSheet(sheet, back.filter(Boolean));
}

function swap(i, j) {
  const p = S.places; [p[i], p[j]] = [p[j], p[i]];
  if (S.sel === i) S.sel = j; else if (S.sel === j) S.sel = i;
  persist(); render(); announce(`Moved ${p[j].name} ${j < i ? "up" : "down"}.`);
}
function focusSoon(...sels) { for (const s of sels) { const el = document.querySelector(s + ":not([disabled])"); if (el) { el.focus(); return; } } }

// ---------------- Boot ----------------
setCustom(S.custom);
if (S.places.length) store.set("wf-welcomed", true);
applyOrder();
applyCalm();
initRadar();
initPretend(() => renderScene(currentWeather())); // Pretend Weather: its button, pictures and banner
wire();
initAlbum();
showTab("forecast");
render();
refresh();
startScene();
initGate();
initDiary();
initLanguage();
initGeo();
if ("serviceWorker" in navigator && location.protocol.startsWith("http")) {
  window.addEventListener("load", () => navigator.serviceWorker.register("sw.js").catch(() => {}));
}
