// Geography Animals: Compass and directions (W2, docs/geography-animals-spec.md 3.3).
// Two modes. "Which way?": we are at one place; which way is another? 4 arrows (b1, b2) or 8 (b3, b4); the right
// arrow is the compass point nearest the true bearing on the sphere. "Go that way": an animal stands on a place; a
// direction sends it to the nearest place in that 90 (or 45) degree sector. b4 also sees degrees and km.
// Directions and distances are computed with geomath.js, never read off the drawing.
import { createMap, compassRose, gmEl, layersForBand } from "../map.js";
import { bearingDeg, haversineKm, compass4, compass8, COMPASS_WORDS, roundKm } from "../geomath.js";
import { readButton } from "../ui.js";

const arr = (v) => (Array.isArray(v) ? v : []);
export const POINTS4 = ["N", "E", "S", "W"];
export const POINTS8 = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];
export const POINT_DEG = { N: 0, NE: 45, E: 90, SE: 135, S: 180, SW: 225, W: 270, NW: 315 };
export const ARROWS = { N: "↑", NE: "↗", E: "→", SE: "↘", S: "↓", SW: "↙", W: "←", NW: "↖" };
const MIN_APART_DEG = 0.3;

const ll = (p) => [Number(p.lon), Number(p.lat)];
export function angleGap(a, b) { const d = Math.abs(((a - b) % 360 + 540) % 360 - 180); return d; }

export function compassPlaces(country, band, shows) {
  const ok = (it) => (typeof shows === "function" ? shows(it) : (it.minBand || 1) <= band && band <= (it.maxBand || 4));
  return arr(country && country.map && country.map.places).filter((p) => p && p.id && isFinite(p.lon) && isFinite(p.lat) && ok(p));
}

// Every ordered pair of places at least 0.3 degrees apart.
export function compassPairs(places) {
  const out = [];
  for (const a of places) for (const b of places) {
    if (a === b) continue;
    if (Math.hypot(a.lon - b.lon, a.lat - b.lat) < MIN_APART_DEG) continue;
    out.push([a, b]);
  }
  return out;
}

// The right answer for a pair, and how a pressed point is answered: "right" | "close" (a neighbour in the 8 game) | "other".
export function judge(from, to, pressed, points) {
  const deg = bearingDeg(ll(from), ll(to));
  const right = points === 4 ? compass4(deg) : compass8(deg);
  if (pressed === right) return { deg, right, verdict: "right" };
  if (points === 8 && angleGap(POINT_DEG[pressed], POINT_DEG[right]) === 45) return { deg, right, verdict: "close" };
  return { deg, right, verdict: "other" };
}

// The nearest place in the sector around a direction (half-width 45 degrees for 4 points, 22.5 for 8).
export function walkTarget(from, dir, places, points) {
  const half = points === 4 ? 45 : 22.5;
  let best = null, bestKm = Infinity;
  for (const p of places) {
    if (p === from || Math.hypot(p.lon - from.lon, p.lat - from.lat) < MIN_APART_DEG) continue;
    const deg = bearingDeg(ll(from), ll(p));
    if (angleGap(deg, POINT_DEG[dir]) > half) continue;
    const km = haversineKm(ll(from), ll(p));
    if (km < bestKm) { bestKm = km; best = p; }
  }
  return best ? { place: best, km: bestKm, deg: bearingDeg(ll(from), ll(best)) } : null;
}

