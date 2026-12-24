// Geography Animals: Find it (W2, docs/geography-animals-spec.md 3.2).
// "Can you find Volcán Barú?" A tap near it: the place glows and an animal hops there, with the place's band line.
// Any other tap: that spot says its own name if it has one, then the right place pulses with "Here it is." and waits.
// Nothing is counted, nothing is wrong, "Show me" is always there. Five places a sitting (b1: two).
import { createMap, gmEl, layersForBand, kindWord } from "../map.js";
import { pointInPoly, nearestRegion, inOutline } from "../geomath.js";
import { readButton } from "../ui.js";

const arr = (v) => (Array.isArray(v) ? v : []);
const PER_SITTING = 5;

// The places a sitting can ask for, in a stable order: places first, then regions (b2 and up, when drawn).
export function candidates(country, band, shows) {
  const m = (country && country.map) || {};
  const ok = (it) => (typeof shows === "function" ? shows(it) : (it.minBand || 1) <= band && band <= (it.maxBand || 4));
  const places = arr(m.places).filter((p) => p && p.id && isFinite(p.lon) && isFinite(p.lat) && ok(p)).map((p) => ({ layer: "places", item: p }));
  const regions = band >= 2 ? arr(m.regions).filter((r) => r && r.id && Array.isArray(r.labelAt) && ok(r)).map((r) => ({ layer: "regions", item: r })) : [];
  return [...places, ...regions];
}

// b1: the capital and one picture place (minBand 1, preferring one with an animal). Others: up to five, shuffled,
// not repeating what was asked before until everything has been asked.
export function chooseTargets(all, band, asked = [], rand = Math.random) {
  if (band <= 1) {
    const cap = all.find((c) => c.layer === "places" && c.item.kind === "capital");
    const rest = all.filter((c) => c !== cap && c.layer === "places" && (c.item.minBand || 1) <= 1);
    const fresh = rest.filter((c) => !asked.includes(c.item.id));
    const pool = fresh.length ? fresh : rest;
    const withAnimal = pool.filter((c) => c.item.animal);
    const pick = (withAnimal.length ? withAnimal : pool)[Math.floor(rand() * (withAnimal.length ? withAnimal : pool).length)];
    return [cap, pick].filter(Boolean).filter((c, i, a) => a.indexOf(c) === i);
  }
  let pool = all.filter((c) => !asked.includes(c.item.id));
  if (pool.length < Math.min(PER_SITTING, all.length)) pool = all.slice();
  const out = pool.slice();
  for (let i = out.length - 1; i > 0; i--) { const j = Math.floor(rand() * (i + 1)); [out[i], out[j]] = [out[j], out[i]]; }
  return out.slice(0, PER_SITTING);
}

