// Outdoor planner: the 26 activities, hour scores, best windows and what to wear.
// Same table as the design demo and the same rules as the iPhone app (Core/ActivityPlanner.swift).
import { condKind, isFreezing } from "./brain.js";
import { num, toF, toMph, fmtHour, fmtDay, localDay, localHour } from "./util.js";

// [id, name, icon, comfort low °F, comfort high °F, max wind mph, rain sensitivity, light, exertion °F, extras]
// Numbers match the iPhone app. Exertion only changes what to wear, not the score.
export const ACTS = [["walk","Walk","🚶",45,78,22,.7,"day",4,[]],["run","Run","🏃",38,65,20,.5,"day",15,[]],["hike","Hike","🥾",45,75,20,.8,"day",8,["Sturdy shoes","A spare layer and water"]],
 ["bike","Bike ride","🚲",50,80,15,.9,"day",6,["Helmet"]],["dog","Dog walk","🐕",40,78,25,.6,"any",3,[]],["playground","Playground","🛝",50,82,20,.9,"day",5,[]],
 ["picnic","Picnic","🧺",62,84,12,1,"day",-3,["A blanket to sit on"]],["dining","Eat outside","🍽️",62,84,12,1,"any",-4,[]],["bbq","Barbecue","🔥",58,88,15,.9,"any",0,[]],
 ["beach","Beach day","🏖️",74,92,15,1,"day",0,["Swimsuit and towel","Shade and water"]],["swim","Outdoor pool","🏊",76,95,18,.6,"day",0,["Swimsuit and towel"]],
 ["paddle","Kayak or paddleboard","🛶",65,88,10,.8,"day",4,["Life jacket","Quick-drying layers"]],["fishing","Fishing","🎣",50,82,14,.5,"day",-4,["A hat"]],
 ["garden","Gardening","🌱",50,80,20,.8,"day",5,["Gardening gloves"]],["yard","Yard work","🧰",45,78,20,.9,"day",8,["Work gloves"]],["golf","Golf","⛳",55,84,14,.9,"day",2,[]],
 ["tennis","Tennis or pickleball","🎾",50,80,12,1,"day",10,[]],["teamsport","Soccer and field sports","⚽",45,78,20,.6,"day",12,[]],
 ["ski","Ski or snowboard","⛷️",10,36,22,.2,"day",8,["Goggles","Waterproof ski jacket, pants and gloves"]],["sled","Sledding and snow play","🛷",15,36,18,.2,"day",5,["Snow pants, gloves and boots"]],
 ["birds","Birdwatching","🐦",45,80,14,.8,"day",-3,["Binoculars"]],["photo","Photography","📷",40,82,20,.7,"any",-2,[]],
 ["stars","Stargazing","✨",45,80,15,1,"dark",-8,["Bring one more warm layer than you think. You'll be sitting still."]],["camp","Evening at camp","⛺",50,78,14,.9,"any",-4,["A warm layer for after dark"]],
 ["laundry","Dry laundry outside","👕",55,100,25,1,"day",0,[]],["carwash","Wash the car","🚗",50,85,20,1,"day",0,[]]];

// Things the forecast can't tell us for an activity, said plainly (same text as the iPhone app).
export function caveat(id) {
  if (["beach", "swim", "paddle", "fishing"].includes(id)) return "This only looks at the air and sky. It doesn't know about water temperature, waves, tides or currents.";
  if (["ski", "sled"].includes(id)) return "This only looks at the air and sky. It doesn't know about snow on the ground, ski lifts or avalanche danger.";
  if (["hike", "camp"].includes(id)) return "The weather can be very different higher up a hill or mountain.";
  if (id === "stars") return "This only looks at clouds. It doesn't know about moonlight or city lights.";
  return null;
}

// Activities people add themselves. Stored as {id, name, lo, hi (°F), rain: "little"|"some"|"lot", day: bool}.
export const RAIN_LEVELS = { little: [0.4, "A little"], some: [0.7, "Somewhat"], lot: [1, "A lot"] };
let CUSTOM = [];
export const customToAct = (c) => [c.id, c.name, "🎯", c.lo, c.hi, 20, (RAIN_LEVELS[c.rain] || RAIN_LEVELS.some)[0], c.day ? "day" : "any", 4, []];
export function setCustom(list) { CUSTOM = (list || []).map(customToAct); }
export const isCustom = (id) => CUSTOM.some((a) => a[0] === id);
export const allActs = () => ACTS.concat(CUSTOM);
export const act = (id) => ACTS.find((a) => a[0] === id) || CUSTOM.find((a) => a[0] === id);

