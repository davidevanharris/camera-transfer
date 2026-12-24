// Geography Animals: the animal-habitat matcher (spec 3.8). The habitats of map.habitats across the top, each with its
// name and the app's landscape picture, and the animals of parts.animals.list below as sprites. Tap an animal, then a
// habitat (or drag the animal onto it). The right home: the animal goes in and does its special pose (sprite cell 4),
// with its band line. Another home: the animal peeks in, comes back, and its real home glows with "The <animal> lives
// in the <habitat>." Nothing is ever marked wrong and nothing is counted. Each animal has a button that opens its
// existing card (data-learn, which app.js already handles). On the map above (when the map engine is there) a marker
// shows where the habitat is. When every animal is home, the reward stage does a group cheer.
import { animalById, landscapeById, landImage, CELL } from "../../animals.js";
import { el, tOf, bandOf, stillOf, sayTo, readSlot, spriteEl, setCell, animalName, makeStage } from "../reward.js";

/** The pairs the matcher can use: entries whose animal the app can draw and whose habitat is in map.habitats. */
export function habitatPairs(country) {
  const habitats = country && country.map && Array.isArray(country.map.habitats) ? country.map.habitats.filter((x) => x && x.id && x.name) : [];
  const ids = new Set(habitats.map((x) => x.id));
  const list = country && country.parts && country.parts.animals && Array.isArray(country.parts.animals.list) ? country.parts.animals.list : [];
  const seen = new Set();
  const pairs = list.filter((e) => e && e.animal && animalById(e.animal) && ids.has(e.habitat) && !seen.has(e.animal) && seen.add(e.animal));
  // Only habitats somebody lives in, plus the others (a home nobody uses is still a fair place to peek into).
  return { habitats, pairs };
}

/** "The Panamanian golden frog lives in the cloud forest." (words from the data; nothing about the place in code) */
export function homeLine(animalId, habitat) {
  const name = animalName(animalId) || "animal";
  const where = String((habitat && habitat.name) || "").trim();
  const lower = where && /^[A-Z][a-z]/.test(where) && !/\s[A-Z]/.test(where) ? where[0].toLowerCase() + where.slice(1) : where;
  return `The ${name} lives in the ${lower}.`;
}

