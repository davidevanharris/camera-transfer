// Data layer. Every screen reads one normalised weather object:
// { place, units, offset, tz, fetchedAt, source: "live"|"cache"|"sample", current, minutely[], hourly[], daily[],
//   air|null, alerts[], errors: {forecast?, air?, alerts?} }   (times are milliseconds; any value may be null)
import { num, store, localDay } from "./util.js";

export const ENDPOINTS = {
  forecast: "https://api.open-meteo.com/v1/forecast",
  air: "https://air-quality-api.open-meteo.com/v1/air-quality",
  geocode: "https://geocoding-api.open-meteo.com/v1/search",
  alerts: "https://api.weather.gov/alerts/active",
  radar: "https://api.rainviewer.com/public/weather-maps.json",
  archive: "https://archive-api.open-meteo.com/v1/archive",   // past weather, for "today versus the usual" (js/today-vs-usual.js)
};
const CURRENT = "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,cloud_cover,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m";
const HOURLY = "temperature_2m,apparent_temperature,precipitation_probability,precipitation,weather_code,wind_speed_10m,wind_gusts_10m,uv_index,visibility,dew_point_2m,is_day,snowfall,cloud_cover";
const DAILY = "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max,precipitation_sum,precipitation_probability_max,wind_speed_10m_max,snowfall_sum";

export function forecastURL(place, units) {
  const m = units === "metric";
  const q = new URLSearchParams({
    latitude: place.lat.toFixed(4), longitude: place.lon.toFixed(4), current: CURRENT, minutely_15: "precipitation", forecast_minutely_15: "8",
    hourly: HOURLY, daily: DAILY, timezone: "auto", timeformat: "unixtime", forecast_days: "14", past_days: "1",
    temperature_unit: m ? "celsius" : "fahrenheit", wind_speed_unit: m ? "kmh" : "mph", precipitation_unit: m ? "mm" : "inch",
  });
  return `${ENDPOINTS.forecast}?${q}`;
}

// The weather right now at one far-away point: "Weather near the animals' home" (js/animal-home-weather.js).
export function homeWeatherURL(lat, lon, units) {
  const q = new URLSearchParams({ latitude: lat.toFixed(1), longitude: lon.toFixed(1), current: "temperature_2m,weather_code,is_day,precipitation",
    timezone: "auto", temperature_unit: units === "metric" ? "celsius" : "fahrenheit", precipitation_unit: units === "metric" ? "mm" : "inch" });
  return `${ENDPOINTS.forecast}?${q}`;
}

export async function getJSON(url, { timeout = 12000, headers } = {}) {
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), timeout);
  try {
    const res = await fetch(url, { signal: ctl.signal, headers, cache: "no-store" });
    if (!res.ok) { const e = new Error("HTTP " + res.status); e.status = res.status; throw e; }
    return await res.json();
  } finally { clearTimeout(timer); }
}

const at = (block, key, i) => (block && Array.isArray(block[key]) ? num(block[key][i]) : null);
const ms = (s) => (num(s) == null ? null : s * 1000);

