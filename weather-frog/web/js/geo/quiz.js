// Geography Animals: the gentle quiz (spec 3.10, 5.2). One question at a time from country.quiz[partId], at most four a
// sitting, filtered by band. Kinds:
//   choice  2 to 4 buttons (b1 two, b2 and b3 up to three, b4 up to four), words and/or a picture
//   find    tap the place on the country map (the map engine through ctx.use("map")); the same places are always
//           also buttons under the map, so the map is never the only way
//   month   tap a month (b3 and up), with the climate bars when the country has them
// A right answer glows, its "why" line shows and an animal on the stage does a trick. Any other answer: that button
// dims quietly, the right one glows with "Here it is." and its "why", and the child taps it to go on. Nothing is
// counted and nothing on screen says "wrong". No timers decide anything.
//
//   const stop = runQuiz(el, ctx, ctx.quizFor("landuse"), { title: "How people use the land", onDone });
import { el, sv, tOf, bandOf, showsAt, stillOf, sayTo, readSlot, picEl, countryAnimals, makeStage } from "./reward.js";

const KINDS = ["choice", "find", "month"];
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const MAX_CHOICES = { 1: 2, 2: 3, 3: 3, 4: 4 };
const nonEmpty = (t) => !!t && (typeof t === "string" ? !!t.trim() : typeof t.b1 === "string" && !!t.b1.trim());

/** The choices a band sees: shown by band, capped (b1 2, b2 3, b3 3, b4 4), the answer always kept, data order. */
export function choicesFor(item, band) {
  const all = (item && Array.isArray(item.choices) ? item.choices : []).filter((c) => c && c.id != null && (nonEmpty(c.text) || c.pic) && showsAt(c, band));
  const cap = MAX_CHOICES[band] || 3;
  if (all.length <= cap) return all;
  const right = all.find((c) => c.id === item.answer);
  const others = all.filter((c) => c !== right).slice(0, cap - (right ? 1 : 0));
  return all.filter((c) => c === right || others.includes(c));
}

/** The things a "find" question can be answered with: its layer's items shown by band, target first-kept, up to 3. */
export function findOptions(item, country, band) {
  const tg = item && item.target;
  const layer = tg && (tg.layer === "regions" || tg.layer === "places") ? tg.layer : null;
  const all = layer && country && country.map && Array.isArray(country.map[layer]) ? country.map[layer].filter((x) => x && x.id && x.name && showsAt(x, band)) : [];
  const target = all.find((x) => x.id === tg.id);
  if (!target) return [];
  const others = all.filter((x) => x !== target).slice(0, Math.max(1, (MAX_CHOICES[band] || 3) - 1));
  return all.filter((x) => x === target || others.includes(x));
}

/** Is this item usable at this band (and, for "find", in this country)? */
export function usable(item, band, country) {
  if (!item || !KINDS.includes(item.kind) || !nonEmpty(item.q) || !showsAt(item, band)) return false;
  if (item.kind === "choice") { const cs = choicesFor(item, band); return cs.length >= 2 && cs.some((c) => c.id === item.answer); }
  if (item.kind === "month") { const m = Math.floor(Number(item.answer)); return band >= 3 && m >= 1 && m <= 12 && Number(item.answer) === m; }
  if (item.kind === "find") return !!(item.target && item.target.id) && (country === undefined || findOptions(item, country, band).length >= 2);
  return false;
}

/** pickItems(items, band, max = 4): the usable items for the band, in the data's order, at most max. */
export function pickItems(items, band, max = 4, country) {
  const b = Math.max(1, Math.min(4, Math.floor(Number(band)) || 1));
  return (Array.isArray(items) ? items : []).filter((it) => usable(it, b, country)).slice(0, Math.max(0, max));
}

