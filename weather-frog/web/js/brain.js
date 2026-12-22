// Turns numbers into plain words: conditions, the animals' mood, the one-sentence verdict,
// sun and moon. Ported from the iPhone app (Core/Models.swift, Core/FrogBrain.swift).
import { num, toF, toMph, fmtHour, fmtTime, fmtDay, localDay, U } from "./util.js";

export function condKind(code) {
  if (code == null) return "cloudy";
  if (code === 0 || code === 1) return "clear";
  if (code === 2) return "partlyCloudy";
  if (code === 3) return "cloudy";
  if (code === 45 || code === 48) return "fog";
  if (code >= 51 && code <= 57) return "drizzle";
  if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return "rain";
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return "snow";
  if (code >= 95 && code <= 99) return "storm";
  return "cloudy";
}

// Freezing drizzle or freezing rain: it looks like rain and turns to ice where it lands.
export const isFreezing = (code) => code === 56 || code === 57 || code === 66 || code === 67;

const TITLES = { 0: ["Sunny", "Clear"], 1: ["Mostly sunny", "Mostly clear"], 2: "Partly cloudy", 3: "Cloudy", 45: "Fog", 48: "Fog",
  51: "Drizzle", 53: "Drizzle", 55: "Drizzle", 56: "Freezing drizzle", 57: "Freezing drizzle", 61: "Light rain", 63: "Rain", 65: "Heavy rain",
  66: "Freezing rain", 67: "Freezing rain", 71: "Light snow", 73: "Snow", 75: "Heavy snow", 77: "Light snow", 80: "Showers", 81: "Showers",
  82: "Heavy showers", 85: "Snow showers", 86: "Snow showers", 95: "Thunderstorm", 96: "Thunderstorm with hail", 99: "Thunderstorm with hail" };
export function condTitle(code, isDay) {
  const t = TITLES[code];
  if (!t) return "Cloudy";
  return Array.isArray(t) ? t[isDay === false ? 1 : 0] : t;
}
export function condIcon(code, isDay) {
  switch (condKind(code)) {
    case "clear": return isDay === false ? "🌙" : "☀️";
    case "partlyCloudy": return isDay === false ? "☁️" : "⛅️";
    case "fog": return "🌫️";
    case "drizzle": return "🌦️";
    case "rain": return "🌧️";
    case "snow": return "🌨️";
    case "storm": return "⛈️";
    default: return "☁️";
  }
}

// Which kind of weather the scene shows (and so how the animals look). Works for "now" or any forecast hour.
export function moodFor(p, units) {
  const kind = condKind(p.code);
  if (kind === "storm") return "stormy";
  if (kind === "snow") return "snowy";
  if (kind === "rain" || kind === "drizzle") return "rainy";
  if (kind === "fog") return "foggy";
  // How it feels comes first: on a freezing, windy day the cold is what matters, and wind is why it feels so.
  const t = num(p.feels) ?? num(p.temp), w = num(p.wind);
  if (t != null && toF(t, units) >= 88) return "hot";
  if (t != null && toF(t, units) <= 36) return "cold";
  if (w != null && toMph(w, units) >= 22) return "windy";
  if (kind === "cloudy") return "cloudy";
  return p.isDay === false ? "clearNight" : "sunny";
}

