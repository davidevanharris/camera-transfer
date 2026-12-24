// Geography Animals: the country page (spec 2.1, W3). Header (flag, name, local name, "Easier words / More
// detail"), the parts in PART_FILES order, the activity buttons under each part (ACTS_OF; one Journey button per
// entry in journeys), a quiz button when the part has quiz items for the band, and the stamp moment.
//   b1, b2: one part open at a time with a big "Next" card.   b3, b4: a contents strip at the top, every part below.
// A part counts as explored when it has been scrolled (or stepped) to its end, or one of its activities finished.
// mountCountry(el, ctx) -> unmount.  stampSVG(country, day, size) -> element (a round stamp drawn in code).
import { PART_FILES, ACTS_OF, loadParts, loadActs, part as partMod, act as actMod } from "./registry.js";
import { bandText, shows, nudgeBand, getBand, hasStamp, stamps, setStampNeed } from "./store.js";
import { pic, readButton } from "./ui.js";
import { makeProjection } from "./geomath.js";
import { flagSVG } from "./flag.js";
import { el, svgEl, list, isNum, isStill, say, languageName, endMark, today, dayWords } from "./gc-kit.js";

const openIndex = new Map();   // iso2 -> the part open in b1/b2, so coming back from an activity lands on it
const momentShown = new Set(); // iso2 whose stamp moment has been shown in this visit
let lastState = { iso2: null, band: null, parts: [], open: null, acts: {}, quiz: [] };
// For tests: what the country page shows now.
export const countryState = () => JSON.parse(JSON.stringify(lastState));
if (typeof window !== "undefined") window.__wfGeoCountry = countryState;

// ctx with another band (after "Easier words" / "More detail"); everything else is the hub's.
function withBand(ctx, band) {
  const c = ctx.country;
  return { ...ctx, band, t: (text) => bandText(text, band), shows: (item) => shows(item, band),
    quizFor: (pid) => list(c && c.quiz && c.quiz[pid]).filter((it) => it && shows(it, band)) };
}
const titleOf = (country, mod) => (country && country.parts && country.parts[mod.id] && country.parts[mod.id].title) || mod.title || mod.id;
const usable = (mod, c) => { try { return !!mod && c.band >= (mod.minBand || 1) && (typeof mod.available !== "function" || !!mod.available(c)); } catch (e) { return false; } };

