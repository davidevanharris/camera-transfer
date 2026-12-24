// Geography Animals: the weather right now at one point of a country (parts.climate.liveAt).
// One small Open-Meteo request through the app's own code (data.js getJSON + homeWeatherURL, normalised by
// animal-home-weather.js normaliseHome), kept one hour in localStorage under "wf-geo-wx:<iso2>-<units>".
// A saved answer from the future (the clock was changed) is not used. If no answer comes, nothing is shown.
// No request is ever made for the child's own place: "where you are" is the forecast the app already has.
// It only says what the weather is; it makes no claim about what today's weather means.
import { store } from "../util.js";
import { getJSON, homeWeatherURL } from "../data.js";
import { normaliseHome, homeDeg, skyWord } from "../animal-home-weather.js";

export const GEO_WX_TTL = 3600e3;
export const GEO_WX_SOURCE = "Weather: Open-Meteo.";

const isNum = (v) => typeof v === "number" && isFinite(v);
const unitsOf = (u) => (u === "imperial" ? "imperial" : "metric");
export const geoWxKey = (iso2, units) => `wf-geo-wx:${String(iso2 || "").toLowerCase()}-${unitsOf(units)}`;
const samePoint = (saved, point) => !!saved && Math.abs(saved.lat - point.lat) < 0.05 && Math.abs(saved.lon - point.lon) < 0.05;
export const geoWxFresh = (saved, point, now) => !!saved && isNum(saved.at) && saved.at <= now && now - saved.at < GEO_WX_TTL && !!saved.there && samePoint(saved, point);

const waiting = new Map(); // key -> the request in flight, so two draws never ask twice

export async function liveAt(iso2, point, units, { ask = true, now = Date.now() } = {}) {
  if (!iso2 || !point || !isNum(point.lat) || !isNum(point.lon)) return null;
  const u = unitsOf(units), key = geoWxKey(iso2, u), saved = store.get(key, null);
  if (geoWxFresh(saved, point, now)) return saved.there;
  if (!ask) return null;
  if (!waiting.has(key)) {
    const p = getJSON(homeWeatherURL(point.lat, point.lon, u), { timeout: 6000 }).then((raw) => {
      const there = normaliseHome(raw);
      if (there) store.set(key, { at: now, lat: point.lat, lon: point.lon, there });
      return there;
    }, () => null).finally(() => waiting.delete(key));
    waiting.set(key, p);
  }
  return waiting.get(key);
}

// "Right now in Panama City it is 31° and raining. It is day there. Where you are it is 4° and cloudy."
// `there` and `here` are { temp, code, isDay }; "" when a needed number is missing.
export function liveSentence(name, there, here) {
  if (!there || !isNum(there.temp) || !isNum(there.code)) return "";
  let s = `Right now ${name ? "in " + name : "there"} it is ${homeDeg(there.temp)} and ${skyWord(there.code, there.isDay)}.`;
  if (there.isDay === true) s += " It is day there.";
  else if (there.isDay === false) s += " It is night there.";
  if (here && isNum(here.temp) && isNum(here.code)) s += ` Where you are it is ${homeDeg(here.temp)} and ${skyWord(here.code, here.isDay)}.`;
  return s;
}

// The child's own "now", from the forecast already loaded (never a new request). Sample data is not real.
export function hereNow(ctx) {
  let w = null;
  try { w = ctx && typeof ctx.hereWeather === "function" ? ctx.hereWeather() : null; } catch (e) { w = null; }
  if (!w || w.source === "sample" || !w.current) return null;
  if (w.units && ctx.units && w.units !== ctx.units) return null;
  const c = w.current;
  return isNum(c.temp) && isNum(c.code) ? { temp: c.temp, code: c.code, isDay: c.isDay } : null;
}

let last = { shown: false, text: "", iso2: null };
// For tests: what the live card shows now.
export const liveState = () => ({ ...last });
if (typeof window !== "undefined") window.__wfGeoWx = liveState;

// Draws the card into `host` once the answer comes; returns a function that stops it drawing.
export function mountLive(host, ctx, country) {
  const point = country && country.parts && country.parts.climate && country.parts.climate.liveAt;
  const card = document.createElement("div");
  card.className = "gc-live";
  card.hidden = true;
  card.setAttribute("aria-live", "polite");
  const p = document.createElement("p"); p.className = "gc-live-text";
  const src = document.createElement("small"); src.className = "gc-live-src"; src.textContent = GEO_WX_SOURCE;
  card.append(p, src);
  host.appendChild(card);
  last = { shown: false, text: "", iso2: country ? country.iso2 : null };
  let alive = true;
  if (point) {
    liveAt(country.iso2, point, ctx && ctx.units).then((there) => {
      if (!alive) return;
      const text = liveSentence(point.name || "", there, hereNow(ctx));
      if (!text) return;
      p.textContent = text;
      card.hidden = false;
      last = { shown: true, text, iso2: country.iso2 };
    });
  }
  return () => { alive = false; card.remove(); };
}
