// "Weather near the animals' home right now": one line under "Meet today's animals".
//   Near the home of the Himalayan red panda in the Himalaya it is 3° and snowing. It is night there. Here it is 12° and cloudy.
// One small Open-Meteo request for the landscape's point (lat/lon in data/landscapes.json), kept for one hour.
// If the answer does not come, the line is simply not shown. It only says what the weather is: it makes no
// claim about what today's weather means for the animals. The same words are on the iPhone (AnimalHomeWeather.swift).
import { S } from "./state.js";
import { num, store } from "./util.js";
import { getJSON, homeWeatherURL } from "./data.js";
import { condKind, nowOf } from "./brain.js";
import { dayPlan, todayNumber } from "./animals.js";

export const HOME_TTL = 3600e3; // one hour
export const HOME_SOURCE = "Weather near the animals' home: Open-Meteo.";

// "3°", "−4°": a whole number, halves rounded away from zero (as the iPhone does), with a real minus sign.
export function homeDeg(v) {
  if (num(v) == null) return "";
  const n = Math.sign(v) * Math.round(Math.abs(v));
  return (n < 0 ? "\u2212" + -n : String(n || 0)) + "\u00b0";
}

// One or two plain words that finish "it is 3° and ...".
export function skyWord(code, isDay) {
  switch (condKind(code)) {
    case "clear": return isDay === false ? "clear" : "sunny";
    case "partlyCloudy": return "partly cloudy";
    case "fog": return "foggy";
    case "drizzle": return "drizzling";
    case "rain": return "raining";
    case "snow": return "snowing";
    case "storm": return "stormy";
    default: return "cloudy";
  }
}

// Names in the data start with a capital. Inside a sentence a plain first word is lower case; a place or a
// person's name keeps its capital. The second name in brackets is left out: "Painted bat (painted woolly bat)".
const PLAIN_FIRST = ["pygmy", "northern", "southern", "koala", "giant", "grey-headed", "painted", "spectacled", "king", "variable", "lemur", "blue-sided", "sihek", "ʻalalā"];
export function nameInSentence(common) {
  const t = String(common || "").replace(/\s*\([^)]*\)/g, "").trim();
  const i = t.indexOf(" "), first = i < 0 ? t : t.slice(0, i);
  return PLAIN_FIRST.includes(first.toLowerCase()) ? first.toLowerCase() + t.slice(first.length) : t;
}

// "Near the home of the giant panda in Sichuan, China" (one animal) or "Near the home of today's animals in ..." (more).
export function homeLead(land, animals) {
  const who = animals && animals.length === 1 ? "the " + nameInSentence(animals[0].common) : "today's animals";
  return `Near the home of ${who}${land && land.near ? " " + land.near : ""}`;
}

// The whole line. `there` and `here` are { temp, code, isDay }. Returns "" when a needed number is missing.
export function homeSentence(land, animals, there, here) {
  if (!there || num(there.temp) == null || num(there.code) == null) return "";
  let s = `${homeLead(land, animals)} it is ${homeDeg(there.temp)} and ${skyWord(there.code, there.isDay)}.`;
  if (there.isDay === false) s += " It is night there.";
  else if (there.isDay === true) s += " It is day there.";
  if (here && num(here.temp) != null && num(here.code) != null) s += ` Here it is ${homeDeg(here.temp)} and ${skyWord(here.code, here.isDay)}.`;
  return s;
}

// What Open-Meteo sent, as { temp, code, isDay, precip }, or null if the two needed numbers are missing.
export function normaliseHome(raw) {
  const c = (raw && raw.current) || {};
  if (num(c.temperature_2m) == null || num(c.weather_code) == null) return null;
  return { temp: c.temperature_2m, code: c.weather_code, isDay: num(c.is_day) == null ? null : c.is_day > 0.5, precip: num(c.precipitation) };
}

const keyFor = (land, units) => `wf-home:${land.id}-${units}`;
const hasPoint = (land) => !!land && num(land.lat) != null && num(land.lon) != null;
// A saved answer is used for one hour. One from the future (the clock was changed) is not used.
export const homeFresh = (saved, now) => !!saved && num(saved.at) != null && saved.at <= now && now - saved.at < HOME_TTL && !!saved.there;

const waiting = new Map(); // key -> the request in flight, so two draws never ask twice
// The weather near this landscape's point: from the saved copy if it is under an hour old, else one request.
// With `ask` false nothing is requested. Resolves to null when there is no answer.
export async function homeWeather(land, units, now = Date.now(), ask = true) {
  if (!hasPoint(land)) return null;
  const key = keyFor(land, units), saved = store.get(key, null);
  if (homeFresh(saved, now)) return saved.there;
  if (!ask) return null;
  if (!waiting.has(key)) {
    waiting.set(key, getJSON(homeWeatherURL(land.lat, land.lon, units), { timeout: 6000 }).then((raw) => {
      const there = normaliseHome(raw);
      if (there) {
        // Only this landscape's newest answer is kept: older ones are dropped so they never pile up.
        try { Object.keys(localStorage).filter((k) => k.startsWith("wf-home:") && k !== key).forEach((k) => localStorage.removeItem(k)); } catch (e) { /* ignore */ }
        store.set(key, { at: now, there });
      }
      return there;
    }, () => null).finally(() => waiting.delete(key)));
  }
  return waiting.get(key);
}

let shownKey = "", lastState = { shown: false, text: "", land: null };
// For tests: what the line shows now.
export const homeWeatherState = () => ({ ...lastState });
if (typeof window !== "undefined") window.__wfHomeWeather = homeWeatherState;

function box() {
  let el = document.getElementById("homeWx");
  if (el) return el;
  const card = document.getElementById("meetCard");
  if (!card) return null;
  el = document.createElement("p");
  el.id = "homeWx"; el.className = "homewx"; el.hidden = true;
  el.innerHTML = `<span id="homeWxText"></span> <small class="homesrc">${HOME_SOURCE}</small>`;
  card.appendChild(el);
  return el;
}
function show(text, land) {
  const el = box();
  lastState = { shown: !!text, text: text || "", land: land ? land.id : null };
  if (!el) return;
  el.hidden = !text;
  const t = document.getElementById("homeWxText");
  if (t && t.textContent !== (text || "")) t.textContent = text || "";
}

// Called every time the Forecast is drawn. `w` is the weather shown, or null while there is none.
// Sample data (the demo, or no connection and nothing saved) has no real "here", so the line stays away.
export function renderHomeWeather(w) {
  if (!w || S.demo || w.source === "sample" || !w.current) { shownKey = ""; show("", null); return; }
  const now = nowOf(w), { landscape: land, animals } = dayPlan(todayNumber(new Date(now)));
  if (!hasPoint(land)) { shownKey = ""; show("", null); return; }
  const key = `${keyFor(land, w.units)}|${animals.map((a) => a.id).join()}`;
  const here = { temp: w.current.temp, code: w.current.code, isDay: w.current.isDay };
  if (key !== shownKey) show("", land); // another day, place units or animal: never leave the old line up
  shownKey = key;
  // Only a fresh forecast asks: if the forecast itself could not be fetched, there is no point in asking again.
  homeWeather(land, w.units, Date.now(), w.source === "live").then((there) => {
    if (shownKey !== key) return; // the screen moved on while we waited
    show(homeSentence(land, animals, there, here), land);
  });
}
