// Bigger or smaller (spec 3.6). Three cards:
//   Area: the country's own outline beside a square whose area is the other country's area, to the same scale.
//   People: two rows of people-dots (one dot for a rounded number; the larger row has at most 40 dots).
//   How far: great-circle distance from the child's saved place to the capital, a line on a small world map, and
//   the compass direction. With no saved place it says how to add one.
// The other country is the child's own if it can be told from the saved place, else the first of compare.with.
// Nothing about the child's place is sent anywhere: this is arithmetic on the device. No request is made.
import { aboutNumber } from "../loader.js";
import { makeProjection, haversineKm, bearingDeg, compass8, COMPASS_WORDS, roundKm } from "../geomath.js";
import { el, svgEl, list, isNum, bandOf, imperial, entryFor, capitalOf, SQMI, fmtInt, say } from "../gc-kit.js";

const KM_PER_DEG = 111.32; // projected units are degrees of latitude

// The a2 codes to compare with: the child's own country first (when known and not this one), then compare.with.
export function compareList(ctx) {
  const c = ctx && ctx.country, self = c ? String(c.iso2 || "").toUpperCase() : "";
  const out = [];
  const home = ctx && ctx.home && ctx.home.entry;
  if (home && home.a2 && String(home.a2).toUpperCase() !== self) out.push(String(home.a2).toUpperCase());
  for (const a of list(c && c.compare && c.compare.with)) {
    const A = String(a || "").toUpperCase();
    if (A && A !== self && !out.includes(A) && entryFor(ctx, A)) out.push(A);
  }
  return out.filter((a) => entryFor(ctx, a));
}

// One dot stands for a round number (1, 2 or 5 times a power of ten) so that the larger row has at most `max` dots.
export function dotUnit(a, b, max = 40) {
  const big = Math.max(+a || 0, +b || 0, 1);
  let p = Math.max(1, Math.pow(10, Math.floor(Math.log10(big / max)))); // never less than one person a dot
  for (;;) { for (const m of [1, 2, 5]) { if (big / (m * p) <= max) return m * p; } p *= 10; }
}
export const dotsFor = (n, unit) => (n > 0 ? Math.max(1, Math.round(n / unit)) : 0);

function ratioWords(r) { return r >= 3 ? String(Math.round(r)) : String(Math.round(r * 10) / 10); }

// The sentence about size for a band. a and b are { name, area }.
export function areaSentence(a, b, band) {
  if (!isNum(a.area) || !isNum(b.area) || a.area <= 0 || b.area <= 0) return "";
  const r = a.area / b.area;
  if (r > 0.9 && r < 1.1) return `${a.name} and ${b.name} are about the same size.`;
  const big = r > 1 ? a : b, small = r > 1 ? b : a, rr = r > 1 ? r : 1 / r;
  if (band <= 1) return `${a.name} is ${r > 1 ? "bigger" : "smaller"} than ${b.name}.`;
  if (rr < 1.5) return `${big.name} is a little bigger than ${small.name}.`;
  return `${big.name} is about ${ratioWords(rr)} times as big as ${small.name}.`;
}
export function areaFigure(km2, ctx, band) {
  const km = `${aboutNumber(km2)} km²`, mi = `${aboutNumber(km2 * SQMI)} square miles`;
  if (band >= 4) return imperial(ctx) ? `${mi} (${km})` : `${km} (${mi})`;
  return imperial(ctx) ? mi : km;
}

function outlineRings(country) {
  const m = country && country.map;
  if (!m) return [];
  const P = makeProjection(m.projection);
  const rings = list(m.outline).concat(list(m.islands).map((i) => i && i.poly));
  return rings.filter((r) => Array.isArray(r) && r.length >= 3).map((r) => r.filter((p) => Array.isArray(p) && p.length >= 2).map((p) => P.to(p)));
}

