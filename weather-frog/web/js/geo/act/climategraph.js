// Climate graph reader (spec 3.7), b3 and b4 only. The twelve months of parts.climate.months: bars for rain, a line
// with dots for temperature, both axes labelled, drawn in code; every month is reachable by keyboard and screen
// reader ("October: 330 millimetres of rain, 27 degrees") and also as a big button under the graph.
// Prompts with no score: b3 "Tap the wettest month.", "Tap a dry-season month."; b4 also "How much more rain falls
// in <wettest> than in <driest>?" (answered by tapping both) and one "Why?" line from parts.climate.facts.
// If the child's own place has a forecast loaded, today's temperature there is marked as "You, today".
import { hereNow } from "../weather.js";
import { el, partData, list, tx, showsFor, bandOf, monthsOK, climateSVG, monthButtons, MONTHS, rainText, tempText, isNum, say } from "../gc-kit.js";

export const wettest = (m) => m.rainMm.indexOf(Math.max(...m.rainMm)) + 1;
export const driest = (m) => m.rainMm.indexOf(Math.min(...m.rainMm)) + 1;
// The dry season's months, from parts.climate.seasons (id "dry", or a name with "dry" in it).
export function dryMonths(climate) {
  const s = list(climate && climate.seasons).find((x) => x && (x.id === "dry" || /\bdry\b/i.test(String(x.name || ""))));
  return s ? list(s.months).filter((n) => isNum(n) && n >= 1 && n <= 12) : [];
}
function seasonOf(climate, m) {
  const s = list(climate && climate.seasons).find((x) => x && list(x.months).includes(m));
  return s ? String(s.name || "").toLowerCase() : "";
}

export function promptsFor(ctx, climate) {
  const m = climate.months, band = bandOf(ctx), both = band >= 4;
  const read = (n) => `${MONTHS[n - 1]}: ${rainText(m.rainMm[n - 1], ctx, both)} of rain, ${tempText(m.tempC[n - 1], ctx, both)}`;
  const W = wettest(m), D = driest(m), dry = dryMonths(climate);
  const out = [{
    id: "wettest", q: "Tap the wettest month.", glow: [W],
    tap(n) { return n === W ? { done: true, say: `Yes. ${MONTHS[W - 1]} is the wettest month.` } : { done: false, say: `${read(n)}. The wettest month is glowing now: ${MONTHS[W - 1]}.`, glow: [W] }; },
  }];
  if (dry.length) out.push({
    id: "dry", q: "Tap a dry-season month.", glow: dry,
    tap(n) {
      if (dry.includes(n)) return { done: true, say: `Yes. ${MONTHS[n - 1]} is in the dry season.` };
      const s = seasonOf(climate, n);
      return { done: false, say: `${MONTHS[n - 1]} is ${s ? "in the " + s : "not in the dry season"}. The dry-season months are glowing now.`, glow: dry };
    },
  });
  if (band >= 4 && W !== D) {
    const tapped = new Set();
    out.push({
      id: "howmuch", q: `How much more rain falls in ${MONTHS[W - 1]} than in ${MONTHS[D - 1]}? Tap both months to find out.`, glow: [W, D],
      tap(n) {
        if (n === W || n === D) tapped.add(n);
        if (tapped.size === 2) {
          const diff = m.rainMm[W - 1] - m.rainMm[D - 1];
          return { done: true, say: `${read(W)}. ${read(D)}. About ${rainText(diff, ctx, both)} more rain falls in ${MONTHS[W - 1]}.` };
        }
        return { done: false, say: n === W || n === D ? `${read(n)}. Now tap ${MONTHS[(n === W ? D : W) - 1]}.` : `${read(n)}. Try ${MONTHS[W - 1]} and ${MONTHS[D - 1]}.`, glow: [W, D].filter((x) => !tapped.has(x)) };
      },
    });
  }
  return out;
}

export default {
  id: "climategraph", kind: "act", title: "Climate graph", icon: "emoji:📊", minBand: 3,
  available(ctx) { const c = partData(ctx, "climate"); return bandOf(ctx) >= 3 && !!c && monthsOK(c.months); },
  mount(host, ctx) {
    const climate = partData(ctx, "climate"), m = climate.months, band = bandOf(ctx), both = band >= 4;
    const box = el("div", { class: "gc-graph" });
    host.appendChild(box);
    const here = hereNow(ctx);
    const hereC = here && isNum(here.temp) ? (ctx.units === "imperial" ? (here.temp - 32) * 5 / 9 : here.temp) : null;
    const reading = el("p", { class: "gc-reading", "aria-live": "polite" }, "Tap a month to read it.");
    const ask = el("p", { class: "gc-ask" });
    const answer = el("p", { class: "gc-answer", "aria-live": "polite" });
    const nextBtn = el("button", { type: "button", class: "gc-btn gc-btn-main", hidden: true, onclick: () => next() }, "Next question");
    const prompts = promptsFor(ctx, climate);
    let k = -1, finished = false;
    const glow = (ms) => { chart.clear("gc-glow"); btns.clear("gc-glow"); list(ms).forEach((n) => { chart.mark(n, "gc-glow"); btns.mark(n, "gc-glow"); }); };
    const pick = (n) => {
      chart.clear("gc-picked"); btns.clear("gc-picked"); chart.mark(n, "gc-picked"); btns.mark(n, "gc-picked");
      const r = `${MONTHS[n - 1]}: ${rainText(m.rainMm[n - 1], ctx, both)} of rain, ${tempText(m.tempC[n - 1], ctx, both)}.`;
      reading.textContent = r;
      const p = prompts[k];
      if (!p || p.answered) { say(ctx, r); return; }
      const res = p.tap(n);
      answer.textContent = res.say;
      say(ctx, res.say);
      glow(res.glow || []);
      if (res.done) { p.answered = true; glow([]); nextBtn.hidden = false; nextBtn.textContent = k < prompts.length - 1 ? "Next question" : "Finish"; nextBtn.focus(); }
    };
    const chart = climateSVG(m, ctx, { width: 360, height: 230, numbers: true, interactive: true, onPick: pick, here: hereC,
      label: `Climate graph${m.place ? " for " + m.place : ""}: rain as bars, temperature as a line. Each month can be chosen.` });
    const btns = monthButtons(ctx, m, pick);
    function next() {
      nextBtn.hidden = true; answer.textContent = "";
      k++;
      if (k >= prompts.length) {
        ask.textContent = "You read the climate graph.";
        if (band >= 4) {
          const why = list(climate.facts).find((f) => f && f.text && showsFor(ctx, f));
          if (why) answer.textContent = "Why? " + tx(ctx, why.text);
        }
        if (!finished) { finished = true; try { ctx.done && ctx.done(); } catch (e) { /* ignore */ } }
        return;
      }
      ask.textContent = prompts[k].q;
      say(ctx, prompts[k].q);
    }
    box.append(el("p", { class: "gc-intro" }, `Rain and temperature through the year${m.place ? " in " + m.place : ""}.`),
      el("figure", { class: "gc-graph-fig", "data-src": m.src || "" }, chart.svg,
        el("figcaption", {}, "Bars: rain each month. Line with dots: the usual temperature.",
          isNum(hereC) ? el("span", {}, " The dashed line is today where you are; one day is not a climate.") : null,
          m.check ? el("span", { class: "gc-check" }, " These numbers are still being checked.") : null)),
      btns.row, reading, ask, answer, el("div", { class: "gc-row" }, nextBtn));
    next();
    return () => box.remove();
  },
};