export default {
  id: "habitat",
  kind: "act",
  title: "Animal homes",
  icon: "emoji:🏡",
  minBand: 1,
  available(ctx) { const { habitats, pairs } = habitatPairs(ctx && ctx.country); return habitats.length > 0 && pairs.length > 0; },
  mount(host, ctx) {
    const country = (ctx && ctx.country) || null, band = bandOf(ctx), still = () => stillOf(ctx);
    const { habitats, pairs } = habitatPairs(country);
    const animalsPart = country && country.parts && country.parts.animals;
    const partTitle = (animalsPart && animalsPart.title) || "Animals";
    let dead = false, timers = [], map = null, stage = null, chosen = null, doneCalled = false, drag = null, onMove = null, onUp = null, justDragged = false;
    const home = new Set();
    const later = (fn, ms) => { const t = setTimeout(() => { if (!dead) fn(); }, ms); timers.push(t); };
    const back = () => { if (ctx && typeof ctx.back === "function") ctx.back(); };

    const root = el("section", { class: "gp-habitat", dataset: { gpHabitat: "1" } });
    host.appendChild(root);
    const say = (t) => sayTo(ctx, root, t);
    // The hub draws "Back to <part>" and the title "Animal homes" above this; the end offers the way back too.
    if (!pairs.length) { root.appendChild(el("p", { class: "gp-note", text: "There are no animals to match here yet." })); return unmount; }
    const help = band <= 1 ? "Tap an animal. Then tap its home." : "Tap an animal, then tap the home where it lives. You can also drag it.";
    root.appendChild(el("p", { class: "gp-intro", text: help }));
    const mapBox = el("div", { class: "gp-habitat-map" });
    const homesRow = el("div", { class: "gp-homes", role: "group", "aria-label": "Homes" });
    const line = el("p", { class: "gp-line", "aria-live": "polite" });
    const animalsRow = el("div", { class: "gp-animals", role: "group", "aria-label": "Animals" });
    const stageHost = el("div", { class: "gp-stage-host" });
    const end = el("div", { class: "gp-end", hidden: true });
    root.append(mapBox, homesRow, line, animalsRow, end, stageHost);

    // ---------- homes ----------
    const homeEls = new Map();
    habitats.forEach((hb, k) => {
      const land = hb.landscape ? landscapeById(hb.landscape) : null;
      const words = tOf(ctx, hb.text);
      const btn = el("button", { type: "button", class: "gp-home", dataset: { id: hb.id, pattern: String(k % 4) }, "aria-label": `${hb.name}${words ? ". " + words : ""}` },
        el("span", { class: "gp-home-pic", "aria-hidden": "true", style: land ? `background-image:url(${landImage(land)})` : "" }),
        el("span", { class: "gp-home-name", text: hb.name }),
        band >= 2 && words ? el("span", { class: "gp-home-text", text: words }) : null);
      const residents = el("div", { class: "gp-residents", "aria-label": `Living in ${hb.name}` });
      const wrap = el("div", { class: "gp-home-wrap" }, btn, residents);
      btn.addEventListener("click", () => tapHome(hb));
      homesRow.appendChild(wrap);
      homeEls.set(hb.id, { btn, residents, wrap });
    });

    // ---------- animals ----------
    const animalEls = new Map();
    for (const e of pairs) {
      const name = animalName(e.animal);
      const sprite = spriteEl(e.animal, CELL.rest);
      const pick = el("button", { type: "button", class: "gp-animal", dataset: { id: e.animal }, "aria-pressed": "false", "aria-label": `${name}: choose, then tap its home` }, sprite, el("span", { class: "gp-animal-name", text: name }));
      const learn = el("button", { type: "button", class: "gp-learn", dataset: { learn: e.animal }, "aria-haspopup": "dialog", "aria-label": `About the ${name}`, text: name });
      const tile = el("div", { class: "gp-animal-tile", dataset: { id: e.animal } }, pick, learn);
      // On a touch screen the finger is captured by the animal, so a drag ends with a click on it too: skip that one,
      // or it would un-choose the animal and put out the glow on its real home.
      pick.addEventListener("click", () => { if (justDragged) { justDragged = false; return; } choose(e.animal); });
      pick.addEventListener("pointerdown", (ev) => { if (ev.button === 0) drag = { id: e.animal, x: ev.clientX, y: ev.clientY, moved: false }; });
      animalsRow.appendChild(tile);
      animalEls.set(e.animal, { pick, sprite, tile, learn, entry: e });
    }
    onMove = (ev) => { if (drag && Math.hypot(ev.clientX - drag.x, ev.clientY - drag.y) > 12) { drag.moved = true; root.classList.add("is-dragging"); } };
    onUp = (ev) => {
      const d = drag; drag = null; root.classList.remove("is-dragging");
      if (!d || !d.moved) return;
      justDragged = true; later(() => { justDragged = false; }, 400);
      const under = document.elementFromPoint(ev.clientX, ev.clientY);
      const hbBtn = under && under.closest ? under.closest(".gp-home") : null;
      if (hbBtn && root.contains(hbBtn)) { chosen = d.id; const hb = habitats.find((x) => x.id === hbBtn.dataset.id); if (hb) tapHome(hb); }
    };
    document.addEventListener("pointermove", onMove);
    document.addEventListener("pointerup", onUp);

    // ---------- the map (optional) ----------
    const mapP = ctx && typeof ctx.use === "function" ? Promise.resolve(ctx.use("map")).catch(() => null) : Promise.resolve(null);
    mapP.then((mod) => {
      if (dead || !mod || typeof mod.createMap !== "function" || !country) return;
      try { map = mod.createMap(mapBox, { kind: "country", ctx, country, interactive: false, label: "Where the homes are" }); } catch (e) { map = null; }
    });
    function markHome(hb) {
      if (!map || !hb || !Array.isArray(hb.at)) return;
      try { map.removeMarker("habitat"); map.addMarker({ id: "habitat", lon: hb.at[0], lat: hb.at[1], label: hb.name, kind: "habitat" }); } catch (e) { /* the map's business */ }
    }

    function choose(id) {
      if (home.has(id)) { say(`The ${animalName(id)} is already home.`); return; }
      chosen = chosen === id ? null : id;
      for (const [k, a] of animalEls) a.pick.setAttribute("aria-pressed", String(k === chosen));
      for (const h of homeEls.values()) h.btn.classList.remove("gp-glow");
      if (chosen) say(`${animalName(chosen)}. Now tap its home.`);
    }

    function tapHome(hb) {
      markHome(hb);
      if (!chosen) { line.textContent = hb.name + (tOf(ctx, hb.text) ? ": " + tOf(ctx, hb.text) : ""); if (band <= 2 && tOf(ctx, hb.text)) line.appendChild(readSlot(line.textContent)); return; }
      const id = chosen, a = animalEls.get(id); if (!a) return;
      const right = homeEls.get(a.entry.habitat), realHb = habitats.find((x) => x.id === a.entry.habitat);
      if (hb.id === a.entry.habitat) { goHome(id); return; }
      // Another home: a peek, a return, and the real home glows. Nothing is marked.
      const there = homeEls.get(hb.id);
      if (!still()) { a.tile.classList.remove("gp-peek"); void a.tile.offsetWidth; a.tile.classList.add("gp-peek"); later(() => a.tile.classList.remove("gp-peek"), 900); }
      if (there) { there.btn.classList.add("gp-peeked"); later(() => there.btn.classList.remove("gp-peeked"), 900); }
      for (const h of homeEls.values()) h.btn.classList.remove("gp-glow");
      if (right) right.btn.classList.add("gp-glow");
      markHome(realHb);
      const words = homeLine(id, realHb);
      line.textContent = words;
      if (band <= 2) line.appendChild(readSlot(words));
      say(words);
    }

    function goHome(id) {
      const a = animalEls.get(id), h = homeEls.get(a.entry.habitat);
      home.add(id); chosen = null;
      for (const x of homeEls.values()) x.btn.classList.remove("gp-glow");
      a.pick.setAttribute("aria-pressed", "false"); a.pick.setAttribute("aria-disabled", "true");
      a.tile.classList.add("is-home"); a.tile.dataset.home = a.entry.habitat;
      h.residents.appendChild(a.tile);   // the animal walks in
      setCell(a.sprite, id, CELL.special);
      if (!still()) { a.tile.classList.add("gp-arrive"); later(() => a.tile.classList.remove("gp-arrive"), 700); }
      const words = tOf(ctx, a.entry.text) || homeLine(id, habitats.find((x) => x.id === a.entry.habitat));
      line.textContent = words;
      if (band <= 2) line.appendChild(readSlot(words));
      say(`${animalName(id)} is home. ${words}`);
      if (home.size === pairs.length) later(allHome, still() ? 50 : 900);
    }

    function allHome() {
      const words = "Every animal is home.";
      end.hidden = false; end.textContent = "";
      end.append(el("p", { class: "gp-end-line", text: words }), el("button", { type: "button", class: "gp-btn", text: "Play again", onclick: again }), el("button", { type: "button", class: "gp-btn gp-go", text: `Back to ${partTitle}`, onclick: back }));
      if (!stage) stage = makeStage(stageHost, ctx, pairs.map((p) => p.animal).slice(0, 3));
      stage.cheer(3);   // "together"
      say(words);
      if (!doneCalled && ctx && typeof ctx.done === "function") { doneCalled = true; try { ctx.done(); } catch (e) { /* the hub's business */ } }
    }

    function again() {
      home.clear(); chosen = null; end.hidden = true; line.textContent = "";
      for (const [id, a] of animalEls) { a.tile.classList.remove("is-home"); delete a.tile.dataset.home; a.pick.removeAttribute("aria-disabled"); a.pick.setAttribute("aria-pressed", "false"); setCell(a.sprite, id, CELL.rest); animalsRow.appendChild(a.tile); }
      if (stage) stage.rest();
    }

    if (typeof window !== "undefined") window.__wfGeoHabitat = () => ({ home: [...home], chosen, all: pairs.map((p) => p.animal), glow: [...homeEls].filter(([, h]) => h.btn.classList.contains("gp-glow")).map(([k]) => k), map: !!map, still: still() });

    function unmount() {
      if (dead) return; dead = true;
      timers.forEach(clearTimeout); timers = [];
      if (onMove) document.removeEventListener("pointermove", onMove);
      if (onUp) document.removeEventListener("pointerup", onUp);
      if (map) { try { map.destroy(); } catch (e) { /* gone */ } map = null; }
      if (stage) { stage.destroy(); stage = null; }
      if (root.parentNode) root.parentNode.removeChild(root);
    }
    return unmount;
  },
};