function areaCard(ctx, me, other, band) {
  const W = 320, H = 180, pad = 14;
  const rings = outlineRings(ctx.country);
  const xs = rings.flat().map((p) => p[0]), ys = rings.flat().map((p) => p[1]);
  const bw = xs.length ? (Math.max(...xs) - Math.min(...xs)) * KM_PER_DEG : Math.sqrt(me.area);
  const bh = ys.length ? (Math.max(...ys) - Math.min(...ys)) * KM_PER_DEG : Math.sqrt(me.area);
  const side = Math.sqrt(other.area);
  const slotW = (W - pad * 3) / 2, slotH = H - pad * 2 - 18;
  const s = Math.min(slotW / Math.max(bw, side), slotH / Math.max(bh, side)); // pixels per km, the same for both
  const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}`, class: "gc-cmp-area", role: "img",
    "aria-label": `${me.name}'s outline beside a square as big as ${other.name}, drawn to the same scale` });
  const cx1 = pad + slotW / 2, cx2 = pad * 2 + slotW + slotW / 2, cy = pad + slotH / 2;
  if (rings.length) {
    const x0 = Math.min(...xs), y0 = Math.min(...ys), ox = cx1 - (bw * s) / 2, oy = cy - (bh * s) / 2;
    const d = rings.map((r) => "M" + r.map((p) => `${(ox + (p[0] - x0) * KM_PER_DEG * s).toFixed(1)},${(oy + (p[1] - y0) * KM_PER_DEG * s).toFixed(1)}`).join("L") + "Z").join("");
    svg.appendChild(svgEl("path", { d, class: "gc-cmp-me" }));
    if (bw * s < 4) svg.appendChild(svgEl("circle", { cx: cx1, cy, r: 7, class: "gc-cmp-ring" }));
  } else {
    const a = Math.sqrt(me.area) * s;
    svg.appendChild(svgEl("rect", { x: cx1 - a / 2, y: cy - a / 2, width: Math.max(1, a), height: Math.max(1, a), class: "gc-cmp-me" }));
  }
  const q = side * s;
  svg.appendChild(svgEl("rect", { x: cx2 - q / 2, y: cy - q / 2, width: Math.max(1, q), height: Math.max(1, q), class: "gc-cmp-other" }));
  if (q < 4) svg.appendChild(svgEl("circle", { cx: cx2, cy, r: 7, class: "gc-cmp-ring" }));
  svg.appendChild(svgEl("text", { x: cx1, y: H - 6, "text-anchor": "middle", class: "gc-cmp-label" }, me.name));
  svg.appendChild(svgEl("text", { x: cx2, y: H - 6, "text-anchor": "middle", class: "gc-cmp-label" }, `${other.name} (as a square)`));
  const card = el("section", { class: "gc-card gc-cmp", "data-card": "area" }, el("h4", { class: "gc-sub" }, "How big?"), svg,
    el("p", { class: "gc-cmp-say" }, areaSentence(me, other, band)));
  if (band >= 3) card.appendChild(el("p", { class: "gc-cmp-figs", "data-src": "world.json" }, `${me.name}: ${areaFigure(me.area, ctx, band)}. ${other.name}: ${areaFigure(other.area, ctx, band)}.`));
  if (band >= 4) {
    const st = ctx.country.stats && ctx.country.stats.area;
    if (st && isNum(st.km2) && Math.abs(st.km2 - me.area) / me.area > 0.005) card.appendChild(el("p", { class: "gc-soft" }, `Sources give slightly different areas for ${me.name}.`));
  }
  return card;
}

