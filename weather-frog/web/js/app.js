// Weather Frog for the web: boot, tabs, places, settings and events.
import { S, persist, currentPlace, currentWeather } from "./state.js";
import { $, esc, ago, deg, fmtTime } from "./util.js";
import { SPECIES, KINDS, spriteStyle } from "./animals.js";
import { loadWeather, searchPlaces, sampleWeather, cached, MOODS } from "./data.js";
import { condTitle, condIcon, verdict, nowOf, todayIndex } from "./brain.js";
import { renderScene, renderBody, renderSkeleton, toggleDays, daySheet, alertSheet, stripLength, startParticles } from "./forecast.js";
import { renderPlan, openDetail, closeDetail, toggleFav, detailId, toggleShowAll, setLeaving } from "./plan.js";
import { initRadar, showRadar, stopRadar } from "./radar.js";

const announcer = document.createElement("div");
announcer.className = "sr"; announcer.setAttribute("aria-live", "polite"); announcer.id = "announce";
document.body.appendChild(announcer);
function announce(text) { announcer.textContent = ""; setTimeout(() => { announcer.textContent = text; }, 30); }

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
  if (S.demo) renderDemo();
}

let locMessage = "";
function renderWelcome() {
  $("welcome").innerHTML = `<section class="welcome" aria-labelledby="h-welcome"><h2 id="h-welcome">No place yet</h2>
    <p>Use your location, or add a place to see its forecast. Your location is sent only to the weather services to get the forecast, and is kept only on this device.</p>
    ${locMessage ? `<p role="alert"><b>${esc(locMessage)}</b></p>` : ""}
    <div class="btns"><button type="button" class="btn" data-action="locate">Use my location</button><button type="button" class="btn alt" data-action="search">Add a place</button></div></section>`;
}

function renderStatus(w) {
  const place = currentPlace(), out = [];
  const retry = '<button type="button" class="chip-dark" data-action="retry">Try again</button>';
  if (S.demo) out.push('<div class="banner"><p>Design demo: sample data, not a live forecast.</p></div>');
  else if (place && S.loading.has(place.id) && w) out.push(`<div class="banner"><p>Updating…</p></div>`);
  if (w && !S.demo && !S.loading.has(place && place.id)) {
    if (w.errors.forecast && w.source === "cache") out.push(`<div class="banner warn"><p>Offline. Showing the forecast from ${esc(fmtTime(w.fetchedAt, w.offset))} (${esc(ago(w.fetchedAt, Date.now()))}).</p>${retry}</div>`);
    else if (w.errors.forecast && w.source === "sample") out.push(`<div class="banner warn"><p>Couldn't load the forecast. Check your internet connection, then try again. Showing sample weather, not a real forecast.</p>${retry}</div>`);
    else {
      const miss = [];
      if (w.errors.air) miss.push("air quality and pollen");
      if (w.errors.alerts) miss.push("weather alerts");
      if (miss.length) out.push(`<div class="banner"><p>Couldn't load ${miss.join(" or ")}.${w.errors.alerts ? " Check your local weather service for warnings." : ""}</p>${retry}</div>`);
    }
  }
  $("status").innerHTML = out.join("");
}

function renderDemo() {
  $("demoBar").hidden = false;
  $("moodChips").innerHTML = Object.keys(MOODS).map((k) => `<button type="button" class="chip" data-mood="${k}" aria-pressed="${k === S.demoMood}">${MOODS[k].label}</button>`).join("");
  const d = new Date(Date.now() + S.demoOffset * 3600e3), h = d.getHours();
  $("hourLabel").textContent = (S.demoOffset === 0 ? "Now, " : d.toLocaleDateString("en-US", { weekday: "short" }) + " ") + ((h % 12) || 12) + (h < 12 ? " AM" : " PM");
}

