// Part "People and places": capital, languages, peoples, daily life, food, music (all from parts.people.facts).
import { el, partData, factsBlock, endMark, list, COMING } from "../gc-kit.js";

export default {
  id: "people", kind: "part", title: "People and places", icon: "emoji:🏘️", minBand: 1,
  available(ctx) { return !!partData(ctx, "people"); },
  mount(host, ctx) {
    const p = partData(ctx, "people") || {};
    const box = el("div", { class: "gc-people" }, factsBlock(ctx, list(p.facts), { empty: COMING }), endMark());
    host.appendChild(box);
    return () => box.remove();
  },
};