// Colors per mood (design review round 1, section 2.0): sky top, sky middle, horizon, ground far, mid, near,
// sheet (the content background), card, secondary text, and the header scrim strength.
export const MOOD_COLORS = {
  sunny:      ["#2C7BD6", "#5AA6EC", "#A9DAF7", "#A8D49A", "#7DBB6E", "#569E4F", "#2F5F3A", "#1F5F9E", "#CFE6FA", 0.40],
  clearNight: ["#0B1030", "#18204A", "#2E3A72", "#2F5A58", "#234A44", "#183A33", "#0F2724", "#1B2250", "#C9CDF0", 0.12],
  cloudy:     ["#5A7190", "#7F93AC", "#B7C5D4", "#9DBE9E", "#7CA67F", "#5C8D62", "#31503A", "#3E5068", "#D5DEE8", 0.40],
  foggy:      ["#7D8A97", "#9CA7B2", "#CBD2D8", "#C2CCC6", "#9FB3A6", "#7E9A87", "#3E5248", "#4A5560", "#DCE1E6", 0.46],
  rainy:      ["#34496A", "#4F6687", "#7F93AE", "#7EA18A", "#5F8A6E", "#46745A", "#24402F", "#2B3D57", "#C8D6E8", 0.28],
  stormy:     ["#15162A", "#2A2C45", "#4D4F6B", "#5C7D6B", "#45695A", "#33574A", "#1A2C26", "#1E1F33", "#C9CAE0", 0.12],
  snowy:      ["#5F7FA6", "#8EA9C9", "#D4E2F0", "#E6EEF6", "#EEF3F9", "#F8FAFD", "#3D5A7D", "#3D5A7D", "#D6E3F2", 0.44],
  windy:      ["#4E6F96", "#7C9BBE", "#BFD3E6", "#A3C88F", "#7FB06C", "#5B9550", "#2F553A", "#3E5068", "#D5DEE8", 0.40],
  hot:        ["#C8641E", "#E8893A", "#FBC879", "#E2C27C", "#CDA65A", "#B08840", "#5A3A1A", "#8A4317", "#FBE3CF", 0.42],
  cold:       ["#4F6C8E", "#7D97B5", "#C8D8E8", "#B9C9BE", "#96AE9F", "#748F7F", "#34506E", "#34506E", "#D3E1F0", 0.40],
};
// Hours from now on (the feed starts at local midnight yesterday).
export const nowOf = (w) => (w.source === "sample" ? w.current.time : Math.max(Date.now(), w.current.time));
export function upcoming(w, count = 48, now = nowOf(w)) {
  const start = now - 3600e3;
  return w.hourly.filter((h) => h.time > start).slice(0, count);
}
// Daily rows: index 0 is yesterday when the feed includes it.
export function todayIndex(w, now) {
  const d = localDay(now, w.offset);
  const i = w.daily.findIndex((x) => localDay(x.date + 43200e3, w.offset) === d);
  return i < 0 ? 0 : i;
}

export function rainSentence(w) {
  const pts = w.minutely;
  if (!pts || pts.length < 2) return null;
  const wet = pts.map((p) => (num(p.precip) || 0) > 0.0005);
  const word = condKind(w.current.code) === "snow" ? "Snow" : "Rain";
  const mins = (t) => Math.max(5, Math.floor((t - w.current.time) / 60000 / 5) * 5);
  if (wet[0]) {
    const stop = wet.indexOf(false);
    return stop >= 0 ? `${word} stopping in about ${mins(pts[stop].time)} min.` : `${word} for at least the next 2 hours.`;
  }
  const start = wet.indexOf(true);
  return start >= 0 ? `${word} starting in about ${mins(pts[start].time)} min.` : null;
}

// When the current rain or snow stops, from the hourly forecast (within 12 hours), or null.
function wetUntil(w, now) {
  const hs = upcoming(w, 13, now).slice(1);
  const stop = hs.find((h) => !["rain", "drizzle", "snow", "storm"].includes(condKind(h.code)) && (num(h.pop) || 0) < 50);
  return stop ? fmtHour(stop.time, w.offset) : null;
}

// Shown above every official weather alert, whose own wording is kept as it is (same words as the iPhone app).
export const KID_ALERT_LINE = "There is an official weather alert. Ask a grown-up to read it with you.";
export const FREEZING_LINE = "Freezing rain. Paths and steps may be icy, so walk carefully.";