export function score(a, h, units) {
  const kind = condKind(h.code), isDay = h.isDay !== false;
  if (kind === "storm") return { s: 0, l: "Thunderstorms" };
  if (a[7] === "day" && !isDay) return { s: 0, l: "After dark" };
  if (a[7] === "dark" && isDay) return { s: 0, l: "Before dark" };
  const f = [];
  const feelsRaw = num(h.feels) ?? num(h.temp);
  if (feelsRaw != null) {
    // Plain feels-like temperature: best mid-range, a little less at the edges, none 25°F outside the range.
    const feels = toF(feelsRaw, units), lo = a[3], hi = a[4];
    if (feels >= lo && feels <= hi) {
      const mid = (lo + hi) / 2, half = Math.max((hi - lo) / 2, 1);
      f.push([0.88 + 0.12 * (1 - Math.abs(feels - mid) / half), "Temperature"]);
    } else if (feels < lo) f.push([Math.max(0, 1 - (lo - feels) / 25), "Too cold"]);
    else f.push([Math.max(0, 1 - (feels - hi) / 25), "Too hot"]);
  }
  const pop = num(h.pop) || 0;
  let wet = Math.min(1, pop / 100);
  const amount = units === "metric" ? (num(h.precip) || 0) / 25.4 : (num(h.precip) || 0);
  if (amount > 0.02) wet = Math.max(wet, 0.8);
  if (kind === "snow" && a[4] <= 36) wet *= 0.3;
  f.push([1 - wet * a[6], kind === "snow" ? "Snow" : pop >= 50 || amount > 0.02 ? "Rain likely" : "Chance of rain"]);
  const wind = Math.max(toMph(num(h.wind) || 0, units), toMph(num(h.gusts) || 0, units) * 0.7);
  f.push([1 - Math.min(1, Math.max(0, (wind - a[5] * 0.6) / a[5])), "Too windy"]);
  if (a[0] === "stars") f.push([kind === "clear" ? 1 : kind === "partlyCloudy" ? 0.65 : 0.15, "Too cloudy"]);
  if (kind === "fog") f.push([0.7, "Fog"]);
  const uv = num(h.uv) || 0;
  if (isDay && a[7] !== "dark" && uv >= 8) f.push([uv >= 10 ? 0.8 : 0.9, `Strong sun (UV ${Math.round(uv)})`]);
  let p = 1, worst = [1, null];
  for (const x of f) { p *= x[0]; if (x[0] < worst[0]) worst = x; }
  return { s: Math.round(p * 100), l: worst[0] < 0.8 ? worst[1] : null };
}

export function scores(a, hours, units) {
  return hours.map((h) => ({ ...score(a, h, units), time: h.time }));
}

// Runs of consecutive good hours, best first (at most `limit`), then back in time order.
// With the place's UTC offset, a stretch never runs past local midnight.
export function windows(sc, threshold = 65, limit = 3, off = null) {
  const found = []; let run = [];
  const close = () => {
    if (!run.length) return;
    const avg = run.reduce((x, y) => x + y.s, 0) / run.length;
    found.push({ start: run[0].time, end: run[run.length - 1].time + 3600e3, s: Math.round(avg) });
    run = [];
  };
  for (const x of sc) {
    if (x.s >= threshold) {
      const last = run[run.length - 1];
      if (last && x.time - last.time > 3700e3) close();
      else if (last && off != null && localDay(x.time, off) !== localDay(last.time, off)) close();
      run.push(x);
    } else close();
  }
  close();
  return found.sort((x, y) => y.s - x.s || x.start - y.start).slice(0, limit).sort((x, y) => x.start - y.start);
}

export function rating(s) {
  return s >= 85 ? ["Great", "great", "●●●"] : s >= 65 ? ["Good", "good", "●●○"] : s >= 45 ? ["Fair", "fair", "●○○"] : ["Poor", "poor", "○○○"];
}

// "Today", "Tonight" (today from 6 PM), "Tomorrow" or a weekday, in the place's time.
export function dayPart(ms, off, now) {
  const d = localDay(ms, off) - localDay(now, off);
  if (d === 0) return localHour(ms, off) >= 18 ? "Tonight" : "Today";
  if (d === 1) return "Tomorrow";
  return fmtDay(ms, off, now);
}

// "Today 4 PM to 7 PM", "Tonight 8 PM to 12 AM", "Tomorrow 7 AM to 11 AM", "Thu 9 AM to 1 PM"
export function winText(wn, off, now) {
  return `${dayPart(wn.start, off, now)} ${fmtHour(wn.start, off)} to ${fmtHour(wn.end, off)}`;
}

export function outfit(a, h, units) {
  const feels = toF(num(h.feels) ?? num(h.temp) ?? 60, units) + a[8];
  const wind = Math.max(toMph(num(h.wind) || 0, units), toMph(num(h.gusts) || 0, units) * 0.7);
  const kind = condKind(h.code), pop = num(h.pop) || 0, uv = num(h.uv) || 0, o = [];
  o.push(feels >= 80 ? "Light, cool top and shorts" : feels >= 65 ? "T-shirt with shorts or light pants" : feels >= 50 ? "Long sleeves or a light layer"
    : feels >= 38 ? "Jacket or fleece over a long-sleeve shirt" : feels >= 25 ? "Warm coat, hat and gloves" : "Very warm coat, warm layers underneath, hat, gloves and warm boots");
  if (feels >= 90) o.push("Water to drink");
  if (isFreezing(h.code)) o.push("Waterproof jacket and boots with a good grip");
  else if (kind === "snow") o.push("Waterproof boots and jacket");
  else if (pop >= 70 || kind === "rain") o.push("Rain jacket and shoes that can get wet");
  else if (pop >= 40 || kind === "drizzle") o.push("A light rain jacket, just in case");
  if (wind >= 18) o.push("Windproof jacket");
  if (h.isDay !== false) { if (uv >= 6) o.push("Sunscreen, sunglasses and a hat"); else if (uv >= 3) o.push("Sunscreen"); }
  else if (a[7] !== "day") o.push("A light or something reflective");
  if (a[0] === "bike" && feels < 50) o.push("Warm gloves");
  return o.concat(a[9]);
}

