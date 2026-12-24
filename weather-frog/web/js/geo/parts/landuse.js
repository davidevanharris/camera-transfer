// Part "How people use the land": farming, cities, trade (parts.landuse.facts). The Journey buttons are added
// under the part by country.js (one per entry in journeys).
import { el, partData, factsBlock, endMark, list, bandOf, showsFor, COMING } from "../gc-kit.js";

export default {
  id: "landuse", kind: "part", title: "How people use the land", icon: "emoji:🚜", minBand: 1,
  available(ctx) { return !!partData(ctx, "landuse") || list(ctx && ctx.country && ctx.country.journeys).length > 0; },
  mount(host, ctx) {
    const p = partData(ctx, "landuse") || {};
    let facts = list(p.facts);
    if (bandOf(ctx) === 1) facts = facts.filter((f) => f && showsFor(ctx, f)).slice(0, 3); // b1: short
    const box = el("div", { class: "gc-landuse" }, factsBlock(ctx, facts, { empty: COMING }), endMark());
    host.appendChild(box);
    return () => box.remove();
  },
};