// ---------------- Loading ----------------
async function refresh(place = currentPlace()) {
  if (S.demo) { S.weather.set("sample", sampleWeather({ mood: S.demoMood, units: S.units, place: currentPlace() })); render(); return; }
  if (!place) { render(); return; }
  if (!S.weather.has(place.id)) {
    const old = cached(place);
    if (old) S.weather.set(place.id, { ...old, source: "cache", errors: {} });
  }
  S.loading.add(place.id);
  if (place === currentPlace()) render();
  const w = await loadWeather(place, S.units);
  S.loading.delete(place.id);
  S.weather.set(place.id, w);
  if (place === currentPlace()) {
    render();
    announce(w.errors.forecast ? (w.source === "cache" ? "Showing a saved forecast." : "Showing sample weather, not a real forecast.") : `Forecast updated for ${place.name}. ${verdict(w, nowOf(w))}`);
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
const SCREENS = TABS.concat("settings");
function showTab(name, focusTab) {
  S.tab = name;
  const tabName = name === "settings" ? "places" : name;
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
  window.scrollTo(0, 0);
}

// ---------------- Places ----------------
function renderPlaces() {
  const list = $("placeList");
  if (!S.places.length) list.innerHTML = '<li><p class="empty">No saved places yet. Use your location or search above.</p></li>';
  else list.innerHTML = S.places.map((p, i) => {
    const w = S.weather.get(p.id) || cached(p);
    const info = w && w.source !== "sample" ? `${condIcon(w.current.code, w.current.isDay)} ${deg(w.current.temp)}` : "";
    const sub = i === S.sel ? "Showing now" : p.region || (p.id === "here" ? "Where you are" : "");
    const line = [info, sub].filter(Boolean).join(". ");
    return `<li><div class="placeitem"><button type="button" class="row" data-sel="${i}" aria-current="${i === S.sel}"><span class="grow"><b>${esc(p.name)}</b><small>${esc(line)}</small></span><span class="check" aria-hidden="true">${i === S.sel ? "✓" : ""}</span></button>` +
      `<button type="button" class="iconbtn" data-up="${i}" aria-label="Move ${esc(p.name)} up" ${i === 0 ? "disabled" : ""}>▲</button>` +
      `<button type="button" class="iconbtn" data-down="${i}" aria-label="Move ${esc(p.name)} down" ${i === S.places.length - 1 ? "disabled" : ""}>▼</button>` +
      `<button type="button" class="iconbtn del" data-del="${i}" aria-label="Remove ${esc(p.name)}">Remove</button></div></li>`;
  }).join("");
  renderCompareForm();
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
  if (!("geolocation" in navigator)) { set("This browser can't share your location. Search for a place instead."); return; }
  $("useLocation").disabled = true;
  navigator.geolocation.getCurrentPosition((pos) => {
    $("useLocation").disabled = false; locMessage = "";
    const p = { id: "here", name: "My location", region: "Where you are", lat: +pos.coords.latitude.toFixed(3), lon: +pos.coords.longitude.toFixed(3), cc: "" };
    const i = S.places.findIndex((x) => x.id === "here");
    if (i >= 0) S.places[i] = p; else S.places.unshift(p);
    S.weather.delete("here");
    persist();
    selectPlace(S.places.findIndex((x) => x.id === "here"));
    showTab("forecast");
  }, (err) => {
    $("useLocation").disabled = false;
    set(err && err.code === 1 ? "Location is turned off for Weather Frog. You can search for a place instead, or allow location in your browser's site settings." : "Couldn't find your location just now. Try again, or search for a place.");
  }, { timeout: 15000, maximumAge: 10 * 60e3 });
}

let lastResults = [];
async function doSearch(q) {
  const out = $("searchResults");
  q = q.trim();
  if (q.length < 2) { out.innerHTML = '<p class="groupfoot">Type at least two letters.</p>'; return; }
  out.innerHTML = '<p class="groupfoot">Searching…</p>';
  try {
    lastResults = await searchPlaces(q);
  } catch (e) {
    out.innerHTML = `<p class="groupfoot err">Couldn't search right now. Check your connection and try again.</p>`; return;
  }
  if (!lastResults.length) { out.innerHTML = `<p class="groupfoot">No places match “${esc(q)}”. Check the spelling or try a nearby town.</p>`; return; }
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
  out.innerHTML = '<p class="empty">Loading both forecasts…</p>';
  const get = async (p) => { const w = S.weather.get(p.id); if (w && w.source === "live" && Date.now() - w.fetchedAt < 30 * 60e3) return w; const n = await loadWeather(p, S.units); S.weather.set(p.id, n); return n; };
  const [A, B] = await Promise.all([get(S.places[ia]), get(S.places[ib])]);
  const col = (w) => {
    const now = nowOf(w), t = w.daily[todayIndex(w, now)] || {};
    return [condTitle(w.current.code, w.current.isDay) + ", " + deg(w.current.temp), deg(w.current.feels), `${deg(t.hi)} / ${deg(t.lo)}`, t.pop == null ? "–" : Math.round(t.pop) + "%",
      w.current.wind == null ? "–" : Math.round(w.current.wind) + (w.units === "metric" ? " km/h" : " mph"), verdict(w, now) + (w.source !== "live" ? (w.source === "cache" ? " (saved forecast)" : " (sample)") : "")];
  };
  const ca = col(A), cb = col(B), labels = ["Now", "Feels like", "High / low today", "Rain chance today", "Wind", "In a sentence"];
  out.innerHTML = `<table class="cmp"><caption class="sr">Comparison</caption><thead><tr><td></td><th scope="col">${esc(S.places[ia].name)}</th><th scope="col">${esc(S.places[ib].name)}</th></tr></thead><tbody>${labels.map((l, i) => `<tr><th scope="row">${l}</th><td>${esc(ca[i])}</td><td>${esc(cb[i])}</td></tr>`).join("")}</tbody></table>`;
}

// ---------------- Settings ----------------
function applyCalm() { document.documentElement.classList.toggle("calm", S.calm); }
function renderSettings() {
  $("calm").checked = S.calm;
  $("unitList").innerHTML = [["imperial", "°F, mph, inches"], ["metric", "°C, km/h, mm"]].map(([v, l]) =>
    `<label class="row"><input type="radio" name="units" value="${v}" ${S.units === v ? "checked" : ""} style="width:22px;height:22px;accent-color:var(--accent)"><span class="grow">${l}</span></label>`).join("");
  if ($("library").dataset.done) return;
  $("library").dataset.done = "1";
  $("library").innerHTML = KINDS.concat(["Wildcard"]).map((k) => {
    const members = SPECIES.filter((s) => s.kind === k);
    const title = { Wildcard: "Daily guests", Capybara: "Capybaras and cousins", Panda: "Pandas and red pandas" }[k] || k + "s";
    return `<h2 class="grouphead">${title}</h2><ul class="group list">${members.map((s) => `<li class="row" data-animal="${s.id}"><span class="thumb" style="${spriteStyle(s, "sunny")}" role="img" aria-label="Drawing of a ${esc(s.common)}"></span><span class="grow">${esc(s.common)}<small><i>${esc(s.latin)}</i></small></span></li>`).join("")}</ul>`;
  }).join("");
}

// ---------------- Sheet ----------------
function openSheet({ title, body }) {
  $("sheetTitle").textContent = title; $("sheetBody").innerHTML = body;
  const d = $("sheet");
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
    const t = e.target.closest("button, [data-action]");
    if (!t) return;
    const d = t.dataset;
    if (d.tab) return showTab(d.tab);
    if (d.action === "retry") return refresh();
    if (d.retry === "radar") { const w = currentWeather(); return showRadar(currentPlace(), w ? w.offset : 0); }
    if (d.action === "locate" || t.id === "useLocation") return locate();
    if (d.action === "search") { showTab("places"); $("searchInput").focus(); return; }
    if (t.classList.contains("critter")) { t.classList.remove("hop"); void t.offsetWidth; t.classList.add("hop"); return; }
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
    if (t.id === "moreDays") { toggleDays(); renderBody(currentWeather()); $("moreDays").focus(); return; }
    if (t.id === "showAllActs") { toggleShowAll(); renderPlan(currentWeather()); $("showAllActs").focus(); return; }
    if (d.mood) { S.demoMood = d.mood; refresh(); return; }
    if (t.id === "nextHour" || t.id === "prevHour") { S.demoOffset += t.id === "nextHour" ? 1 : -1; S.preview = null; renderScene(currentWeather()); renderDemo(); return; }
  });
  $("searchForm").addEventListener("submit", (e) => { e.preventDefault(); doSearch($("searchInput").value); });
  $("calm").addEventListener("change", (e) => { S.calm = e.target.checked; persist(); applyCalm(); renderScene(currentWeather()); announce(S.calm ? "The scene is still." : "The scene moves again."); });
  document.addEventListener("change", (e) => { if (e.target.id === "leavingAt") { setLeaving(+e.target.value); renderPlan(currentWeather()); $("leavingAt").focus(); } });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && S.tab === "plan" && detailId() && !$("sheet").open) { e.preventDefault(); $("planBack").click(); }
    if (e.key === "Escape" && S.tab === "settings") { e.preventDefault(); $("settingsBack").click(); }
  });
  $("unitList").addEventListener("change", (e) => { if (e.target.name === "units") { S.units = e.target.value; persist(); S.weather.clear(); refresh(); announce(e.target.value === "metric" ? "Using °C, km/h and mm." : "Using °F, mph and inches."); } });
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
  window.addEventListener("online", () => { const w = currentWeather(); if (w && w.errors.forecast) refresh(); });
  document.addEventListener("visibilitychange", () => { if (!document.hidden && S.tab === "forecast") startParticles(); });
}
function swap(i, j) {
  const p = S.places; [p[i], p[j]] = [p[j], p[i]];
  if (S.sel === i) S.sel = j; else if (S.sel === j) S.sel = i;
  persist(); render(); announce(`Moved ${p[j].name} ${j < i ? "up" : "down"}.`);
}
function focusSoon(...sels) { for (const s of sels) { const el = document.querySelector(s + ":not([disabled])"); if (el) { el.focus(); return; } } }

// ---------------- Boot ----------------
applyCalm();
initRadar();
wire();
showTab("forecast");
render();
refresh();
if ("serviceWorker" in navigator && location.protocol.startsWith("http")) {
  window.addEventListener("load", () => navigator.serviceWorker.register("sw.js").catch(() => {}));
}
