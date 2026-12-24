// Part "Flag": the flag drawn in code from parts.flag.shapes, a list of what is on it (so colour is never the only
// way to tell), and the facts. The flag painter is offered under the part (country.js adds its button).
import { flagSVG } from "../flag.js";
import { el, partData, factsBlock, endMark, list, bandOf, COMING } from "../gc-kit.js";

export default {
  id: "flag", kind: "part", title: "Flag", icon: "emoji:🏳️", minBand: 1,
  available(ctx) { const f = partData(ctx, "flag"); return !!f && list(f.shapes).length > 0; },
  mount(host, ctx) {
    const f = partData(ctx, "flag") || {};
    const box = el("div", { class: "gc-flagpart" });
    box.appendChild(el("div", { class: "gc-flag-big" }, flagSVG(f, { width: bandOf(ctx) <= 2 ? 260 : 220, label: `The flag of ${ctx.country.name}` })));
    if (bandOf(ctx) >= 2) {
      const ul = el("ul", { class: "gc-flag-parts" });
      for (const s of list(f.shapes)) if (s && s.label && s.fill) ul.appendChild(el("li", {}, `${s.label}: ${s.fill}`));
      if (ul.children.length) box.appendChild(el("details", { class: "gc-flag-what" }, el("summary", {}, "What is on the flag"), ul));
    }
    box.appendChild(factsBlock(ctx, f.facts, { empty: COMING }));
    box.appendChild(endMark());
    host.appendChild(box);
    return () => box.remove();
  },
};
