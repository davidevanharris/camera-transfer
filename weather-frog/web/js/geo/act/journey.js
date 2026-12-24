// Geography Animals: the Journey (spec 3.5). For one entry of country.journeys: the route on the country map (zoomed to
// the path plus 20%), a ship drawn in code, and the list of stops. "Go" moves the ship along `path` to the next stop,
// where its card opens. A stop of kind "lock" plays a side view drawn in code: the gates close, the water rises or
// falls by `steps` chambers to `level`, the gates open. b2 and up tap "Fill" / "Empty" for each chamber; b1 watches and
// taps "Next". b3 and b4 also see the water height at every stop along the bottom. Reduced motion: the ship jumps from
// stop to stop and the lock shows a before and an after picture. The last stop ends with a small cheer on the reward
// stage and marks the part explored (ctx.done()).
// Every word about the place comes from the data; this file knows nothing about any country.
import { el, sv, tOf, bandOf, showsOf, stillOf, sayTo, readSlot, countryAnimals, makeStage } from "../reward.js";

const SHIP_MS_PER_SEG = 450;
const FILL_MS = 1200;

/** The journeys this child can take: shown by band, with a path of 2+ points and at least one stop. */
export function journeysFor(ctx) {
  const c = ctx && ctx.country;
  const list = c && Array.isArray(c.journeys) ? c.journeys : [];
  return list.filter((j) => j && j.id && validPath(j.path).length >= 2 && cleanStops(j).length >= 1 && showsOf(ctx, j));
}
function validPath(path) {
  return (Array.isArray(path) ? path : []).filter((p) => Array.isArray(p) && Number.isFinite(p[0]) && Number.isFinite(p[1]));
}
/** The stops in the order of the path, each with `at` a whole index inside the path; bad ones left out. */
export function cleanStops(journey) {
  const n = validPath(journey && journey.path).length;
  const stops = (journey && Array.isArray(journey.stops) ? journey.stops : [])
    .filter((s) => s && s.id && s.name && Number.isInteger(s.at) && s.at >= 0 && s.at < n);
  return stops.map((s, k) => ({ s, k })).sort((a, b) => a.s.at - b.s.at || a.k - b.k).map((x) => x.s);
}
/** The water level after each stop: its `level`, else the one before (0 before the first). */
export function levelsOf(stops) {
  let lv = 0;
  return stops.map((s) => { if (Number.isFinite(s.level)) lv = s.level; return lv; });
}
/** "26 m", or in feet for imperial units; b4 adds the other unit in brackets. */
export function heightText(m, units, band) {
  const ft = Math.round(m * 3.28084), mm = Math.round(m * 10) / 10;
  const metric = `${mm} m`, imperial = `${ft} ft`;
  if (units === "imperial") return band >= 4 ? `${imperial} (${metric})` : imperial;
  return band >= 4 ? `${metric} (${imperial})` : metric;
}

/**
 * lockSVG({ steps, from, to, progress, gates, ship, labels, width, height }) -> SVG element (aria-hidden).
 * progress 0..steps: how many chambers are done (a fraction is a chamber filling or emptying).
 * gates "open" | "closed"; ship: 0 = before the lock, 1..steps = in that chamber, steps + 1 = beyond it.
 * Each chamber is a <g class="gp-chamber">.
 */