// False near the poles when the sun does not rise or does not set that day (the feed then gives no real times).
export const hasSunTimes = (d) => !!d && num(d.sunrise) != null && num(d.sunset) != null && d.sunset - d.sunrise > 60e3 && d.sunrise > 864e5;

// The one plain sentence shown first on the Forecast screen. Facts only, no safety or health advice.
export function verdict(w, now) {
  const off = w.offset;
  if (w.alerts && w.alerts.length) {
    const a = w.alerts[0];
    return a.expires ? `${a.event} until ${fmtDay(a.expires, off, now) === "Today" ? "" : fmtDay(a.expires, off, now) + " "}${fmtTime(a.expires, off)}.` : `${a.event} in effect.`;
  }
  const c = w.current;
  if (isFreezing(c.code)) return FREEZING_LINE;
  // In a thunderstorm the thunder matters more than how long the rain lasts.
  const r = condKind(c.code) === "storm" ? null : rainSentence(w);
  if (r) return r;
  const u = U(w.units), m = moodFor(c, w.units), parts = [];
  const feels = num(c.feels) ?? num(c.temp);
  switch (m) {
    case "sunny": parts.push("Sunny and dry."); break;
    case "clearNight": parts.push("Clear skies tonight."); break;
    case "cloudy": parts.push("Gray clouds. No rain right now."); break;
    case "foggy": parts.push("Foggy. It's hard to see far."); break;
    case "rainy": { const t = wetUntil(w, now); parts.push(t ? `Rain until about ${t}.` : "Rain on and off."); break; }
    case "stormy": parts.push("Thunderstorms nearby."); break;
    case "snowy": { const t = wetUntil(w, now); parts.push(t ? `Snow until about ${t}.` : "Snow is falling."); break; }
    case "windy": parts.push(`Windy, with gusts up to ${Math.round(num(c.gusts) ?? num(c.wind) ?? 0)} ${u.wind}.`); break;
    case "hot": parts.push(`Hot. Feels like ${Math.round(feels)}°.`); break;
    case "cold": parts.push(`Cold. Feels like ${Math.round(feels)}°.`); break;
  }
  const next = upcoming(w, 12, now).find((h) => (num(h.pop) || 0) >= 60);
  const ti = todayIndex(w, now), today = w.daily[ti], yest = ti > 0 ? w.daily[ti - 1] : null, tomorrow = w.daily[ti + 1];
  const th = u.metric ? 3.5 : 6;
  if (next && m !== "rainy" && m !== "stormy") parts.push(`Rain likely from about ${fmtHour(next.time, off)}.`);
  else if (today && yest && num(today.hi) != null && num(yest.hi) != null && Math.abs(today.hi - yest.hi) >= th) {
    const ch = today.hi - yest.hi;
    parts.push(`About ${Math.round(Math.abs(ch))}° ${ch > 0 ? "warmer" : "cooler"} than yesterday.`);
  } else if (today && tomorrow && num(today.hi) != null && num(tomorrow.hi) != null) {
    const ch = tomorrow.hi - today.hi;
    if (ch >= th) parts.push(`Tomorrow about ${Math.round(ch)}° warmer.`);
    else if (ch <= -th) parts.push(`Tomorrow about ${Math.round(-ch)}° cooler.`);
  }
  if (parts.length < 2 && today && (num(today.uvMax) || 0) >= 8 && c.isDay !== false) parts.push("The sun is very strong around midday.");
  return parts.slice(0, 2).join(" ");
}

// "Today will be about 6° warmer than yesterday." Uses the past day the forecast includes.
export function vsYesterday(w, now) {
  const ti = todayIndex(w, now);
  if (ti < 1) return null;
  const y = w.daily[ti - 1], t = w.daily[ti];
  if (num(y.hi) == null || num(t.hi) == null) return null;
  const d = Math.round(t.hi - y.hi), small = U(w.units).metric ? 1 : 2;
  if (Math.abs(d) < small) return "Today's high is about the same as yesterday's.";
  return `Today will be about ${Math.abs(d)}° ${d > 0 ? "warmer" : "cooler"} than yesterday.`;
}