function peopleCard(ctx, me, other, band) {
  const unit = dotUnit(me.pop, other.pop);
  const row = (who) => el("div", { class: "gc-dotrow" }, el("span", { class: "gc-dotname" }, who.name),
    el("span", { class: "gc-dots", "aria-hidden": "true" }, ...Array.from({ length: dotsFor(who.pop, unit) }, () => el("i", { class: "gc-dot" }))));
  const card = el("section", { class: "gc-card gc-cmp", "data-card": "people" }, el("h4", { class: "gc-sub" }, "How many people?"), row(me), row(other));
  const more = me.pop === other.pop ? null : me.pop > other.pop ? me : other, fewer = more === me ? other : me;
  card.appendChild(el("p", { class: "gc-cmp-say" }, more ? `More people live in ${more.name} than in ${fewer.name}.` : `About as many people live in ${me.name} as in ${other.name}.`));
  if (band >= 2) card.appendChild(el("p", { class: "gc-soft" }, `Each dot stands for ${unit === 1 ? "one person" : aboutNumber(unit).replace(/^about /, "") + " people"}.`));
  if (band >= 3) {
    const fig = (w) => `${w.name}: ${aboutNumber(w.pop)} people${isNum(w.popYear) ? ` (${w.popYear})` : ""}`;
    card.appendChild(el("p", { class: "gc-cmp-figs", "data-src": "world.json" }, `${fig(me)}. ${fig(other)}.`));
  }
  if (band >= 4) {
    const dens = (w) => {
      const k = w.pop / w.area, m = k / SQMI;
      const a = `${fmtInt(k)} per km²`, b = `${fmtInt(m)} per square mile`;
      return `${w.name}: about ${imperial(ctx) ? `${b} (${a})` : `${a} (${b})`}`;
    };
    if (me.area > 0 && other.area > 0) card.appendChild(el("p", { class: "gc-cmp-figs" }, `People per area. ${dens(me)}. ${dens(other)}.`));
  }
  return card;
}

function worldMini(ctx, from, to) {
  const W = 320, H = 160, sx = W / 360, sy = H / 180;
  const X = (lon) => (lon + 180) * sx, Y = (lat) => (90 - lat) * sy;
  const svg = svgEl("svg", { viewBox: `0 0 ${W} ${H}`, class: "gc-cmp-world", role: "img", "aria-label": "A small map of the world with a line from your place to the capital" });
  svg.appendChild(svgEl("rect", { x: 0, y: 0, width: W, height: H, class: "gc-sea" }));
  for (const c of list(ctx.shapes && ctx.shapes.continents)) {
    for (const poly of list(c && c.polys)) {
      const pts = list(poly).filter((p) => Array.isArray(p) && p.length >= 2);
      if (pts.length >= 3) svg.appendChild(svgEl("polygon", { points: pts.map((p) => `${X(p[0]).toFixed(1)},${Y(p[1]).toFixed(1)}`).join(" "), class: "gc-landmass" }));
    }
  }
  // The short way round: when it crosses the 180° line, the line leaves one edge of the map and comes in at the other.
  const dLon = to[0] - from[0];
  if (Math.abs(dLon) <= 180) svg.appendChild(svgEl("line", { x1: X(from[0]), y1: Y(from[1]), x2: X(to[0]), y2: Y(to[1]), class: "gc-cmp-line" }));
  else {
    const toLon = to[0] + (dLon > 0 ? -360 : 360), edge = dLon > 0 ? -180 : 180;
    const latAt = from[1] + (to[1] - from[1]) * ((edge - from[0]) / (toLon - from[0]));
    svg.appendChild(svgEl("line", { x1: X(from[0]), y1: Y(from[1]), x2: X(edge), y2: Y(latAt), class: "gc-cmp-line" }));
    svg.appendChild(svgEl("line", { x1: X(-edge), y1: Y(latAt), x2: X(to[0]), y2: Y(to[1]), class: "gc-cmp-line" }));
  }
  svg.appendChild(svgEl("circle", { cx: X(from[0]), cy: Y(from[1]), r: 4, class: "gc-cmp-you" }));
  svg.appendChild(svgEl("circle", { cx: X(to[0]), cy: Y(to[1]), r: 4, class: "gc-cmp-cap" }));
  return svg;
}