export function lockSVG({ steps = 1, from = 0, to = 0, progress = 0, gates = "open", ship = 0, labels = null, width = 320, height = 150 } = {}) {
  const n = Math.max(1, Math.min(6, Math.floor(Number(steps)) || 1));
  const a = Number.isFinite(from) ? from : 0, b = Number.isFinite(to) ? to : a;
  const p = Math.max(0, Math.min(n, Number(progress) || 0));
  const L = (k) => a + ((b - a) * k) / n;
  const lo = Math.min(a, b), range = Math.abs(b - a) || 1;
  const base = height - 18, side = 44, cw = (width - side * 2) / n;
  const yOf = (lv) => base - 28 - ((lv - lo) / range) * (height - 70);
  const levelIn = (j) => (p >= j ? L(j) : p <= j - 1 ? L(j - 1) : L(j - 1) + (L(j) - L(j - 1)) * (p - (j - 1)));
  const g = sv("svg", { viewBox: `0 0 ${width} ${height}`, width: "100%", class: "gp-lock", "aria-hidden": "true" });
  g.setAttribute("data-steps", String(n));
  g.appendChild(sv("rect", { x: 0, y: 0, width, height, class: "gp-lock-sky" }));
  const water = (x, w, lv, floor) => sv("rect", { x: x.toFixed(1), y: yOf(lv).toFixed(1), width: w.toFixed(1), height: Math.max(0, floor - yOf(lv)).toFixed(1), class: "gp-lock-water" });
  // The water before and beyond the lock.
  g.appendChild(water(0, side, L(0), base));
  g.appendChild(water(width - side, side, L(n), base));
  for (let j = 1; j <= n; j++) {
    const x = side + (j - 1) * cw, floor = Math.min(base, yOf(Math.min(L(j - 1), L(j))) + 24);
    const ch = sv("g", { class: "gp-chamber" });
    ch.setAttribute("data-chamber", String(j));
    ch.appendChild(water(x, cw, levelIn(j), floor));
    ch.appendChild(sv("rect", { x: x.toFixed(1), y: floor.toFixed(1), width: cw.toFixed(1), height: (height - floor).toFixed(1), class: "gp-lock-ground" }));
    g.appendChild(ch);
  }
  g.appendChild(sv("rect", { x: 0, y: base, width, height: height - base, class: "gp-lock-ground" }));
  // Gates between every two pieces of water.
  for (let k = 0; k <= n; k++) {
    const x = side + k * cw, top = yOf(Math.max(L(Math.max(0, k - 1)), L(Math.min(n, k + 1)), L(k))) - 10;
    // Only the gate in front of the ship opens (gate k sits between chamber k and k + 1), and only where the water on
    // both sides is level: before the lock the first gate, in chamber j gate j, beyond the lock the last gate.
    const closed = gates === "closed" || k !== Math.max(0, Math.min(n, Math.floor(Number(ship) || 0)));
    g.appendChild(sv("rect", { x: (x - 3).toFixed(1), y: closed ? top.toFixed(1) : (top - 18).toFixed(1), width: 6, height: closed ? (base - top).toFixed(1) : 12, class: closed ? "gp-gate is-closed" : "gp-gate is-open" }));
  }
  // The ship: a hull and a cabin, drawn in code, floating on the water where it is.
  const si = Math.max(0, Math.min(n + 1, Math.floor(Number(ship) || 0)));
  const sx = si === 0 ? side / 2 : si === n + 1 ? width - side / 2 : side + (si - 0.5) * cw;
  const sl = si === 0 ? L(0) : si === n + 1 ? L(n) : levelIn(si);
  const sy = yOf(sl), sw = Math.min(cw * 0.7, 46);
  g.appendChild(sv("path", { d: `M${(sx - sw / 2).toFixed(1)} ${(sy - 8).toFixed(1)} h${sw.toFixed(1)} l-5 10 h${(-(sw - 10)).toFixed(1)} z`, class: "gp-ship-hull" }));
  g.appendChild(sv("rect", { x: (sx - sw / 6).toFixed(1), y: (sy - 17).toFixed(1), width: (sw / 3).toFixed(1), height: 9, class: "gp-ship-cabin" }));
  if (labels) {
    g.appendChild(sv("text", { x: 4, y: (yOf(L(0)) - 4).toFixed(1), class: "gp-lock-label", text: labels.from || "" }));
    g.appendChild(sv("text", { x: width - 4, y: (yOf(L(n)) - 4).toFixed(1), class: "gp-lock-label", "text-anchor": "end", text: labels.to || "" }));
  }
  return g;
}