export default {
  id: "findit",
  kind: "act",
  title: "Find it",
  icon: "emoji:🔎",
  minBand: 1,
  available(ctx) {
    const c = ctx && ctx.country;
    if (!c || !c.map || !arr(c.map.outline).length) return false;
    return candidates(c, Number(ctx.band) || 1, ctx.shows).length >= 1;
  },
  mount(el, ctx) {
    const country = ctx.country;
    const band = Number(ctx.band) || 1;
    const t = (x) => (typeof ctx.t === "function" ? ctx.t(x) : (typeof x === "string" ? x : (x && x.b1) || "")) || "";
    const rand = typeof ctx.rand === "function" ? ctx.rand : Math.random;
    const all = candidates(country, band, ctx.shows);
    const asked = [];
    let stopped = false, stage = null, cheers = 0;

    const root = gmEl("div", { class: `gm-findit gm-b${band}` });
    el.appendChild(root);
    const ask = gmEl("div", { class: "gm-ask" });
    const prompt = gmEl("h3", { class: "gm-prompt", tabindex: "-1" });
    const readSlot = gmEl("span", { class: "gm-read-slot" });
    ask.append(prompt, readSlot);
    root.appendChild(ask);

    const holder = gmEl("div", { class: "gm-holder" });
    root.appendChild(holder);
    const layers = layersForBand("country", band);
    const map = createMap(holder, { kind: "country", ctx, country, layers, interactive: true, label: `Map of ${country.name || "the country"}` });

    const say = gmEl("p", { class: "gm-say", "aria-live": "polite" });
    const buttons = gmEl("div", { class: "gm-buttons" });
    const showBtn = gmEl("button", { type: "button", class: "gm-btn gm-show" }, "Show me");
    const nextBtn = gmEl("button", { type: "button", class: "gm-btn gm-next", hidden: true }, "Next place");
    buttons.append(showBtn, nextBtn);
    root.append(say, buttons);
    const stageEl = gmEl("div", { class: "gm-stage" });
    root.appendChild(stageEl);

    // The same places as a list, so the map is never the only way.
    const listWrap = gmEl("details", { class: "gm-pick-list" }, gmEl("summary", {}, "Choose from a list instead"));
    const listUl = gmEl("ul", { class: "gm-rows" });
    listWrap.appendChild(listUl);
    root.appendChild(listWrap);

    // An animal from this country hops to each found place.
    const animalId = (arr(country.parts && country.parts.animals && country.parts.animals.list).find((a) => a && a.animal) || {}).animal || null;
    const hopperPic = animalId ? `animal:${animalId}:1` : "emoji:🐸";
    const startAt = (() => { const cap = all.find((c) => c.layer === "places" && c.item.kind === "capital"); return cap ? [cap.item.lon, cap.item.lat] : null; })();

    // Reward stage, only when the module is there.
    Promise.resolve(typeof ctx.use === "function" ? ctx.use("reward") : null).then((mod) => {
      if (stopped || !mod || typeof mod.makeStage !== "function") return;
      const ids = arr(country.parts && country.parts.animals && country.parts.animals.list).map((a) => a && a.animal).filter(Boolean).slice(0, 3);
      if (!ids.length) return;
      try { stage = mod.makeStage(stageEl, ctx, ids); } catch { stage = null; }
    }).catch(() => {});

    let targets = [], idx = 0, phase = "ask", target = null;

    const ptOf = (c) => (c.layer === "places" ? [c.item.lon, c.item.lat] : c.item.labelAt);
    const kindOf = (c) => (c.layer === "places" ? "place" : "region");
    // A region is asked for with its kind ("Colón Province"), so it is never mixed up with a place of the same name
    // (Colón the city). The list uses the same words as the question.
    const nameOf = (c) => (c.layer === "regions" ? `${c.item.name} ${kindWord(c.item.kind).split(":")[0]}`.trim() : c.item.name);
    function nodeOf(c) { return map.find(kindOf(c), c.item.id); }

    function within(c, hit) {
      if (!hit) return false;
      if (hit.keyboard) return (c.layer === "places" ? hit.place : hit.region) === c.item;
      const [sx, sy] = map.toScreen(ptOf(c));
      const r = map.svg.getBoundingClientRect();
      const reach = Math.max(24, 0.06 * (r.width || 360));
      // The tapped point, back in screen pixels (hit.lonlat came from the finger).
      const [hx, hy] = Array.isArray(hit.lonlat) ? map.toScreen(hit.lonlat) : [NaN, NaN];
      if (isFinite(hx) && Math.hypot(sx - hx, sy - hy) <= reach) return true;
      if (c.layer === "regions") {
        if (Array.isArray(c.item.poly) && c.item.poly.length >= 3) { try { return pointInPoly(hit.lonlat, c.item.poly); } catch { return false; } }
        try { return inOutline(hit.lonlat, country) && nearestRegion(country, hit.lonlat) === c.item; } catch { return false; }
      }
      return false;
    }

    function setPrompt(text) {
      prompt.textContent = text;
      readSlot.textContent = "";
      let rb = null; try { rb = readButton(text); } catch { rb = null; }
      if (rb) readSlot.appendChild(rb);
      try { ctx.announce && ctx.announce(text); } catch { /* optional */ }
    }

    function clearMarks() {
      for (const n of map.svg.querySelectorAll(".gm-pulse, .gm-glow")) n.classList.remove("gm-pulse", "gm-glow");
      map.highlight("place", null); map.highlight("region", null);
    }

    function askNext() {
      clearMarks();
      if (idx >= targets.length) return finish();
      target = targets[idx];
      asked.push(target.item.id);
      phase = "ask";
      say.textContent = "";
      nextBtn.hidden = true;
      showBtn.hidden = false;
      setPrompt(`Can you find ${nameOf(target)}?`);
      drawList();
    }

    function found() {
      phase = "found";
      clearMarks();
      const node = map.highlight(kindOf(target), target.item.id);
      if (node) node.classList.add("gm-glow");
      const line = t(target.item.text);
      say.textContent = `Yes, that is ${nameOf(target)}.${line ? " " + line : ""}`;
      if (band <= 2) { let rb = null; try { rb = readButton(say.textContent); } catch { rb = null; } if (rb) say.appendChild(rb); }
      const to = ptOf(target);
      if (!map.find("marker", "hopper")) {
        const from = startAt || to;
        map.addMarker({ id: "hopper", lon: from[0], lat: from[1], pic: hopperPic, kind: "animal" });
      }
      map.moveMarker("hopper", to, { ms: 800, hop: true });
      if (stage) { try { stage.cheer(cheers++); } catch { /* optional */ } }
      showBtn.hidden = true;
      nextBtn.hidden = false;
      nextBtn.textContent = idx + 1 >= targets.length ? "Done" : "Next place";
      nextBtn.focus({ preventScroll: true });
    }

    function showIt(prefix) {
      phase = "shown";
      clearMarks();
      const node = map.highlight(kindOf(target), target.item.id);
      if (node) node.classList.add("gm-pulse");
      say.textContent = (prefix ? prefix + " " : "") + "Here it is.";
      try { ctx.announce && ctx.announce(say.textContent + " " + nameOf(target)); } catch { /* optional */ }
    }

    function onTap(hit) {
      if (stopped || !target || phase === "found") return;
      if (within(target, hit)) return found();
      // Name the tapped spot if it has a name (only what is drawn).
      const L = map.layers;
      const named = (L.places && hit.place) ? hit.place.name : (L.lines && hit.line) ? hit.line.name
        : (L.regions && hit.region && hit.region.name) ? nameOf({ layer: "regions", item: hit.region }) : "";
      showIt(named ? `That is ${named}.` : "");
    }

    const offTap = map.onTap(onTap);

    showBtn.addEventListener("click", () => { if (target && phase !== "found") showIt(""); });
    nextBtn.addEventListener("click", () => { idx += 1; askNext(); });

    function drawList() {
      listUl.textContent = "";
      for (const c of all) {
        const b = gmEl("button", { type: "button", class: "gm-row" }, nameOf(c));
        b.addEventListener("click", () => onTap({ keyboard: true, lonlat: ptOf(c), place: c.layer === "places" ? c.item : null, region: c.layer === "regions" ? c.item : null, line: null }));
        listUl.appendChild(gmEl("li", {}, b));
      }
    }

    function finish() {
      target = null;
      phase = "end";
      clearMarks();
      showBtn.hidden = true;
      nextBtn.hidden = true;
      setPrompt("You found them all.");
      say.textContent = "";
      const more = gmEl("button", { type: "button", class: "gm-btn" }, "More places");
      const back = gmEl("button", { type: "button", class: "gm-btn gm-quiet" }, "Back");
      more.addEventListener("click", () => { endRow.remove(); start(); });
      back.addEventListener("click", () => { try { ctx.back && ctx.back(); } catch { /* hub */ } });
      const endRow = gmEl("div", { class: "gm-buttons gm-end-row" }, more, back);
      root.insertBefore(endRow, stageEl);
      if (stage) { try { stage.cheer(3); } catch { /* optional */ } }
      try { ctx.done && ctx.done(); } catch { /* hub */ }
      prompt.focus({ preventScroll: true });
    }

    function start() {
      targets = chooseTargets(all, band, asked, rand);
      idx = 0;
      if (!targets.length) { setPrompt("There are no places to find on this map yet."); showBtn.hidden = true; return; }
      askNext();
    }
    start();

    return () => {
      stopped = true;
      offTap();
      if (stage) { try { stage.destroy(); } catch { /* ignore */ } }
      map.destroy();
      root.remove();
    };
  },
};