export function normaliseForecast(raw, place, units, now) {
  const c = raw.current || {}, H = raw.hourly || {}, D = raw.daily || {}, M = raw.minutely_15 || {};
  const hourly = (H.time || []).map((t, i) => ({
    time: t * 1000, temp: at(H, "temperature_2m", i), feels: at(H, "apparent_temperature", i), pop: at(H, "precipitation_probability", i),
    precip: at(H, "precipitation", i), code: at(H, "weather_code", i), wind: at(H, "wind_speed_10m", i), gusts: at(H, "wind_gusts_10m", i),
    uv: at(H, "uv_index", i), vis: at(H, "visibility", i), dew: at(H, "dew_point_2m", i), isDay: at(H, "is_day", i) == null ? null : at(H, "is_day", i) > 0.5,
    snow: at(H, "snowfall", i), cloud: at(H, "cloud_cover", i),
  }));
  const daily = (D.time || []).map((t, i) => ({
    date: t * 1000, code: at(D, "weather_code", i), hi: at(D, "temperature_2m_max", i), lo: at(D, "temperature_2m_min", i),
    sunrise: ms(at(D, "sunrise", i)), sunset: ms(at(D, "sunset", i)), uvMax: at(D, "uv_index_max", i), precipSum: at(D, "precipitation_sum", i),
    pop: at(D, "precipitation_probability_max", i), windMax: at(D, "wind_speed_10m_max", i), snowSum: at(D, "snowfall_sum", i),
  }));
  const ctime = num(c.time) != null ? c.time * 1000 : now;
  // The 15-minute feed may include past steps: keep the 8 from the current quarter hour on.
  const minutely = (M.time || []).map((t, i) => ({ time: t * 1000, precip: at(M, "precipitation", i) }))
    .filter((p) => p.time >= ctime - 15 * 60e3 && p.precip != null).slice(0, 8);
  const current = {
    time: ctime, temp: num(c.temperature_2m), feels: num(c.apparent_temperature), humidity: num(c.relative_humidity_2m), precip: num(c.precipitation),
    code: num(c.weather_code), isDay: num(c.is_day) == null ? null : c.is_day > 0.5, cloud: num(c.cloud_cover), pressure: num(c.pressure_msl),
    wind: num(c.wind_speed_10m), windDir: num(c.wind_direction_10m), gusts: num(c.wind_gusts_10m),
  };
  // Fill gaps in "now" from the matching hour so a missing value doesn't blank a tile.
  const nowHour = hourly.find((h) => h.time <= ctime && h.time + 3600e3 > ctime);
  if (nowHour) for (const [k, hk] of [["temp", "temp"], ["feels", "feels"], ["code", "code"], ["wind", "wind"], ["gusts", "gusts"], ["isDay", "isDay"]]) if (current[k] == null) current[k] = nowHour[hk];
  return {
    place, units, offset: num(raw.utc_offset_seconds) || 0, tz: raw.timezone || "", fetchedAt: now, source: "live",
    current, minutely, hourly, daily, air: null, alerts: [], errors: {},
  };
}

export function normaliseAir(raw) {
  const c = (raw && raw.current) || {};
  const air = { aqi: num(c.us_aqi), pm25: num(c.pm2_5), pm10: num(c.pm10), ozone: num(c.ozone), grass: num(c.grass_pollen), birch: num(c.birch_pollen), ragweed: num(c.ragweed_pollen) };
  return Object.values(air).every((v) => v == null) ? null : air;
}

export function normaliseAlerts(raw) {
  return ((raw && raw.features) || []).map((f, i) => {
    const p = f.properties || {};
    return { id: p.id || f.id || String(i), event: p.event || "Weather alert", headline: p.headline || "", description: p.description || "",
      instruction: p.instruction || "", severity: p.severity || "", sender: p.senderName || "", expires: p.expires ? Date.parse(p.expires) || null : null };
  });
}

// NWS alerts only cover the United States and its territories.
export function inUS(place) {
  if (place.cc) return ["US", "PR", "GU", "VI", "AS", "MP"].includes(place.cc);
  const { lat, lon } = place;
  return (lat > 18 && lat < 72 && lon > -180 && lon < -64) || (lat > 13 && lat < 21 && lon > 144 && lon < 146);
}

const cacheKey = (place) => "wf-cache:" + place.id;
export function cached(place) { return store.get(cacheKey(place), null); }
function saveCache(place, w) {
  if (!store.set(cacheKey(place), w)) {
    // Storage full: drop other places' copies and try once more.
    try { Object.keys(localStorage).filter((k) => k.startsWith("wf-cache:") && k !== cacheKey(place)).forEach((k) => localStorage.removeItem(k)); } catch (e) { /* ignore */ }
    store.set(cacheKey(place), w);
  }
}

// Loads everything for one place. The forecast is required; air quality and alerts are optional extras.
export async function loadWeather(place, units, now = Date.now()) {
  let w;
  try {
    w = normaliseForecast(await getJSON(forecastURL(place, units)), place, units, now);
  } catch (err) {
    const old = cached(place);
    if (old) return { ...old, source: "cache", errors: { ...(old.errors || {}), forecast: true } };
    const s = sampleWeather({ units, place, now });
    s.errors = { forecast: true };
    return s;
  }
  const extras = [
    getJSON(`${ENDPOINTS.air}?${new URLSearchParams({ latitude: place.lat.toFixed(4), longitude: place.lon.toFixed(4), current: "us_aqi,pm2_5,pm10,ozone,grass_pollen,birch_pollen,ragweed_pollen", timezone: "auto" })}`, { timeout: 6000 })
      .then((r) => { w.air = normaliseAir(r); }, () => { w.errors.air = true; }),
  ];
  if (inUS(place)) {
    extras.push(getJSON(`${ENDPOINTS.alerts}?point=${place.lat.toFixed(4)},${place.lon.toFixed(4)}`, { timeout: 6000, headers: { Accept: "application/geo+json" } })
      .then((r) => { w.alerts = normaliseAlerts(r); }, (e) => { if (e.status !== 404) w.errors.alerts = true; }));
  }
  await Promise.all(extras);
  saveCache(place, w);
  return w;
}