export function mountCountry(host, ctx0) {
  const country = ctx0 && ctx0.country;
  const root = el("div", { class: "gc-page" });
  host.appendChild(root);
  if (!country) { root.appendChild(el("p", { class: "gc-soft" }, "This country is not ready yet.")); return () => root.remove(); }
  const iso2 = String(country.iso2 || "").toLowerCase();
  const need = country.stamp && isNum(country.stamp.need) ? country.stamp.need : 5;
  try { setStampNeed(iso2, need); } catch (e) { /* ignore */ }
  let band = isNum(ctx0.band) ? ctx0.band : getBand() || 1;
  let alive = true, cleanups = [], io = null, quizLib, rewardLib;
  const seenHere = new Set();

  // The stamp moment shows here when exploring makes the stamp newly collected.
  function seen(pid) {
    if (!pid || seenHere.has(pid)) return;
    seenHere.add(pid);
    const had = hasStamp(iso2);
    try { if (typeof ctx0.seen === "function") ctx0.seen(pid); } catch (e) { /* ignore */ }
    if (!had && hasStamp(iso2)) moment();
  }
  function makeCtx() {
    const c = withBand(ctx0, band);
    c.seen = seen;
    c.reachedEnd = seen;
    return c;
  }

  function cleanup() {
    if (io) { io.disconnect(); io = null; }
    for (const f of cleanups.splice(0)) { try { f(); } catch (e) { /* ignore */ } }
  }

  function header(c) {
    const f = country.parts && country.parts.flag;
    const local = country.nameLocal && country.nameLocal !== country.name
      ? el("p", { class: "gc-local" }, el("span", { lang: country.nameLocalLang || null }, country.nameLocal),
        country.nameLocalLang && languageName(country, country.nameLocalLang) ? ` (in ${languageName(country, country.nameLocalLang)})` : "")
      : null;
    const easier = el("button", { type: "button", class: "gc-btn gc-band", "data-band": "-1", disabled: band <= 1, onclick: () => setBand(-1) }, "Easier words");
    const more = el("button", { type: "button", class: "gc-btn gc-band", "data-band": "1", disabled: band >= 4, onclick: () => setBand(1) }, "More detail");
    return el("header", { class: "gc-head" },
      f && list(f.shapes).length ? el("div", { class: "gc-head-flag" }, flagSVG(f, { width: 84, label: `The flag of ${country.name}` })) : null,
      el("div", { class: "gc-head-text" }, el("h2", { class: "gc-name", id: "gc-name", tabindex: "-1" }, country.name), local),
      el("div", { class: "gc-bandbtns", role: "group", "aria-label": "Words" }, easier, more));
  }
  function setBand(by) {
    const was = band;
    try { band = nudgeBand(by); } catch (e) { band = Math.max(1, Math.min(4, band + by)); }
    if (band === was) return;
    render().then(() => {
      const b = root.querySelector(`.gc-band[data-band="${by}"]`);
      if (b && !b.disabled) b.focus(); else { const h = root.querySelector("#gc-name"); if (h) h.focus(); }
      say(c0(), by < 0 ? "Easier words now." : "More detail now.");
    });
  }
  const c0 = () => makeCtx();

  // Activity buttons, the quiz button and the quiz panel for one part.
  function extras(c, mod, card) {
    const row = el("div", { class: "gc-acts" });
    const shown = [];
    for (const id of ACTS_OF[mod.id] || []) {
      const a = actMod(id);
      if (!usable(a, c)) continue;
      if (id === "journey") {
        for (const j of list(country.journeys)) {
          if (!j || !j.id || !shows(j, band)) continue;
          shown.push(`journey:${j.id}`);
          row.appendChild(el("button", { type: "button", class: "gc-act", "data-act": "journey", "data-arg": j.id, onclick: () => c.openAct("journey", j.id) },
            pic(a.icon || "emoji:🚢", 28), el("span", {}, j.title || a.title)));
        }
      } else {
        shown.push(id);
        row.appendChild(el("button", { type: "button", class: "gc-act", "data-act": id, onclick: () => c.openAct(id) }, pic(a.icon, 28), el("span", {}, a.title)));
      }
    }
    lastState.acts[mod.id] = shown;
    const items = typeof c.quizFor === "function" ? c.quizFor(mod.id) : [];
    if (items.length && quizLib && typeof quizLib.runQuiz === "function") {
      lastState.quiz.push(mod.id);
      const panel = el("div", { class: "gc-quiz", hidden: true });
      const btn = el("button", { type: "button", class: "gc-act gc-quizbtn", "data-quiz": mod.id }, pic("emoji:❓", 28), el("span", {}, "A little quiz"));
      let stop = null;
      const close = () => { if (stop) { try { stop(); } catch (e) { /* ignore */ } stop = null; } panel.hidden = true; panel.replaceChildren(); btn.hidden = false; };
      btn.addEventListener("click", () => {
        btn.hidden = true; panel.hidden = false;
        try {
          stop = quizLib.runQuiz(panel, c, items, { title: titleOf(country, mod), onDone: () => { seen(mod.id); close(); btn.focus(); } });
        } catch (e) { close(); }
      });
      cleanups.push(close);
      row.appendChild(btn);
      card.appendChild(panel);
    }
    return row.children.length ? row : null;
  }

  function partCard(c, mod, { headingLevel = "h3" } = {}) {
    const card = el("section", { class: "gc-part", id: `gc-part-${mod.id}`, "data-part": mod.id, "aria-labelledby": `gc-h-${mod.id}` });
    card.appendChild(el(headingLevel, { class: "gc-part-title", id: `gc-h-${mod.id}`, tabindex: "-1" }, pic(mod.icon, 32), el("span", {}, titleOf(country, mod))));
    const body = el("div", { class: "gc-part-body" });
    card.appendChild(body);
    try {
      const un = mod.mount(body, c);
      if (typeof un === "function") cleanups.push(un);
    } catch (e) { body.appendChild(el("p", { class: "gc-soft" }, "This part could not be shown.")); }
    // Spec 1.4: b3 reads aloud on request, one button per part (b1 and b2 have one on every fact already).
    if (c.band === 3) {
      let rb = null;
      try { rb = readButton(() => (body.innerText || body.textContent || "").replace(/\s+/g, " ").trim()); } catch (e) { rb = null; }
      if (rb) card.insertBefore(rb, body);
    }
    const ex = extras(c, mod, card);
    if (ex) card.insertBefore(ex, card.querySelector(".gc-quiz"));
    // Parts that are stepped through say so themselves; the rest are explored when their end has been seen.
    if (!mod.stepped && !body.querySelector(".gc-end")) body.appendChild(endMark());
    return card;
  }

  function watchEnds() {
    const ends = [...root.querySelectorAll(".gc-part .gc-end")];
    if (!ends.length) return;
    if (typeof IntersectionObserver === "undefined") return;
    io = new IntersectionObserver((entries) => {
      for (const e of entries) if (e.isIntersecting) { const p = e.target.closest(".gc-part"); if (p && p.dataset.part) seen(p.dataset.part); io && io.unobserve(e.target); }
    }, { threshold: 0.01 });
    ends.forEach((x) => io.observe(x));
  }

  async function render() {
    cleanup();
    lastState = { iso2, band, parts: [], open: null, acts: {}, quiz: [] };
    const c = makeCtx();
    let mods = [];
    try { await Promise.all([loadParts(), loadActs()]); } catch (e) { /* missing files are left out */ }
    try { quizLib = quizLib === undefined && typeof c.use === "function" ? await c.use("quiz") : quizLib || null; } catch (e) { quizLib = null; }
    if (!alive) return;
    mods = PART_FILES.map((id) => partMod(id)).filter((m) => usable(m, c));
    lastState.parts = mods.map((m) => m.id);
    root.replaceChildren(header(c));
    if (!mods.length) { root.appendChild(el("p", { class: "gc-soft" }, "More about this country is coming.")); return; }
    if (band >= 3) {
      const nav = el("nav", { class: "gc-contents", "aria-label": "Parts of this page" });
      for (const m of mods) {
        nav.appendChild(el("button", { type: "button", class: "gc-chip", "data-goto": m.id, onclick: () => {
          const s = root.querySelector(`#gc-part-${m.id}`), h = root.querySelector(`#gc-h-${m.id}`);
          if (s) s.scrollIntoView({ behavior: isStill(c) ? "auto" : "smooth", block: "start" });
          if (h) h.focus({ preventScroll: true });
        } }, titleOf(country, m)));
      }
      root.appendChild(nav);
      for (const m of mods) root.appendChild(partCard(c, m));
      watchEnds();
    } else {
      let i = Math.max(0, mods.findIndex((m) => m.id === openIndex.get(iso2)));
      const slot = el("div", { class: "gc-one" });
      root.appendChild(slot);
      const show = (k, focus) => {
        cleanup();
        i = Math.max(0, Math.min(mods.length - 1, k));
        openIndex.set(iso2, mods[i].id);
        lastState.open = mods[i].id; lastState.acts = {}; lastState.quiz = [];
        const card = partCard(c, mods[i], { headingLevel: "h3" });
        const nav = el("div", { class: "gc-nextrow" });
        if (i > 0) nav.appendChild(el("button", { type: "button", class: "gc-btn", onclick: () => show(i - 1, true) }, `‹ ${titleOf(country, mods[i - 1])}`));
        if (i < mods.length - 1) {
          const nx = mods[i + 1];
          nav.appendChild(el("button", { type: "button", class: "gc-next", "data-next": nx.id, onclick: () => { if (!mods[i].stepped) seen(mods[i].id); show(i + 1, true); } },
            pic(nx.icon, 44), el("span", {}, el("small", {}, "Next"), el("b", {}, titleOf(country, nx)))));
        } else {
          nav.appendChild(el("button", { type: "button", class: "gc-next", "data-next": "", onclick: () => { if (!mods[i].stepped) seen(mods[i].id); show(0, true); } },
            pic(mods[0].icon, 44), el("span", {}, el("small", {}, "Back to the start"), el("b", {}, titleOf(country, mods[0])))));
        }
        slot.replaceChildren(card, nav);
        watchEnds();
        if (focus) { const h = card.querySelector(".gc-part-title"); if (h) h.focus(); if (card.scrollIntoView) card.scrollIntoView({ block: "start" }); }
      };
      show(i, false);
    }
    // Coming back to the page after an activity collected the stamp: show the moment once.
    const st = list(stamps()).find((s) => s && s.iso2 === iso2);
    if (st && st.day === today() && !momentShown.has(iso2)) moment();
  }

  async function moment() {
    if (!alive || momentShown.has(iso2)) return;
    momentShown.add(iso2);
    const c = makeCtx();
    const st = list(stamps()).find((s) => s && s.iso2 === iso2);
    const day = (st && st.day) || today();
    const line = (country.stamp && country.stamp.line && bandText(country.stamp.line, band)) || `You explored ${country.name}!`;
    const still = isStill(c);
    const stageBox = el("div", { class: "gc-moment-stage" });
    const stampEl = stampSVG(country, day, 168);
    const presser = country.stamp && country.stamp.pic ? el("span", { class: `gc-presser${still ? "" : " gc-press-move"}`, "aria-hidden": "true" }, pic(country.stamp.pic, 72)) : null;
    const close = el("button", { type: "button", class: "gc-btn gc-btn-main" }, "Lovely!");
    const box = el("div", { class: `gc-moment${still ? " gc-still" : ""}`, role: "dialog", "aria-modal": "false", "aria-labelledby": "gc-moment-line" },
      el("div", { class: "gc-moment-card" }, el("div", { class: "gc-moment-pic" }, stampEl, presser), el("p", { class: "gc-moment-line", id: "gc-moment-line" }, line),
        el("p", { class: "gc-soft" }, "The stamp is in your passport."), stageBox, close));
    root.appendChild(box);
    say(c, `${line} The stamp is in your passport.`);
    let stage = null;
    try {
      rewardLib = rewardLib === undefined && typeof c.use === "function" ? await c.use("reward") : rewardLib || null;
      const ids = list(country.parts && country.parts.animals && country.parts.animals.list).map((a) => a && a.animal).filter(Boolean).slice(0, 3);
      if (alive && rewardLib && typeof rewardLib.makeStage === "function" && ids.length) { stage = rewardLib.makeStage(stageBox, c, ids); stage.cheer(3); }
    } catch (e) { stage = null; }
    const shut = () => { if (stage && stage.destroy) try { stage.destroy(); } catch (e) { /* ignore */ } box.remove(); const h = root.querySelector("#gc-name"); if (h) h.focus(); };
    close.addEventListener("click", shut);
    close.focus();
    cleanups.push(() => { if (stage && stage.destroy) try { stage.destroy(); } catch (e) { /* ignore */ } });
  }

  render();
  // Going further for older learners (docs/geography-advanced-spec.md section 8): after the parts; draws nothing unless chosen.
  const advEl = el("div", { class: "gc-adv" });
  host.appendChild(advEl);
  let stopAdv = null;
  if (typeof ctx0.use === "function") Promise.resolve(ctx0.use("advanced")).then((a) => { if (alive && a && typeof a.mountAdvanced === "function") { try { stopAdv = a.mountAdvanced(advEl, ctx0); } catch (e) { stopAdv = null; } } }).catch(() => {});
  return () => { alive = false; cleanup(); root.remove(); try { if (stopAdv) stopAdv(); } catch (e) { /* ignore */ } advEl.remove(); };
}