/** runQuiz(el, ctx, items, { title, onDone, onBack }) -> stop function */
export function runQuiz(host, ctx, items, { title = "", onDone = null, onBack = null } = {}) {
  const band = bandOf(ctx), country = (ctx && ctx.country) || null;
  // The country (null when there is none) is passed on purpose: a "find" item with nothing to tap is left out.
  const list = pickItems(items, band, 4, country);
  const backWords = title ? `Back to ${title}` : "Back";
  let dead = false, map = null, stage = null, i = 0, cheers = 0;
  const met = [];
  const leave = (fn) => () => { stop(); if (typeof fn === "function") fn(); };

  const root = el("section", { class: "gp-quiz", "aria-label": "A little quiz", dataset: { gpQuiz: "1" } });
  const top = el("div", { class: "gp-top" }, el("button", { type: "button", class: "gp-back", text: "‹ " + backWords, onclick: leave(onBack || onDone) }));
  const heading = el("h2", { class: "gp-title", text: title ? `A little quiz: ${title}` : "A little quiz" });
  const body = el("div", { class: "gp-qbody" });
  const stageHost = el("div", { class: "gp-stage-host" });
  root.append(top, heading, body, stageHost);
  host.appendChild(root);
  stage = makeStage(stageHost, ctx, countryAnimals(country, 3));
  const mapP = ctx && typeof ctx.use === "function" ? Promise.resolve(ctx.use("map")).catch(() => null) : Promise.resolve(null);

  function say(text) { sayTo(ctx, root, text); }
  function clearBody() { if (map) { try { map.destroy(); } catch (e) { /* gone */ } map = null; } body.textContent = ""; }

  function finish() {
    clearBody();
    if (stage) stage.cheer(3);   // "together"
    const end = el("div", { class: "gp-end", dataset: { gpEnd: "1" } },
      el("p", { class: "gp-end-line", text: "You finished. The animals loved it." }),
      met.length ? el("ul", { class: "gp-met", "aria-label": "Things you met" }, met.map((m) => el("li", { text: m }))) : null,
      el("button", { type: "button", class: "gp-btn gp-go", text: backWords, onclick: leave(onDone) }));
    body.appendChild(end);
    say("You finished. The animals loved it.");
    const b = end.querySelector("button"); if (b) b.focus({ preventScroll: true });
  }

  function nextButton(why) {
    const last = i >= list.length - 1;
    return el("button", { type: "button", class: "gp-btn gp-go gp-next", text: last ? "Finish" : "Next", onclick: () => { if (why) met.push(why); i++; show(); } });
  }

  // The shared answer logic: `buttons` maps an option id to its button; `rightId` is the answer.
  function wire(item, buttons, rightId, whyEl) {
    const why = tOf(ctx, item.why);
    let settled = false, shown = false;
    const right = buttons.get(String(rightId)) || el("button", { type: "button", hidden: true });   // never expected; keeps a bad item from stopping the quiz
    function revealWhy(prefix) {
      whyEl.textContent = ""; whyEl.hidden = false;
      if (prefix) whyEl.appendChild(el("strong", { class: "gp-here", text: prefix + " " }));
      if (why) whyEl.appendChild(el("span", { text: why }));
      if (why && band <= 2) whyEl.appendChild(readSlot(why));
    }
    function goRight() {
      if (settled) return; settled = true;
      for (const b of buttons.values()) { b.setAttribute("aria-disabled", "true"); }
      right.classList.add("gp-right"); right.setAttribute("aria-pressed", "true");
      revealWhy("");
      if (stage) stage.cheer(cheers++);
      say(why || "Yes.");
      const nb = nextButton(why); body.appendChild(nb); nb.focus({ preventScroll: true });
    }
    function pick(id) {
      if (settled || dead) return;
      if (String(id) === String(rightId)) {
        if (shown) { if (why) met.push(why); settled = true; i++; show(); return; }   // after "Here it is.", the tap goes on
        goRight(); return;
      }
      const b = buttons.get(String(id));
      if (b) { b.classList.add("gp-dim"); b.setAttribute("aria-disabled", "true"); }
      reveal();
    }
    function reveal() {
      if (shown || settled || dead) return;
      shown = true;
      right.classList.add("gp-glow");
      revealWhy("Here it is.");
      say("Here it is. " + (why || ""));
      right.focus({ preventScroll: true });
    }
    for (const [id, b] of buttons) b.addEventListener("click", () => { if (b.getAttribute("aria-disabled") === "true" && String(id) !== String(rightId)) return; pick(id); });
    return { pick, reveal };
  }

  function questionHead(item) {
    const q = tOf(ctx, item.q);
    return el("div", { class: "gp-q" }, el("p", { class: "gp-qtext", id: `gpq-${item.id}`, text: q }), band <= 2 ? readSlot(q) : null);
  }

  function showChoice(item) {
    const opts = choicesFor(item, band);
    const row = el("div", { class: "gp-choices", role: "group", "aria-labelledby": `gpq-${item.id}` });
    const buttons = new Map();
    for (const c of opts) {
      const words = tOf(ctx, c.text);
      const b = el("button", { type: "button", class: "gp-choice" + (c.pic ? " has-pic" : ""), dataset: { id: c.id }, "aria-label": words || null },
        c.pic ? picEl(c.pic, band <= 1 ? 72 : 52) : null, words ? el("span", { class: "gp-choice-text", text: words }) : null);
      buttons.set(String(c.id), b); row.appendChild(b);
    }
    const whyEl = el("p", { class: "gp-why", hidden: true });
    body.append(questionHead(item), row, whyEl);
    wire(item, buttons, item.answer, whyEl);
  }

  function showMonth(item) {
    const months = country && country.parts && country.parts.climate && country.parts.climate.months;
    const rain = months && Array.isArray(months.rainMm) && months.rainMm.length === 12 && months.rainMm.every(Number.isFinite) ? months.rainMm : null;
    const top = rain ? Math.max(1, ...rain) : 1;
    const row = el("div", { class: "gp-months", role: "group", "aria-labelledby": `gpq-${item.id}` });
    const buttons = new Map();
    MONTHS.forEach((name, k) => {
      const label = rain ? `${name}: ${Math.round(rain[k])} millimetres of rain` : name;
      const b = el("button", { type: "button", class: "gp-month", dataset: { id: String(k + 1) }, "aria-label": label },
        rain ? el("span", { class: "gp-bar", "aria-hidden": "true", style: `height:${Math.max(4, Math.round((rain[k] / top) * 64))}px` }) : null,
        el("span", { class: "gp-month-name", text: name.slice(0, 3) }));
      buttons.set(String(k + 1), b); row.appendChild(b);
    });
    const whyEl = el("p", { class: "gp-why", hidden: true });
    body.append(questionHead(item), row, whyEl);
    if (months && months.check) body.appendChild(el("p", { class: "gp-note", text: "These numbers are still being checked." }));
    wire(item, buttons, Math.floor(Number(item.answer)), whyEl);
  }

  function showFind(item) {
    const opts = findOptions(item, country, band);
    const layer = item.target.layer;
    const mapBox = el("div", { class: "gp-findmap" });
    const row = el("div", { class: "gp-choices gp-findlist", role: "group", "aria-labelledby": `gpq-${item.id}` });
    const buttons = new Map();
    for (const o of opts) { const b = el("button", { type: "button", class: "gp-choice", dataset: { id: o.id }, text: o.name }); buttons.set(String(o.id), b); row.appendChild(b); }
    const whyEl = el("p", { class: "gp-why", hidden: true });
    const tapLine = el("p", { class: "gp-tapline", hidden: true });
    body.append(questionHead(item), mapBox, tapLine, row, whyEl);
    const w = wire(item, buttons, item.target.id, whyEl);
    const target = opts.find((o) => o.id === item.target.id);
    const lonlatOf = (o) => (layer === "places" ? [o.lon, o.lat] : o.labelAt);
    const at = item.id;
    mapP.then((mod) => {
      if (dead || i >= list.length || list[i].id !== at || !mod || typeof mod.createMap !== "function" || !target) return;
      try {
        map = mod.createMap(mapBox, { kind: "country", ctx, country, interactive: true, label: tOf(ctx, item.q) });
        map.onTap((hit) => {
          if (!hit || dead) return;
          const hitOpt = layer === "places" ? hit.place : hit.region;
          let near = false;
          try {
            const p = map.toScreen(lonlatOf(target)), q = map.toScreen(hit.lonlat);
            const width = (map.el && map.el.clientWidth) || mapBox.clientWidth || 320;
            near = Math.hypot(p[0] - q[0], p[1] - q[1]) <= Math.max(24, width * 0.06);
          } catch (e) { near = false; }
          if ((hitOpt && hitOpt.id === target.id) || near) {
            map.highlight(layer === "places" ? "place" : "region", target.id);
            w.pick(target.id);
            return;
          }
          const named = hit.place || hit.region;
          tapLine.hidden = false; tapLine.textContent = named && named.name ? `That is ${named.name}.` : "";
          map.highlight(layer === "places" ? "place" : "region", target.id);
          if (named && buttons.has(String(named.id)) && String(named.id) !== String(target.id)) w.pick(named.id);
          else w.reveal();
        });
      } catch (e) { map = null; }
    });
  }

  function show() {
    if (dead) return;
    clearBody();
    if (i >= list.length) { finish(); return; }
    const item = list[i];
    root.dataset.item = item.id;
    if (item.kind === "choice") showChoice(item);
    else if (item.kind === "month") showMonth(item);
    else showFind(item);
    const first = body.querySelector(".gp-qtext"); if (first) say(first.textContent);
  }

  if (!list.length) {
    body.appendChild(el("p", { class: "gp-note", text: "There are no questions here yet." }));
    body.appendChild(el("button", { type: "button", class: "gp-btn gp-go", text: backWords, onclick: leave(onDone) }));
  } else show();

  if (typeof window !== "undefined") window.__wfGeoQuiz = () => ({ items: list.map((x) => x.id), at: i, ended: !!root.querySelector("[data-gp-end]"), still: stillOf(ctx), stage: stage ? stage.info() : null });

  function stop() {
    if (dead) return; dead = true;
    if (map) { try { map.destroy(); } catch (e) { /* gone */ } map = null; }
    if (stage) { stage.destroy(); stage = null; }
    if (root.parentNode) root.parentNode.removeChild(root);
  }
  return stop;
}

// The quiz's little picture of the year, for anyone who wants it without the quiz (kept small; the full graph is W3's).
export function monthBars(rainMm, width = 240, height = 60) {
  const ok = Array.isArray(rainMm) && rainMm.length === 12 && rainMm.every(Number.isFinite);
  const g = sv("svg", { viewBox: `0 0 ${width} ${height}`, width, height, "aria-hidden": "true", class: "gp-monthbars" });
  if (!ok) return g;
  const top = Math.max(1, ...rainMm), bw = width / 12;
  rainMm.forEach((v, k) => g.appendChild(sv("rect", { x: (k * bw + 1).toFixed(1), y: (height - (v / top) * height).toFixed(1), width: (bw - 2).toFixed(1), height: ((v / top) * height).toFixed(1) })));
  return g;
}