// ---- Air ----
export function aqiCategory(v) {
  if (num(v) == null) return null;
  if (v < 51) return "Good"; if (v < 101) return "Moderate"; if (v < 151) return "Unhealthy for sensitive groups";
  if (v < 201) return "Unhealthy"; if (v < 301) return "Very unhealthy"; return "Hazardous";
}
// Pollen grains per cubic metre: rough bands used by European pollen services.
export function pollenLevel(v) {
  if (num(v) == null) return null;
  if (v < 1) return "None"; if (v < 20) return "Low"; if (v < 100) return "Moderate"; if (v < 500) return "High"; return "Very high";
}
export function uvWord(v) {
  if (num(v) == null) return "";
  if (v < 3) return "Low"; if (v < 6) return "Moderate"; if (v < 8) return "High"; if (v < 11) return "Very high"; return "Extreme";
}

// ---- Moon ----
export function moonPhase(ms) {
  const days = (ms - 947182440000) / 864e5, c = days / 29.530588853;
  return c - Math.floor(c);
}
export function moonName(p) {
  if (p < 0.03 || p >= 0.97) return "New moon"; if (p < 0.22) return "Waxing crescent"; if (p < 0.28) return "First quarter";
  if (p < 0.47) return "Waxing gibbous"; if (p < 0.53) return "Full moon"; if (p < 0.72) return "Waning gibbous";
  if (p < 0.78) return "Last quarter"; return "Waning crescent";
}
export const moonLit = (p) => (1 - Math.cos(2 * Math.PI * p)) / 2;

// ---- Sun: golden hour (sun between 6° above and 4° below the horizon) and blue hour (4° to 6° below) ----
const RAD = Math.PI / 180;
export function sunElevation(ms, lat, lon) {
  const n = (ms - 946728000000) / 864e5;
  const L = (280.46 + 0.9856474 * n) % 360, g = (357.528 + 0.9856003 * n) * RAD;
  const lam = (L + 1.915 * Math.sin(g) + 0.02 * Math.sin(2 * g)) * RAD, eps = (23.439 - 0.0000004 * n) * RAD;
  const ra = Math.atan2(Math.cos(eps) * Math.sin(lam), Math.cos(lam)), dec = Math.asin(Math.sin(eps) * Math.sin(lam));
  const gmst = ((18.697374558 + 24.06570982441908 * n) % 24 + 24) % 24;
  const ha = (gmst * 15 + lon) * RAD - ra;
  return Math.asin(Math.sin(lat * RAD) * Math.sin(dec) + Math.cos(lat * RAD) * Math.cos(dec) * Math.cos(ha)) / RAD;
}
export function lightTimes(dayStartMs, lat, lon) {
  const step = 120e3, cross = { up: {}, down: {} }, levels = [6, -4, -6];
  let prev = sunElevation(dayStartMs, lat, lon);
  for (let t = dayStartMs + step; t <= dayStartMs + 864e5; t += step) {
    const e = sunElevation(t, lat, lon);
    for (const l of levels) {
      if (prev < l && e >= l && cross.up[l] == null) cross.up[l] = t;
      if (prev >= l && e < l && cross.down[l] == null) cross.down[l] = t;
    }
    prev = e;
  }
  const span = (a, b) => (a != null && b != null && b > a ? [a, b] : null);
  return {
    morningBlue: span(cross.up[-6], cross.up[-4]), morningGolden: span(cross.up[-4], cross.up[6]),
    eveningGolden: span(cross.down[6], cross.down[-4]), eveningBlue: span(cross.down[-4], cross.down[-6]),
  };
}
export const spanText = (s, off) => (s ? `${fmtTime(s[0], off)} to ${fmtTime(s[1], off)}` : null);