export async function searchPlaces(name) {
  const q = new URLSearchParams({ name, count: "10", language: "en", format: "json" });
  const r = await getJSON(`${ENDPOINTS.geocode}?${q}`);
  return (r.results || []).filter((x) => num(x.latitude) != null && num(x.longitude) != null).map((x) => ({
    id: "p" + (x.id ?? `${x.latitude},${x.longitude}`), name: x.name, region: [x.admin1, x.country].filter(Boolean).join(", "),
    lat: x.latitude, lon: x.longitude, cc: x.country_code || "",
  }));
}

export async function radarFrames() {
  const r = await getJSON(ENDPOINTS.radar);
  const past = ((r.radar && r.radar.past) || []).filter((f) => f && f.path && num(f.time) != null);
  return { host: r.host || "https://tilecache.rainviewer.com", frames: past.map((f) => ({ time: f.time * 1000, path: f.path })) };
}

// ---------------- Sample data (demo mode, and the fallback when offline with nothing saved) ----------------
// Values are written in °F, mph and inches as in the design demo, then converted if needed.
export const MOODS = {
  sunny: { label: "Sunny", code: 0, t: 78, hi: 81, lo: 62, day: true, rain: 0, pop: 5 },
  clearNight: { label: "Clear night", code: 0, t: 61, hi: 79, lo: 58, day: false, rain: 0, pop: 0 },
  cloudy: { label: "Cloudy", code: 3, t: 66, hi: 69, lo: 59, day: true, rain: 0, pop: 35 },
  foggy: { label: "Fog", code: 45, t: 57, hi: 64, lo: 54, day: true, rain: 0, pop: 10 },
  rainy: { label: "Rain", code: 63, t: 63, hi: 66, lo: 58, day: true, rain: 1, pop: 90 },
  stormy: { label: "Thunderstorm", code: 95, t: 70, hi: 75, lo: 64, day: true, rain: 2, pop: 100, alert: true },
  snowy: { label: "Snow", code: 73, t: 29, hi: 32, lo: 22, day: true, rain: 1, pop: 95 },
  windy: { label: "Windy", code: 2, t: 59, hi: 63, lo: 51, day: true, rain: 0, pop: 15 },
  hot: { label: "Hot", code: 0, t: 97, hi: 101, lo: 76, day: true, rain: 0, pop: 0 },
  cold: { label: "Cold", code: 3, t: 31, hi: 35, lo: 24, day: true, rain: 0, pop: 10 },
};
function rnd(i, s) { const v = Math.sin(i * 12.9898 + s * 78.233) * 43758.5453; return v - Math.floor(v); }
const LATER = [2, 0, 63, 2, 0, 3, 63, 2, 0, 0, 2, 63, 0, 2];