/** profileSVG(stops, levels, at, { units, band }) -> SVG: water height at each stop (b3 and b4). */
export function profileSVG(stops, levels, at, { units = "metric", band = 3, width = 320, height = 110 } = {}) {
  const n = stops.length, top = Math.max(1, ...levels), lo = Math.min(0, ...levels);
  const x = (k) => (n <= 1 ? width / 2 : 20 + (k * (width - 40)) / (n - 1));
  const y = (lv) => height - 26 - ((lv - lo) / (top - lo || 1)) * (height - 52);
  const words = stops.map((s, k) => `${s.name}: ${heightText(levels[k], units, band)}`).join("; ");
  const g = sv("svg", { viewBox: `0 0 ${width} ${height}`, width: "100%", class: "gp-profile", role: "img", "aria-label": `Water height above the sea at each stop. ${words}.` });
  let d = `M${x(0).toFixed(1)} ${y(levels[0]).toFixed(1)}`;
  for (let k = 1; k < n; k++) d += ` H${x(k).toFixed(1)} V${y(levels[k]).toFixed(1)}`;
  g.appendChild(sv("path", { d, class: "gp-profile-line" }));
  let shown = null;
  stops.forEach((s, k) => {
    g.appendChild(sv("circle", { cx: x(k).toFixed(1), cy: y(levels[k]).toFixed(1), r: k === at ? 7 : 4, class: k === at ? "gp-profile-dot is-here" : "gp-profile-dot" }));
    if (levels[k] !== shown) { g.appendChild(sv("text", { x: x(k).toFixed(1), y: (y(levels[k]) - 10).toFixed(1), "text-anchor": "middle", class: "gp-profile-label", text: heightText(levels[k], units, band) })); shown = levels[k]; }
  });
  g.appendChild(sv("text", { x: 4, y: height - 6, class: "gp-profile-axis", text: units === "imperial" ? "Water height above the sea (feet)" : "Water height above the sea (metres)" }));
  return g;
}

// A small route picture of its own, used when the map engine is not there.
function routeSVG(path, stops, width = 320, height = 180) {
  const lat0 = path.reduce((t, p) => t + p[1], 0) / path.length, k = Math.cos((lat0 * Math.PI) / 180);
  const pts = path.map((p) => [p[0] * k, -p[1]]);
  const xs = pts.map((p) => p[0]), ys = pts.map((p) => p[1]);
  const w = Math.max(1e-6, Math.max(...xs) - Math.min(...xs)), h = Math.max(1e-6, Math.max(...ys) - Math.min(...ys));
  const s = Math.min((width - 40) / w, (height - 40) / h), ox = (width - w * s) / 2, oy = (height - h * s) / 2;
  const to = (p) => [ox + (p[0] - Math.min(...xs)) * s, oy + (p[1] - Math.min(...ys)) * s];
  const scr = pts.map(to);
  const g = sv("svg", { viewBox: `0 0 ${width} ${height}`, width: "100%", class: "gp-route", "aria-hidden": "true" });
  g.appendChild(sv("rect", { x: 0, y: 0, width, height, class: "gp-route-sea" }));
  g.appendChild(sv("polyline", { points: scr.map((p) => p.map((v) => v.toFixed(1)).join(",")).join(" "), class: "gp-route-line" }));
  for (const st of stops) { const p = scr[st.at]; g.appendChild(sv("circle", { cx: p[0].toFixed(1), cy: p[1].toFixed(1), r: st.kind === "lock" ? 6 : 4, class: "gp-route-stop" + (st.kind === "lock" ? " is-lock" : "") })); }
  const ship = sv("g", { class: "gp-route-ship" });
  ship.appendChild(sv("path", { d: "M-11 -3 h22 l-4 7 h-14 z", class: "gp-ship-hull" }));
  ship.appendChild(sv("rect", { x: -4, y: -9, width: 8, height: 6, class: "gp-ship-cabin" }));
  g.appendChild(ship);
  const place = (fi) => { const i0 = Math.max(0, Math.min(scr.length - 1, Math.floor(fi))), i1 = Math.min(scr.length - 1, i0 + 1), f = fi - i0; const x = scr[i0][0] + (scr[i1][0] - scr[i0][0]) * f, y = scr[i0][1] + (scr[i1][1] - scr[i0][1]) * f; ship.setAttribute("transform", `translate(${x.toFixed(1)} ${y.toFixed(1)})`); };
  return { svg: g, place };
}

const KIND_WORDS = { sea: "Sea", lock: "Lock", lake: "Lake", cut: "Cut through the hills", bridge: "Bridge", port: "Port", town: "Town" };

