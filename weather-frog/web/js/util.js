// Small helpers shared by every screen.
export const $ = (id) => document.getElementById(id);
export const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
export const num = (v) => (typeof v === "number" && isFinite(v) ? v : null);
export const round = (v) => (num(v) == null ? null : Math.round(v));

// localStorage can throw (private mode, quota, disabled): never let that break the app.
export const store = {
  get(key, fallback) {
    try { const v = localStorage.getItem(key); return v == null ? fallback : JSON.parse(v); } catch (e) { return fallback; }
  },
  set(key, value) {
    try { localStorage.setItem(key, JSON.stringify(value)); return true; } catch (e) { return false; }
  },
  del(key) { try { localStorage.removeItem(key); } catch (e) { /* ignore */ } },
};

// Times are formatted in the place's own time zone, using the fixed UTC offset the forecast gives.
// Shifting by the offset and formatting as UTC avoids depending on the browser's time zone data.
const shifted = (ms, off) => new Date(ms + (off || 0) * 1000);
const fmt = (opts) => new Intl.DateTimeFormat("en-US", { timeZone: "UTC", ...opts });
const F = {
  hour: fmt({ hour: "numeric" }),
  time: fmt({ hour: "numeric", minute: "2-digit" }),
  wd: fmt({ weekday: "short" }),
  wdl: fmt({ weekday: "long" }),
  date: fmt({ weekday: "long", month: "long", day: "numeric" }),
};
export const fmtHour = (ms, off) => F.hour.format(shifted(ms, off));
export const fmtTime = (ms, off) => F.time.format(shifted(ms, off));
export const localDay = (ms, off) => Math.floor((ms + (off || 0) * 1000) / 864e5);
export const localHour = (ms, off) => shifted(ms, off).getUTCHours();
export function fmtDay(ms, off, now, long) {
  const d = localDay(ms, off) - localDay(now, off);
  if (d === 0) return "Today";
  if (d === 1 && long) return "Tomorrow";
  if (d === -1) return "Yesterday";
  return (long ? F.wdl : F.wd).format(shifted(ms, off));
}
export const fmtDate = (ms, off) => F.date.format(shifted(ms, off));
export const fmtWeekday = (ms, off) => F.wdl.format(shifted(ms, off));
// "Today", "Tonight", "Tomorrow" and "Yesterday" in the middle of a sentence: "Until today at 6:00 PM".
export const midSentence = (day) => (/^(Today|Tonight|Tomorrow|Yesterday)$/.test(day) ? day.toLowerCase() : day);

export function ago(ms, now) {
  const m = Math.max(0, Math.round((now - ms) / 60000));
  if (m < 2) return "just now";
  if (m < 60) return m + " minutes ago";
  const h = Math.round(m / 60);
  if (h < 36) return h === 1 ? "1 hour ago" : h + " hours ago";
  const d = Math.round(h / 24);
  return d === 1 ? "1 day ago" : d + " days ago";
}

export const U = (units) => units === "metric"
  ? { metric: true, wind: "km/h", precip: "mm", snow: "cm", temp: "°C" }
  : { metric: false, wind: "mph", precip: "in", snow: "in", temp: "°F" };

export const deg = (v) => (num(v) == null ? "–" : Math.round(v) + "°");
export function precipText(v, units) {
  if (num(v) == null) return "–";
  return units === "metric" ? v.toFixed(1) + " mm" : v.toFixed(2) + " in";
}
export function snowText(v, units) {
  if (num(v) == null) return "–";
  return units === "metric" ? (v < 1 ? v.toFixed(1) : Math.round(v)) + " cm" : (v < 1 ? v.toFixed(1) : Math.round(v)) + " in";
}
export function compass(d) {
  if (num(d) == null) return "";
  const names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];
  return names[Math.max(0, Math.min(7, Math.floor(((d + 22.5) % 360) / 45)))];
}
const COMPASS_WORDS = { N: "north", NE: "northeast", E: "east", SE: "southeast", S: "south", SW: "southwest", W: "west", NW: "northwest" };
export const compassWord = (d) => COMPASS_WORDS[compass(d)] || "";
export function pressureText(hPa, units) {
  if (num(hPa) == null) return "–";
  return units === "metric" ? Math.round(hPa) + " hPa" : (hPa * 0.02953).toFixed(2) + " inHg";
}
// The forecast feed gives visibility in meters for metric units and in feet for imperial ones.
export function visText(d, units) {
  if (num(d) == null) return "–";
  if (units === "metric") { const km = d / 1000; return (km >= 10 ? Math.round(km) : km.toFixed(1)) + " km"; }
  const mi = d / 5280; return (mi >= 10 ? Math.round(mi) : mi.toFixed(1)) + " mi";
}
export const toF = (v, units) => (units === "metric" ? v * 9 / 5 + 32 : v);
export const toMph = (v, units) => (units === "metric" ? v / 1.609 : v);