export function sampleWeather({ mood = "cloudy", units = "imperial", place, now = Date.now() } = {}) {
  const w = MOODS[mood] || MOODS.cloudy, metric = units === "metric";
  const T = (f) => (metric ? Math.round(((f - 32) * 5 / 9) * 10) / 10 : f), W = (v) => (metric ? Math.round(v * 1.609) : v), P = (v) => (metric ? Math.round(v * 25.4 * 10) / 10 : v);
  const offset = -new Date(now).getTimezoneOffset() * 60;
  const today = localDay(now, offset), start = (today - 1) * 864e5 - offset * 1000;
  // Sample "now" is 2 PM today (10 PM for the clear-night sample), 20 minutes past the hour.
  const nowHr = w.day ? 14 : 22, nowHourIdx = 24 + nowHr, sampleNow = start + nowHourIdx * 3600e3 + 20 * 60e3;
  const hourly = [];
  for (let i = 0; i < 15 * 24; i++) {
    const t = start + i * 3600e3, rel = i - nowHourIdx, d = Math.floor(i / 24);
    const hr = i % 24, day = hr >= 7 && hr < 17;
    const dayShift = d <= 1 ? 0 : Math.round((rnd(d, 5) - 0.45) * 10);
    let tf = w.lo + dayShift + (w.hi - w.lo) * Math.max(0, Math.sin(((hr - 6) / 13) * Math.PI));
    if (rel === 0) tf = w.t;
    const near = rel >= 0 && rel < 10;
    let pop = near ? Math.max(0, Math.round((w.pop - rel * (mood === "rainy" ? 14 : 3) + rnd(i, 2) * 10) / 5) * 5) : 0;
    let code = near ? w.code : rel < 0 ? 2 : LATER[d % LATER.length];
    if (code === 0 && !near && rnd(i, 9) > 0.7) code = 1;
    if (!near && code === 63) pop = 55 + Math.round(rnd(i, 4) * 6) * 5;
    if (mood === "rainy" && near && pop < 40) code = 3;
    if (mood === "snowy" && rel >= 10 && rel < 30) { code = 3; tf = Math.min(tf, 33); }
    const wind = mood === "windy" && rel < 12 ? 24 : mood === "stormy" && rel < 6 ? 18 : 6 + rnd(i, 6) * 5;
    const uv = day ? Math.round((mood === "sunny" || mood === "hot" ? 9 : 3) * Math.max(0, Math.sin(((hr - 6) / 12) * Math.PI)) * 10) / 10 : 0;
    const wet = code === 63 || code === 95 || code === 73;
    hourly.push({
      time: t, temp: T(Math.round(tf)), feels: T(Math.round(tf + (mood === "hot" ? 5 : mood === "windy" || mood === "cold" ? -6 : 0))), pop,
      precip: wet && pop > 40 ? P(code === 73 ? 0.04 : 0.06) : 0, code, wind: W(Math.round(wind)), gusts: W(Math.round(wind * 1.6)), uv,
      vis: mood === "foggy" && near ? 480 : 16000, dew: T(Math.round(tf - (w.rain || (mood === "foggy" && near) ? 2 : 12))), isDay: day,
      snow: code === 73 && pop > 40 ? (metric ? 1.5 : 0.6) : 0, cloud: code >= 2 ? 85 : 10,
    });
  }
  const cur = hourly[nowHourIdx] || hourly[24];
  const qs = Math.floor(sampleNow / 900e3) * 900e3;
  const pattern = mood === "rainy" ? [70, 55, 38, 14, 0, 0, 0, 0] : mood === "stormy" ? [60, 90, 100, 80, 65, 70, 40, 30] : mood === "snowy" ? [50, 60, 55, 65, 60, 70, 62, 58] : [0, 0, 0, 0, 0, 0, 0, 0];
  const minutely = pattern.map((p, i) => ({ time: qs + i * 900e3, precip: P((p / 100) * 0.05) }));
  const daily = buildDaily(hourly, start);
  return {
    place: place || { id: "sample", name: "Sample place", region: "", lat: 10.3, lon: -84.8 }, units, offset, tz: "", fetchedAt: sampleNow, source: "sample", mood,
    current: { time: sampleNow, temp: cur.temp, feels: cur.feels, humidity: w.rain ? 92 : mood === "hot" ? 38 : 68, precip: cur.precip, code: cur.code, isDay: w.day,
      cloud: cur.cloud, pressure: 1014, wind: cur.wind, windDir: 45, gusts: cur.gusts },
    minutely, hourly, daily,
    air: { aqi: 42, pm25: 9, pm10: 15, ozone: 61, grass: null, birch: null, ragweed: null },
    alerts: w.alert ? [{ id: "sample", event: "Severe Thunderstorm Warning", headline: "Sample alert for this demo", description: "This is sample text. In the app, the US National Weather Service writes this.", instruction: "", severity: "Severe", sender: "Sample", expires: now + 3 * 3600e3 }] : [],
    errors: {},
  };
}

function buildDaily(hourly, start) {
  const out = [];
  for (let d = 0; d < 15; d++) {
    const hs = hourly.slice(d * 24, d * 24 + 24);
    if (!hs.length) break;
    const temps = hs.map((h) => h.temp), sev = hs.slice().sort((a, b) => b.pop - a.pop || b.code - a.code)[0];
    const date = start + d * 864e5;
    out.push({ date, code: sev.pop >= 40 ? sev.code : hs[13].code, hi: Math.max(...temps), lo: Math.min(...temps), sunrise: date + 6.9 * 3600e3, sunset: date + 16.9 * 3600e3,
      uvMax: Math.max(...hs.map((h) => h.uv)), precipSum: Math.round(hs.reduce((s, h) => s + h.precip, 0) * 100) / 100, pop: Math.max(...hs.map((h) => h.pop)),
      windMax: Math.max(...hs.map((h) => h.wind)), snowSum: Math.round(hs.reduce((s, h) => s + h.snow, 0) * 10) / 10 });
  }
  return out;
}