export default {
  id: "compass",
  kind: "act",
  title: "Compass",
  icon: "emoji:🧭",
  minBand: 1,
  available(ctx) {
    const c = ctx && ctx.country;
    if (!c || !c.map) return false;
    return compassPairs(compassPlaces(c, Number(ctx.band) || 1, ctx.shows)).length > 0;
  },
  mount(el, ctx) {
    const country = ctx.country;
    const band = Number(ctx.band) || 1;
    const points = band >= 3 ? 8 : 4;
    const dirs = points === 8 ? POINTS8 : POINTS4;
    const t = (x) => (typeof ctx.t === "function" ? ctx.t(x) : (typeof x === "string" ? x : (x && x.b1) || "")) || "";
    const rand = typeof ctx.rand === "function" ? ctx.rand : Math.random;
    const imperial = ctx.units === "imperial";
    const places = compassPlaces(country, band, ctx.shows);
    const pairs = compassPairs(places);
    let stopped = false, actions = 0, doneSent = false;

    const root = gmEl("div", { class: `gm-compass gm-b${band}` });
    el.appendChild(root);

    const modes = gmEl("div", { class: "gm-modes", role: "group", "aria-label": "Game" });
    const mWhich = gmEl("button", { type: "button", class: "gm-chip", "aria-pressed": "true" }, "Which way?");
    const mGo = gmEl("button", { type: "button", class: "gm-chip", "aria-pressed": "false" }, "Go that way");
    modes.append(mWhich, mGo);
    root.appendChild(modes);

    const top = gmEl("div", { class: "gm-compass-top" });
    const rose = compassRose(band <= 2 ? 88 : 76, points);
    const prompt = gmEl("h3", { class: "gm-prompt", tabindex: "-1" });
    const readSlot = gmEl("span", { class: "gm-read-slot" });
    top.append(rose, gmEl("div", { class: "gm-compass-q" }, prompt, readSlot));
    root.appendChild(top);

    const holder = gmEl("div", { class: "gm-holder" });
    root.appendChild(holder);
    const map = createMap(holder, { kind: "country", ctx, country, layers: { ...layersForBand("country", band), regions: false, areas: false }, interactive: true, label: `Map of ${country.name || "the country"}` });

    const pad = gmEl("div", { class: `gm-dirpad gm-dirpad-${points}`, role: "group", "aria-label": "Directions" });
    const dirBtns = {};
    for (const d of dirs) {
      const b = gmEl("button", { type: "button", class: `gm-dir gm-dir-${d}`, "data-dir": d, "aria-label": COMPASS_WORDS[d] },
        gmEl("span", { class: "gm-dir-arrow", "aria-hidden": "true" }, ARROWS[d]), gmEl("span", { class: "gm-dir-word" }, band <= 2 ? COMPASS_WORDS[d] : d));
      b.addEventListener("click", () => press(d));
      dirBtns[d] = b;
      pad.appendChild(b);
    }
    root.appendChild(pad);
    const say = gmEl("p", { class: "gm-say", "aria-live": "polite" });
    const again = gmEl("button", { type: "button", class: "gm-btn", hidden: true }, "Another one");
    root.append(say, gmEl("div", { class: "gm-buttons" }, again));

    const animalId = (arr(country.parts && country.parts.animals && country.parts.animals.list).find((a) => a && a.animal) || {}).animal || null;
    const walkerPic = animalId ? `animal:${animalId}:1` : "emoji:🐸";

    let mode = "which", pair = null, answered = false, here = null;

    function setPrompt(text) {
      prompt.textContent = text;
      readSlot.textContent = "";
      let rb = null; try { rb = readButton(text); } catch { rb = null; }
      if (rb) readSlot.appendChild(rb);
      try { ctx.announce && ctx.announce(text); } catch { /* optional */ }
    }
    function clearDirs() { for (const b of Object.values(dirBtns)) { b.classList.remove("gm-glow", "gm-dim"); b.disabled = false; } }
    function extra(deg, km) {
      if (band < 4) return "";
      const r = roundKm(km, imperial);
      return ` Bearing ${Math.round(deg)}°, ${r && r.text ? r.text : Math.round(km) + " km"}.`;
    }
    function counted() { actions += 1; if (actions >= 3 && !doneSent) { doneSent = true; try { ctx.done && ctx.done(); } catch { /* hub */ } } }

    function newWhich() {
      clearDirs();
      map.removeMarker("from"); map.removeMarker("to"); map.removePath("way"); map.removeMarker("walker");
      answered = false; again.hidden = true; say.textContent = "";
      if (!pairs.length) { setPrompt("This map needs two places far enough apart."); return; }
      pair = pairs[Math.floor(rand() * pairs.length)];
      const [a, b] = pair;
      map.addMarker({ id: "from", lon: a.lon, lat: a.lat, pic: walkerPic, kind: "animal" });
      map.addMarker({ id: "to", lon: b.lon, lat: b.lat, kind: "goal" });
      map.highlight("place", b.id);
      setPrompt(`We are at ${a.name}. Which way is ${b.name}?`);
    }

    function newGo() {
      clearDirs();
      map.removeMarker("from"); map.removeMarker("to"); map.removePath("way");
      again.hidden = true; say.textContent = "";
      if (!here) here = places.find((p) => p.kind === "capital") || places[0] || null;
      if (!here) { setPrompt("This map has no places yet."); return; }
      if (!map.find("marker", "walker")) map.addMarker({ id: "walker", lon: here.lon, lat: here.lat, pic: walkerPic, kind: "animal" });
      map.highlight("place", here.id);
      setPrompt(`We are at ${here.name}. Which way shall we go?`);
    }

    function press(d) {
      if (stopped) return;
      if (mode === "which") {
        if (!pair || answered) return;
        const [a, b] = pair;
        const j = judge(a, b, d, points);
        const word = COMPASS_WORDS[j.right];
        const km = haversineKm(ll(a), ll(b));
        if (j.verdict === "right") {
          answered = true;
          dirBtns[d].classList.add("gm-glow");
          say.textContent = `Yes! ${b.name} is ${word} of ${a.name}.${extra(j.deg, km)}`;
          map.addPath("way", [ll(a), ll(b)], { dashed: true });
          map.moveMarker("from", ll(b), { ms: 900, hop: true });
          for (const x of Object.keys(dirBtns)) if (x !== d) dirBtns[x].disabled = true;
          again.hidden = false;
          counted();
        } else {
          // No "wrong": that arrow dims quietly and the right one glows.
          dirBtns[d].classList.add("gm-dim");
          dirBtns[j.right].classList.add("gm-glow");
          say.textContent = j.verdict === "close" ? `Close! It is ${word}.` : `It is ${word}. Here it is.`;
        }
        if (band <= 2) { let rb = null; try { rb = readButton(say.textContent); } catch { rb = null; } if (rb) say.appendChild(rb); }
        return;
      }
      // Go that way.
      if (!here) return;
      const w = walkTarget(here, d, places, points);
      clearDirs();
      if (!w) {
        dirBtns[d].classList.add("gm-dim");
        say.textContent = `There is no place to the ${COMPASS_WORDS[d]} on this map. Try another way.`;
        return;
      }
      dirBtns[d].classList.add("gm-glow");
      const from = here;
      here = w.place;
      map.addPath("way", [ll(from), ll(here)], { dashed: true });
      map.moveMarker("walker", ll(here), { ms: 900, hop: true });
      map.highlight("place", here.id);
      const line = t(here.text);
      say.textContent = `We went ${COMPASS_WORDS[d]} to ${here.name}.${extra(w.deg, w.km)}${line ? " " + line : ""}`;
      if (band <= 2) { let rb = null; try { rb = readButton(say.textContent); } catch { rb = null; } if (rb) say.appendChild(rb); }
      setPrompt(`We are at ${here.name}. Which way shall we go?`);
      counted();
    }

    function setMode(m) {
      mode = m;
      mWhich.setAttribute("aria-pressed", String(m === "which"));
      mGo.setAttribute("aria-pressed", String(m === "go"));
      if (m === "which") newWhich(); else newGo();
    }
    mWhich.addEventListener("click", () => setMode("which"));
    mGo.addEventListener("click", () => setMode("go"));
    again.addEventListener("click", () => newWhich());
    // A tap on a place in "Go that way" just names it; the arrows do the walking.
    const offTap = map.onTap((hit) => { if (mode === "go" && hit.place) say.textContent = `That is ${hit.place.name}.`; });

    setMode("which");

    return () => { stopped = true; offTap(); map.destroy(); root.remove(); };
  },
};