export default {
  id: "journey",
  kind: "act",
  title: "Journey",
  icon: "emoji:🚢",
  minBand: 1,
  available(ctx) { return journeysFor(ctx).length > 0; },
  mount(host, ctx) {
    const band = bandOf(ctx), still = () => stillOf(ctx), units = (ctx && ctx.units) || "metric";
    const all = journeysFor(ctx);
    const want = (ctx && (ctx.arg || (ctx.route && ctx.route.arg))) || null;
    let journey = all.find((j) => j.id === want) || all[0] || null;
    const landuse = ctx && ctx.country && ctx.country.parts && ctx.country.parts.landuse;
    const partTitle = (landuse && landuse.title) || "How people use the land";
    let dead = false, timers = [], raf = 0, map = null, route = null, stage = null, doneCalled = false;
    let stops = [], levels = [], path = [], at = 0, visited = [], lock = null, moving = false, ended = false, shipIdx = 0;

    const root = el("section", { class: "gp-journey", dataset: { gpJourney: "1" } });
    host.appendChild(root);
    const later = (fn, ms) => { const t = setTimeout(() => { if (!dead) fn(); }, ms); timers.push(t); return t; };
    // Plays onFrame(0..1) over ms, then onEnd once. Time comes from the frames' own clock (the first frame is 0), and a
    // timer finishes it if frames stop coming (a hidden tab), so the journey can never get stuck halfway.
    const animate = (ms, onFrame, onEnd) => {
      let t0 = null, over = false;
      const end = () => { if (over || dead) return; over = true; cancelAnimationFrame(raf); onFrame(1); onEnd(); };
      const frame = (now) => {
        if (dead || over) return;
        if (t0 === null) t0 = now;
        const f = Math.min(1, (now - t0) / ms);
        if (f >= 1) { end(); return; }
        onFrame(f); raf = requestAnimationFrame(frame);
      };
      raf = requestAnimationFrame(frame);
      later(end, ms + 400);
    };
    const say = (t) => sayTo(ctx, root, t);
    const back = () => { if (ctx && typeof ctx.back === "function") ctx.back(); };

    // The hub draws "Back to <part>" and the activity's title above this; the end of the journey offers the way back too.
    if (!journey) { root.appendChild(el("p", { class: "gp-note", text: "There is no journey here yet." })); return () => { dead = true; if (root.parentNode) root.parentNode.removeChild(root); }; }

    const heading = el("h3", { class: "gp-title" });
    const intro = el("p", { class: "gp-intro" });
    const chooser = all.length > 1 ? el("div", { class: "gp-chips", role: "group", "aria-label": "Journeys" }) : null;
    const picture = el("div", { class: "gp-journey-pic" });
    const stopList = el("ol", { class: "gp-stops", "aria-label": "Stops" });
    const card = el("div", { class: "gp-stopcard", role: "group", "aria-live": "polite" });
    const controls = el("div", { class: "gp-controls" });
    const profile = el("div", { class: "gp-profile-box" });
    const stageHost = el("div", { class: "gp-stage-host" });
    root.append(heading, intro, chooser, picture, card, controls, profile, stopList, stageHost);

    if (chooser) for (const j of all) chooser.appendChild(el("button", { type: "button", class: "gp-chip", "aria-pressed": String(j === journey), text: j.title || j.id, onclick: () => { journey = j; [...chooser.children].forEach((b, k) => b.setAttribute("aria-pressed", String(all[k] === j))); start(); } }));

    const mapP = ctx && typeof ctx.use === "function" ? Promise.resolve(ctx.use("map")).catch(() => null) : Promise.resolve(null);

    function clearAll() {
      timers.forEach(clearTimeout); timers = []; cancelAnimationFrame(raf);
      if (map) { try { map.destroy(); } catch (e) { /* gone */ } map = null; }
      if (stage) { stage.destroy(); stage = null; }
      route = null; picture.textContent = ""; card.textContent = ""; controls.textContent = ""; profile.textContent = ""; stopList.textContent = ""; stageHost.textContent = "";
    }

    function start() {
      clearAll();
      path = validPath(journey.path); stops = cleanStops(journey); levels = levelsOf(stops);
      at = 0; visited = []; lock = null; moving = false; ended = false; shipIdx = stops[0].at;
      heading.textContent = journey.title || "Journey";
      intro.textContent = tOf(ctx, journey.intro); intro.hidden = !intro.textContent;
      if (intro.textContent && band <= 2) intro.appendChild(readSlot(intro.textContent));
      // The picture: the map engine when it is there, else a small route drawing of our own.
      route = routeSVG(path, stops); picture.appendChild(route.svg); route.place(shipIdx);
      const mine = journey;
      mapP.then((mod) => {
        if (dead || journey !== mine || !mod || typeof mod.createMap !== "function") return;
        try {
          const box = el("div", { class: "gp-journey-map" });
          const m = mod.createMap(box, { kind: "country", ctx, country: ctx.country, interactive: true, label: journey.title || "Journey" });
          picture.textContent = ""; picture.appendChild(box); map = m; route = null;
          m.addPath("journey", path, { dashed: true });
          for (const s of stops) m.addMarker({ id: "stop-" + s.id, lon: path[s.at][0], lat: path[s.at][1], label: s.name, kind: "stop" });
          m.addMarker({ id: "ship", lon: path[shipIdx][0], lat: path[shipIdx][1], label: "The ship", pic: "emoji:🚢", kind: "vehicle" });
          m.zoomTo(grownBounds(path, 0.2), { ms: still() ? 0 : 400 });
        } catch (e) { map = null; picture.textContent = ""; route = routeSVG(path, stops); picture.appendChild(route.svg); route.place(shipIdx); }
      });
      stops.forEach((s, k) => stopList.appendChild(el("li", { class: "gp-stop", dataset: { id: s.id, kind: s.kind || "" } }, el("span", { class: "gp-stop-name", text: s.name }), el("span", { class: "gp-stop-kind", text: KIND_WORDS[s.kind] || "" }))));
      arrive(0);
    }

    function drawList() {
      [...stopList.children].forEach((li, k) => {
        li.classList.toggle("is-visited", visited.includes(stops[k].id));
        if (k === at) li.setAttribute("aria-current", "step"); else li.removeAttribute("aria-current");
      });
    }
    function drawProfile() {
      profile.textContent = "";
      if (band >= 3 && stops.some((s) => Number.isFinite(s.level))) profile.appendChild(profileSVG(stops, levels, at, { units, band }));
    }

    function arrive(k) {
      at = k; const s = stops[k];
      if (!visited.includes(s.id)) visited.push(s.id);
      root.dataset.at = s.id;
      drawList(); drawProfile();
      card.textContent = ""; controls.textContent = "";
      const words = tOf(ctx, s.text);
      card.append(el("h3", { class: "gp-stop-title", text: s.name }), KIND_WORDS[s.kind] ? el("p", { class: "gp-stop-kindline", text: KIND_WORDS[s.kind] }) : null,
        words ? el("p", { class: "gp-stop-text", text: words, dataset: { src: s.src || "" } }) : null, words && band <= 2 ? readSlot(words) : null);
      say(`${s.name}. ${words}`);
      if (s.kind === "lock") startLock(k); else readyToGo();
    }

    function readyToGo() {
      controls.textContent = "";
      if (at >= stops.length - 1) { finish(); return; }
      const go = el("button", { type: "button", class: "gp-btn gp-go", dataset: { go: "1" }, text: band <= 1 ? "Next" : "Go", onclick: () => goNext() });
      controls.appendChild(go);
    }

    function goNext() {
      if (moving || ended || dead) return;
      const from = stops[at].at, to = stops[at + 1].at;
      moving = true; controls.textContent = "";
      moveShip(from, to, () => { moving = false; arrive(at + 1); const b = controls.querySelector("button"); if (b) b.focus({ preventScroll: true }); });
    }

    function moveShip(from, to, then) {
      if (still() || to === from) { setShip(to); then(); return; }
      if (map) {
        let i = from;
        const step = () => { if (dead) return; i++; try { map.moveMarker("ship", path[i], { ms: SHIP_MS_PER_SEG }); } catch (e) { /* ignore */ } shipIdx = i; if (i < to) later(step, SHIP_MS_PER_SEG); else later(then, SHIP_MS_PER_SEG); };
        step(); return;
      }
      animate(SHIP_MS_PER_SEG * (to - from), (f) => { if (route) route.place(from + (to - from) * f); }, () => { shipIdx = to; then(); });
    }
    function setShip(i) {
      shipIdx = i;
      if (map) { try { map.moveMarker("ship", path[i], { ms: 0 }); } catch (e) { /* ignore */ } }
      if (route) route.place(i);
    }

    // ---------------- the lock ----------------
    function startLock(k) {
      const s = stops[k], steps = Math.max(1, Math.min(6, Math.floor(Number(s.steps)) || 1));
      const from = k > 0 ? levels[k - 1] : 0, to = levels[k];
      const up = to > from, down = to < from;
      const labels = band >= 3 ? { from: heightText(from, units, band), to: heightText(to, units, band) } : null;
      lock = { id: s.id, steps, from, to, done: 0, busy: false };
      const box = el("div", { class: "gp-lockbox", dataset: { steps: String(steps) } });
      card.appendChild(box);
      const verb = up ? "Fill" : down ? "Empty" : "Next";
      const moveWord = up ? "The water rises and the ship floats up." : down ? "The water flows out and the ship goes down." : "The ship moves on.";
      if (still()) {
        // Pictures in place of movement: before and after.
        box.append(
          el("figure", { class: "gp-lock-before" }, lockSVG({ steps, from, to, progress: 0, gates: "closed", ship: 1, labels }), el("figcaption", { text: "Before" })),
          el("figure", { class: "gp-lock-after" }, lockSVG({ steps, from, to, progress: steps, gates: "open", ship: steps + 1, labels }), el("figcaption", { text: "After" })));
        lock.done = steps;
        box.appendChild(el("p", { class: "gp-lock-words", text: moveWord }));
        readyToGo();
        return;
      }
      const view = el("div", { class: "gp-lock-view" });
      const words = el("p", { class: "gp-lock-words" });
      box.append(view, words);
      const render = (progress, gates, ship) => { view.textContent = ""; view.appendChild(lockSVG({ steps, from, to, progress, gates, ship, labels })); };
      render(0, "open", 0);
      const doChamber = (after) => {
        if (lock.busy || dead) return;
        lock.busy = true;
        const j = lock.done;
        render(j, "closed", j + 1);
        words.textContent = "The gates close.";
        later(() => {
          words.textContent = moveWord; say(moveWord);
          animate(FILL_MS, (f) => render(j + f, "closed", j + 1), () => {
            lock.done = j + 1; lock.busy = false;
            render(lock.done, "open", lock.done === steps ? steps + 1 : j + 1);
            words.textContent = lock.done === steps ? "The gates open. The ship sails on." : "The gates open.";
            after();
          });
        }, 500);
      };
      if (band <= 1) {
        // b1 watches: every chamber plays by itself, then "Next".
        const run = () => { if (lock.done < steps) doChamber(run); else readyToGo(); };
        later(run, 600);
      } else {
        const button = el("button", { type: "button", class: "gp-btn gp-fill", dataset: { fill: "1" } });
        const label = () => { button.textContent = steps > 1 ? `${verb}: chamber ${lock.done + 1}` : verb; };
        label();
        button.addEventListener("click", () => { if (lock.busy) return; button.disabled = true; doChamber(() => { if (lock.done < steps) { button.disabled = false; label(); button.focus({ preventScroll: true }); } else { button.remove(); readyToGo(); const g = controls.querySelector("button"); if (g) g.focus({ preventScroll: true }); } }); });
        controls.appendChild(button);
      }
    }

    function finish() {
      if (ended) return;
      ended = true; root.dataset.ended = "1";
      const line = "You reached the end of the journey.";
      controls.textContent = "";
      controls.append(el("p", { class: "gp-end-line", text: line }),
        el("button", { type: "button", class: "gp-btn", text: "Go again", onclick: () => start() }),
        el("button", { type: "button", class: "gp-btn gp-go", text: `Back to ${partTitle}`, onclick: back }));
      if (!stage) stage = makeStage(stageHost, ctx, countryAnimals(ctx && ctx.country, 3));
      stage.cheer(3);   // "together"
      say(line);
      if (!doneCalled && ctx && typeof ctx.done === "function") { doneCalled = true; try { ctx.done(); } catch (e) { /* the hub's business */ } }
    }

    if (typeof window !== "undefined") window.__wfGeoJourney = () => ({ journey: journey ? journey.id : null, stops: stops.map((s) => s.id), at: stops[at] ? stops[at].id : null, visited: visited.slice(), lock: lock ? { ...lock } : null, ended, moving, map: !!map, still: still() });

    start();
    function unmount() { if (dead) return; dead = true; clearAll(); if (root.parentNode) root.parentNode.removeChild(root); }
    return unmount;
  },
};

function grownBounds(points, grow) {
  const xs = points.map((p) => p[0]), ys = points.map((p) => p[1]);
  let w = Math.min(...xs), e = Math.max(...xs), s = Math.min(...ys), n = Math.max(...ys);
  const dx = Math.max(0.05, (e - w) * grow), dy = Math.max(0.05, (n - s) * grow);
  return [w - dx, s - dy, e + dx, n + dy];
}
