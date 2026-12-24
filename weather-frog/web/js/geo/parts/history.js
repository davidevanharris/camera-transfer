// Part "A little history": parts.history.steps as a stepping-stone path, one step on screen at a time.
// b1: at most three steps and no dates; b2: "long ago" style dates; b3 and b4: the dates the data gives.
// The part counts as explored when the child has stepped to the last stone.
import { el, partData, list, tx, showsFor, bandOf, longAgo, ended, say, soft, COMING } from "../gc-kit.js";

export function stepsFor(ctx) {
  const p = partData(ctx, "history") || {};
  const s = list(p.steps).filter((x) => x && x.text && showsFor(ctx, x) && tx(ctx, x.text));
  return bandOf(ctx) === 1 ? s.slice(0, 3) : s;
}
export function whenFor(ctx, step) {
  const b = bandOf(ctx);
  if (b === 1) return "";
  if (b === 2) return longAgo(step);
  return step.when || (typeof step.year === "number" ? String(step.year) : "");
}

export default {
  id: "history", kind: "part", title: "A little history", icon: "emoji:📜", minBand: 1, stepped: true,
  available(ctx) { return stepsFor(ctx).length > 0; },
  mount(host, ctx) {
    const steps = stepsFor(ctx);
    const box = el("div", { class: "gc-history" });
    host.appendChild(box);
    if (!steps.length) { box.appendChild(soft(COMING)); ended(ctx, "history"); return () => box.remove(); }
    let i = 0, reached = false;
    const path = el("ol", { class: "gc-stones", "aria-label": "Steps through time" });
    const stones = steps.map((s, k) => {
      const b = el("button", { type: "button", class: "gc-stone", "aria-label": `Step ${k + 1}${whenFor(ctx, s) ? ": " + whenFor(ctx, s) : ""}`, onclick: () => go(k) },
        el("span", { class: "gc-stone-dot", "aria-hidden": "true" }), el("span", { class: "gc-stone-when" }, whenFor(ctx, s)));
      path.appendChild(el("li", {}, b));
      return b;
    });
    const card = el("div", { class: "gc-step", "aria-live": "polite" });
    const prev = el("button", { type: "button", class: "gc-btn", onclick: () => go(i - 1) }, "‹ Before");
    const next = el("button", { type: "button", class: "gc-btn gc-btn-main", onclick: () => go(i + 1) }, "After ›");
    box.append(path, card, el("div", { class: "gc-row" }, prev, next));
    function go(k) {
      i = Math.max(0, Math.min(steps.length - 1, k));
      const s = steps[i], when = whenFor(ctx, s);
      card.replaceChildren(...(when ? [el("p", { class: "gc-step-when" }, when)] : []), el("p", { class: "gc-step-text", "data-src": s.src || "" }, tx(ctx, s.text)));
      stones.forEach((b, n) => { b.classList.toggle("gc-on", n === i); b.classList.toggle("gc-been", n < i); b.setAttribute("aria-current", n === i ? "step" : "false"); });
      prev.disabled = i === 0; next.disabled = i === steps.length - 1;
      if (k !== 0 || reached) say(ctx, (when ? when + ". " : "") + tx(ctx, s.text));
      if (i === steps.length - 1 && !reached) { reached = true; ended(ctx, "history"); }
    }
    go(0);
    return () => box.remove();
  },
};
