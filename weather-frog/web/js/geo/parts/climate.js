// Part "Weather and climate": the weather right now at parts.climate.liveAt beside the child's own (weather.js),
// the facts, a seasons strip, and the climate through the year (12 small bars for rain and a line for
// temperature). From b3 the climate graph reader is offered under the part (country.js adds its button).
import { mountLive } from "../weather.js";
import { el, partData, factsBlock, endMark, list, tx, bandOf, monthsOK, climateSVG, MONTHS, isNum, COMING } from "../gc-kit.js";

// Month numbers 1..12 -> "January to April" (a run) or "May, June and July".
export function monthRun(ms) {
  const m = list(ms).filter((x) => isNum(x) && x >= 1 && x <= 12);
  if (!m.length) return "";
  if (m.length === 12) return "all year";
  const s = [...new Set(m)];
  const run = s.every((x, i) => i === 0 || x === s[i - 1] + 1 || (s[i - 1] === 12 && x === 1));
  if (run && s.length > 2) return `${MONTHS[s[0] - 1]} to ${MONTHS[s[s.length - 1] - 1]}`;
  const names = s.map((x) => MONTHS[x - 1]);
  return names.length === 1 ? names[0] : `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}`;
}

function seasonsStrip(ctx, seasons) {
  const ss = list(seasons).filter((s) => s && s.name && list(s.months).length);
  if (!ss.length) return null;
  const wrap = el("div", { class: "gc-seasons" });
  const strip = el("div", { class: "gc-season-strip", "aria-hidden": "true" });
  for (let m = 1; m <= 12; m++) {
    const i = ss.findIndex((s) => s.months.includes(m));
    strip.appendChild(el("span", { class: `gc-season-cell gc-s${i < 0 ? "x" : i % 4}`, title: MONTHS[m - 1] },
      el("b", {}, MONTHS[m - 1][0]), el("i", {}, i < 0 ? "" : String(ss[i].name).slice(0, 1))));
  }
  wrap.appendChild(strip);
  const ul = el("ul", { class: "gc-season-list" });
  ss.forEach((s, i) => ul.appendChild(el("li", { class: `gc-s${i % 4}`, "data-src": s.src || "" },
    el("span", { class: "gc-swatch", "aria-hidden": "true" }, String(s.name).slice(0, 1)),
    el("b", {}, s.name), bandOf(ctx) >= 2 ? ` (${monthRun(s.months)})` : "", s.text ? ": " + tx(ctx, s.text) : "")));
  wrap.appendChild(ul);
  return wrap;
}

export default {
  id: "climate", kind: "part", title: "Weather and climate", icon: "emoji:🌦️", minBand: 1,
  available(ctx) { return !!partData(ctx, "climate"); },
  mount(host, ctx) {
    const p = partData(ctx, "climate") || {};
    const box = el("div", { class: "gc-climate" });
    const live = el("div", { class: "gc-live-slot" });
    box.appendChild(live);
    const stopLive = mountLive(live, ctx, ctx.country);
    box.appendChild(factsBlock(ctx, p.facts, { empty: COMING }));
    const ss = seasonsStrip(ctx, p.seasons);
    if (ss) { box.appendChild(el("h4", { class: "gc-sub" }, "Seasons")); box.appendChild(ss); }
    const m = p.months;
    if (monthsOK(m)) {
      const b = bandOf(ctx);
      box.appendChild(el("h4", { class: "gc-sub" }, "Through the year" + (m.place ? ` in ${m.place}` : "")));
      const fig = el("figure", { class: "gc-year", "data-src": m.src || "" });
      const chart = climateSVG(m, ctx, { width: 320, height: b >= 3 ? 190 : 150, numbers: b >= 3,
        label: `Rain and temperature through the year${m.place ? " in " + m.place : ""}. Blue bars are rain; the line with dots is temperature.` });
      fig.appendChild(chart.svg);
      fig.appendChild(el("figcaption", {}, "Bars: rain. Line with dots: temperature.", m.check ? el("span", { class: "gc-check" }, " These numbers are still being checked.") : null));
      box.appendChild(fig);
    }
    box.appendChild(endMark());
    host.appendChild(box);
    return () => { try { stopLive(); } catch (e) { /* ignore */ } box.remove(); };
  },
};
