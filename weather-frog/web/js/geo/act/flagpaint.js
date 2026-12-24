// Flag painter (spec 3.4). The flag's outline with every paint:true shape empty, and a paint pot for each colour
// in flag.colors (each pot has its name and its own pattern, so colour is never the only signal). Tap a pot, then a
// shape. The true colour gets a tiny sparkle; any other colour simply stays: it is the child's painting.
// "Show me the real flag" puts the real one beside the painting at any time. When every shape matches, the flag
// waves once (not with reduced motion) and the facts are offered. b4 opens on the meaning, with "Paint it".
import { flagSVG, patternFor, patternNode, inkOn } from "../flag.js";
import { el, svgEl, partData, factsBlock, list, bandOf, isStill, say } from "../gc-kit.js";

export const paintable = (flag) => list(flag && flag.shapes).filter((s) => s && s.paint === true && s.id);
export const allMatch = (flag, paint) => paintable(flag).every((s) => paint[s.id] === s.fill);

function potSwatch(flag, name) {
  const hex = (flag.colors || {})[name] || "#ccc", kind = patternFor(flag, name), id = `gcpot-${name.replace(/[^a-z0-9]/gi, "")}-${Math.random().toString(36).slice(2, 7)}`;
  const s = svgEl("svg", { viewBox: "0 0 1 1", width: 34, height: 34, "aria-hidden": "true", class: "gc-pot-swatch" });
  const defs = svgEl("defs", {});
  if (kind) defs.appendChild(patternNode(id, kind, inkOn(hex), 0.25));
  s.append(defs, svgEl("circle", { cx: 0.5, cy: 0.5, r: 0.46, fill: hex, stroke: "#333", "stroke-width": 0.04 }));
  if (kind) s.appendChild(svgEl("circle", { cx: 0.5, cy: 0.5, r: 0.46, fill: `url(#${id})` }));
  return s;
}

export default {
  id: "flagpaint", kind: "act", title: "Flag painter", icon: "emoji:🎨", minBand: 1,
  available(ctx) { const f = partData(ctx, "flag"); return !!f && paintable(f).length > 0 && Object.keys(f.colors || {}).length > 0; },
  mount(host, ctx) {
    const flag = partData(ctx, "flag") || {};
    const name = ctx.country ? ctx.country.name : "";
    const box = el("div", { class: "gc-paint" });
    host.appendChild(box);
    const paint = {};
    let pot = Object.keys(flag.colors || {})[0] || null, showReal = false, finished = false, timers = [];

    const intro = el("p", { class: "gc-intro" });
    const stage = el("div", { class: "gc-paint-stage" });
    const mine = el("div", { class: "gc-paint-mine" });
    const real = el("div", { class: "gc-paint-real", hidden: true }, el("p", { class: "gc-soft" }, "The real flag"),
      flagSVG(flag, { width: 150, label: `The real flag of ${name}` }));
    stage.append(mine, real);
    const pots = el("div", { class: "gc-pots", role: "radiogroup", "aria-label": "Paint pots" });
    const realBtn = el("button", { type: "button", class: "gc-btn", "aria-pressed": "false", onclick: () => {
      showReal = !showReal; real.hidden = !showReal; realBtn.setAttribute("aria-pressed", String(showReal));
      realBtn.textContent = showReal ? "Hide the real flag" : "Show me the real flag";
    } }, "Show me the real flag");
    const after = el("div", { class: "gc-paint-after", hidden: true });

    function drawPots() {
      pots.replaceChildren();
      for (const c of Object.keys(flag.colors || {})) {
        const b = el("button", { type: "button", class: "gc-pot", role: "radio", "aria-checked": String(c === pot), "data-colour": c,
          onclick: () => { pot = c; drawPots(); say(ctx, `${c} paint`); } }, potSwatch(flag, c), el("span", {}, c));
        pots.appendChild(b);
      }
    }
    function drawFlag(focusId, sparkleId) {
      const s = flagSVG(flag, { width: 260, paint, marks: true, label: `Your painting of the flag of ${name}` });
      s.setAttribute("role", "group");
      for (const sh of paintable(flag)) {
        const node = s.querySelector(`[data-shape="${CSS.escape(sh.id)}"]`);
        if (!node) continue;
        node.setAttribute("tabindex", "0"); node.setAttribute("role", "button");
        node.setAttribute("aria-label", `${sh.label || sh.id}: ${paint[sh.id] || "empty"}`);
        node.classList.add("gc-paintable");
        const hit = () => paintShape(sh);
        node.addEventListener("click", hit);
        node.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); hit(); } });
        if (sh.id === sparkleId && !isStill(ctx)) node.classList.add("gc-sparkle");
      }
      mine.replaceChildren(s);
      if (focusId) { const n = s.querySelector(`[data-shape="${CSS.escape(focusId)}"]`); if (n && n.focus) n.focus(); }
      return s;
    }
    function paintShape(sh) {
      if (!pot) return;
      paint[sh.id] = pot;
      const right = pot === sh.fill;
      drawFlag(sh.id, right ? sh.id : null);
      say(ctx, `${sh.label || sh.id}: ${pot}.`);
      if (!finished && allMatch(flag, paint)) finish();
    }
    function finish() {
      finished = true;
      const s = mine.querySelector("svg");
      if (s && !isStill(ctx)) { s.classList.add("gc-wave"); timers.push(setTimeout(() => s.classList.remove("gc-wave"), 1600)); }
      after.hidden = false;
      after.replaceChildren(el("p", { class: "gc-well" }, `That is the flag of ${name}.`), factsBlock(ctx, flag.facts));
      say(ctx, `That is the flag of ${name}.`);
      try { ctx.done && ctx.done(); } catch (e) { /* ignore */ }
    }
    function startPainting() {
      box.replaceChildren(intro, pots, stage, el("div", { class: "gc-row" }, realBtn), after);
      intro.textContent = bandOf(ctx) <= 2 ? "Tap a paint pot, then tap a part of the flag." : "Choose a paint pot, then a part of the flag. Paint it your way, or try to match the real one.";
      drawPots(); drawFlag();
    }
    if (bandOf(ctx) >= 4) {
      // b4: the meaning first, painting as a choice.
      box.append(el("div", { class: "gc-flag-big" }, flagSVG(flag, { width: 220, label: `The flag of ${name}` })),
        factsBlock(ctx, flag.facts), el("div", { class: "gc-row" },
          el("button", { type: "button", class: "gc-btn gc-btn-main", onclick: startPainting }, "Paint it"),
          el("button", { type: "button", class: "gc-btn", onclick: () => { try { ctx.done && ctx.done(); } catch (e) { /* ignore */ } } }, "Done")));
    } else startPainting();
    return () => { timers.forEach(clearTimeout); box.remove(); };
  },
};