// A round stamp: the country's name around the rim, its outline faintly behind the stamp picture, the day below.
export function stampSVG(country, day, size = 120) {
  const S = Math.max(48, +size || 120), r = S / 2, name = String((country && country.name) || "").toUpperCase();
  const id = `gcs${Math.random().toString(36).slice(2, 8)}`;
  const wrap = el("span", { class: "gc-stamp", role: "img", style: `width:${S}px;height:${S}px`,
    "aria-label": `Stamp: ${country && country.name ? country.name : ""}${day ? ", collected " + dayWords(day) : ""}` });
  const s = svgEl("svg", { viewBox: `0 0 ${S} ${S}`, width: S, height: S, "aria-hidden": "true" });
  s.appendChild(svgEl("defs", {}, svgEl("path", { id, d: `M ${r},${r} m -${r * 0.78},0 a ${r * 0.78},${r * 0.78} 0 1,1 ${r * 1.56},0` })));
  s.appendChild(svgEl("circle", { cx: r, cy: r, r: r - 2, class: "gc-stamp-rim" }));
  s.appendChild(svgEl("circle", { cx: r, cy: r, r: r * 0.66, class: "gc-stamp-inner" }));
  const d = outlineD(country, S * 0.5, S * 0.5, S * 0.25, S * 0.22);
  if (d) s.appendChild(svgEl("path", { d, class: "gc-stamp-outline" }));
  s.appendChild(svgEl("text", { class: "gc-stamp-name", "font-size": Math.max(8, S * 0.11) }, svgEl("textPath", { href: `#${id}`, startOffset: "50%", "text-anchor": "middle" }, name)));
  if (day) s.appendChild(svgEl("text", { x: r, y: S * 0.86, "text-anchor": "middle", class: "gc-stamp-day", "font-size": Math.max(7, S * 0.075) }, day));
  wrap.appendChild(s);
  const p = country && country.stamp && country.stamp.pic;
  if (p) { const pp = pic(p, Math.round(S * 0.36)); pp.classList.add("gc-stamp-pic"); wrap.appendChild(pp); }
  return wrap;
}

// The outline rings, projected with the file's own projection, fitted into a w x h box at (x, y).
function outlineD(country, w, h, x, y) {
  const m = country && country.map;
  if (!m) return "";
  const P = makeProjection(m.projection);
  const rings = list(m.outline).filter((r) => Array.isArray(r) && r.length >= 3).map((r) => r.filter((p) => Array.isArray(p) && p.length >= 2).map((p) => P.to(p)));
  const pts = rings.flat();
  if (!pts.length) return "";
  const xs = pts.map((p) => p[0]), ys = pts.map((p) => p[1]);
  const x0 = Math.min(...xs), y0 = Math.min(...ys), sw = Math.max(1e-6, Math.max(...xs) - x0), sh = Math.max(1e-6, Math.max(...ys) - y0);
  const k = Math.min(w / sw, h / sh), ox = x + (w - sw * k) / 2, oy = y + (h - sh * k) / 2;
  return rings.map((r) => "M" + r.map((p) => `${(ox + (p[0] - x0) * k).toFixed(1)},${(oy + (p[1] - y0) * k).toFixed(1)}`).join("L") + "Z").join("");
}