// What to take along for the rest of the day: things the weather later will call for that "now" does not.
// `now` is the hour being dressed for, `later` the hours after it, `when(hour)` writes an hour's clock time.
export function bringLater(now, later, units, when) {
  const F = (h) => toF(num(h.feels) ?? num(h.temp) ?? 60, units);
  const band = (f) => (f >= 80 ? 5 : f >= 65 ? 4 : f >= 50 ? 3 : f >= 38 ? 2 : f >= 25 ? 1 : 0);
  const windOf = (h) => Math.max(toMph(num(h.wind) || 0, units), toMph(num(h.gusts) || 0, units) * 0.7);
  const wet = (h) => { const k = condKind(h.code); return k === "rain" || k === "storm" || k === "drizzle" || (num(h.pop) || 0) >= 50; };
  const shown = (h) => Math.round(num(h.feels) ?? num(h.temp) ?? 0) + "°";
  const o = [];
  if (!later.length) return o;
  const nowF = F(now), cold = later.reduce((m, h) => (F(h) < F(m) ? h : m)), warm = later.reduce((m, h) => (F(h) > F(m) ? h : m));
  if (F(cold) <= nowF - 8 && band(F(cold)) < band(nowF) && band(F(cold)) < 4) {
    const layer = ["Your warmest coat, hat and gloves", "A warm coat, hat and gloves", "A jacket or fleece", "A light layer or long sleeves"][band(F(cold))];
    o.push(`${layer}: it will feel like ${shown(cold)} around ${when(cold)}`);
  }
  if (F(warm) >= nowF + 10 && band(F(warm)) > band(nowF)) o.push(`Layers you can take off: it warms up to about ${shown(warm)} by ${when(warm)}`);
  const kindNow = condKind(now.code);
  const soaking = later.filter((h) => { const k = condKind(h.code); return k === "rain" || k === "storm"; });
  const heavy = soaking.length >= 2 || soaking.some((h) => (num(h.pop) || 0) >= 80);
  const storm = later.find((h) => condKind(h.code) === "storm"), icy = later.find((h) => isFreezing(h.code));
  const snow = later.find((h) => condKind(h.code) === "snow"), rain = later.find(wet);
  if (storm && kindNow !== "storm") o.push(`Thunderstorms possible around ${when(storm)}: plan to be indoors then`);
  else if (icy && !isFreezing(now.code)) o.push(`Boots with a good grip: freezing rain around ${when(icy)}`);
  else if (snow && kindNow !== "snow") o.push(`Waterproof boots and gloves: snow around ${when(snow)}`);
  else if (rain && !wet(now)) {
    o.push(`An umbrella or rain jacket: rain is likely around ${when(rain)}`);
    if (heavy) o.push("Rain boots: it could get very wet");
  } else if (heavy && kindNow !== "rain" && kindNow !== "storm") {
    // Only drizzle now, proper rain later.
    o.push(`A rain jacket and rain boots: heavier rain around ${when(soaking[0])}`);
  }
  const windy = later.find((h) => windOf(h) >= 18);
  if (windy && windOf(now) < 18) o.push(`A windproof layer: it gets windy around ${when(windy)}`);
  const sunny = later.find((h) => h.isDay !== false && (num(h.uv) || 0) >= 6);
  if (sunny && (num(now.uv) || 0) < 3) o.push(`Sunscreen and a hat: strong sun around ${when(sunny)}`);
  return o;
}

// Summary for one activity over the next 48 hours.
export function plan(a, hours, units, off = null) {
  const sc = scores(a, hours, units), wn = windows(sc, 65, 3, off);
  const best = wn.length ? Math.max(...wn.map((x) => x.s)) : Math.max(0, ...sc.map((x) => x.s));
  const top = wn.slice().sort((x, y) => y.s - x.s)[0] || null;
  return { a, sc, wn, best, top };
}

// The best day this week: the day (from today, up to 7 days) whose best window scores highest.
export function bestDay(a, w, now) {
  const today = localDay(now, w.offset);
  const byDay = new Map();
  for (const h of w.hourly) {
    if (h.time < now - 3600e3) continue;
    const d = localDay(h.time, w.offset);
    if (d - today > 6) break;
    if (!byDay.has(d)) byDay.set(d, []);
    byDay.get(d).push(h);
  }
  let best = null;
  for (const [, hs] of byDay) {
    const wn = windows(scores(a, hs, w.units), 65, 1, w.offset)[0];
    if (wn && (!best || wn.s > best.s)) best = wn;
  }
  return best;
}