function farCard(ctx, band) {
  const c = ctx.country, home = ctx.home;
  const card = el("section", { class: "gc-card gc-cmp", "data-card": "far" }, el("h4", { class: "gc-sub" }, "How far?"));
  const cap = capitalOf(c, entryFor(ctx, c.iso2));
  if (!home || !isNum(home.lat) || !isNum(home.lon)) {
    card.appendChild(el("p", { class: "gc-cmp-say" }, `Add your place on the Forecast screen to see how far ${c.name} is from you.`));
    return card;
  }
  if (!cap) return null;
  const a = [home.lon, home.lat], b = [cap.lon, cap.lat], km = haversineKm(a, b), deg = bearingDeg(a, b), dir = COMPASS_WORDS[compass8(deg)];
  const who = cap.name || c.name;
  card.appendChild(worldMini(ctx, a, b));
  let line;
  if (km < 30) line = `You are very close to ${who}.`;
  else if (band <= 1) line = km >= 500 ? `${who} is far away, to the ${dir} of you.` : `${who} is to the ${dir} of you.`;
  else line = `${who} is ${roundKm(km, imperial(ctx)).text} ${dir} of you.`;
  card.appendChild(el("p", { class: "gc-cmp-say gc-far" }, line));
  if (band >= 3 && km >= 30) card.appendChild(el("p", { class: "gc-soft" }, "That is the shortest way over the round Earth, as a bird would fly."));
  if (band >= 4 && km >= 30) card.appendChild(el("p", { class: "gc-soft" }, `Setting off, you would head ${Math.round(deg)}° from north.`));
  return card;
}

export default {
  id: "compare", kind: "act", title: "Bigger or smaller", icon: "emoji:⚖️", minBand: 1,
  available(ctx) {
    const me = ctx && ctx.country && entryFor(ctx, ctx.country.iso2);
    return !!me && isNum(me.area) && compareList(ctx).length > 0;
  },
  mount(host, ctx) {
    const band = bandOf(ctx);
    const meE = entryFor(ctx, ctx.country.iso2);
    const me = { name: ctx.country.name || meE.name, area: meE.area, pop: meE.pop, popYear: meE.popYear };
    const box = el("div", { class: "gc-compare" });
    host.appendChild(box);
    const others = compareList(ctx);
    let pick = others[0];
    const chipRow = el("div", { class: "gc-chips", role: "group", "aria-label": "Compare with" });
    const cards = el("div", { class: "gc-cmp-cards" });
    function draw() {
      chipRow.replaceChildren(...others.map((a) => {
        const e = entryFor(ctx, a);
        return el("button", { type: "button", class: "gc-chip", "aria-pressed": String(a === pick), "data-a2": a,
          onclick: () => { pick = a; draw(); say(ctx, `Comparing with ${e.name}.`); } }, e.name);
      }));
      const oE = entryFor(ctx, pick);
      const other = { name: oE.name, area: oE.area, pop: oE.pop, popYear: oE.popYear };
      // replaceChildren / append would print a null as the word "null", so only real cards are passed.
      cards.replaceChildren(...[
        isNum(me.area) && me.area > 0 && isNum(other.area) && other.area > 0 ? areaCard(ctx, me, other, band) : null,
        isNum(me.pop) && me.pop > 0 && isNum(other.pop) && other.pop > 0 ? peopleCard(ctx, me, other, band) : null].filter(Boolean));
    }
    const far = farCard(ctx, band);
    box.append(el("p", { class: "gc-intro" }, `Compare ${me.name} with:`), chipRow, cards, ...(far ? [far] : []),
      el("div", { class: "gc-row" }, el("button", { type: "button", class: "gc-btn gc-btn-main", onclick: () => { try { ctx.done && ctx.done(); } catch (e) { /* ignore */ } } }, "Done")));
    draw();
    return () => box.remove();
  },
};
