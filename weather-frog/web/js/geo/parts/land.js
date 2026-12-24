// Part "Land and water": the facts (glossary words dotted from b3), the words themselves, and the country map with
// only the physical layers lit (rivers and mountain lines, lakes and forests, seas), when the map engine is there.
import { el, partData, factsBlock, endMark, list, showsFor, bandOf, COMING } from "../gc-kit.js";

export default {
  id: "land", kind: "part", title: "Land and water", icon: "emoji:⛰️", minBand: 1,
  available(ctx) { return !!partData(ctx, "land"); },
  mount(host, ctx) {
    const p = partData(ctx, "land") || {};
    const box = el("div", { class: "gc-land" });
    const mapBox = el("div", { class: "gc-land-map" });
    box.appendChild(mapBox);
    let map = null, alive = true;
    if (typeof ctx.use === "function") {
      ctx.use("map").then((m) => {
        if (!alive || !m || typeof m.createMap !== "function") return;
        try {
          map = m.createMap(mapBox, { kind: "country", ctx, country: ctx.country, interactive: true, label: `The land and water of ${ctx.country.name}`,
            layers: { regions: false, places: false, neighbours: false, grid: false, habitats: false, lines: true, areas: true, seas: true } });
        } catch (e) { map = null; }
      });
    }
    box.appendChild(factsBlock(ctx, p.facts, { words: p.words, empty: COMING }));
    const words = list(p.words).filter((w) => w && w.word && w.means && showsFor(ctx, w));
    if (words.length) {
      const dl = el("dl", { class: "gc-words" });
      for (const w of words) {
        dl.appendChild(el("dt", { "data-src": w.src || "" }, w.word));
        dl.appendChild(el("dd", {}, w.means));
      }
      box.appendChild(el("h4", { class: "gc-sub" }, bandOf(ctx) <= 2 ? "Words to know" : "Glossary"));
      box.appendChild(dl);
    }
    box.appendChild(endMark());
    host.appendChild(box);
    return () => { alive = false; if (map && typeof map.destroy === "function") try { map.destroy(); } catch (e) { /* ignore */ } box.remove(); };
  },
};
