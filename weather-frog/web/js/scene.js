// The landscape scene: the day's picture, its animals and the four hidden spots.
// The animals are run by the animation engine in critters.js (puppets with skeletons, physics and a small brain each),
// drawn on one canvas. This file owns the page around them: the picture, real buttons over each animal (for taps,
// keyboards and screen readers), the name tags and the hidden spots.
// The engine's clock runs at the "Animal movement speed" setting. "Keep the scene still" and Reduce Motion stop it.
// Tests drive time with window.__wfClock: set __wfClock.auto = false (or start with window.__wfManualClock), then step(seconds).
import { applyArtStyle, boilArtStyle, artStyle } from "./artstyles.js";
import { S } from "./state.js";
import { World, whenPicturesChange } from "./critters.js";
import { solid3d, whenModelsChange } from "./scene3d.js";
import { RIGS } from "./data/rigs.js";
import { PHOTOS } from "./data/photos.js";
import { PHOTO_RIGS } from "./data/photorigs.js";
import { restCell, cellPos, ACCESSORY, RESTING_WORDS, landImage, todayNumber } from "./animals.js";
import { esc, store } from "./util.js";
import { doingCaption, doingTagHtml, noteDoing } from "./doing-captions.js";
import { wireFollow, followInfo } from "./follow-finger.js";
import { groundInfo } from "./puddles-snow-caps.js";   // rain puddles and snow caps: what tests read
import { isLastSpot, celebrationTrick, celebrationLine } from "./four-spot-celebration.js";
import { seekTap, seekVeil, seekState, seekEnd } from "./hideseek.js";   // hide and seek, once all four spots are found
import { noteSpot } from "./album.js";   // the album keeps every secret spot found, across days
import { thunderShow, thunderInfo } from "./thunder-flinch.js";
import { voiceWire, voiceScene, voiceTap, voiceAsk, voiceState } from "./voice.js";   // animal voices: the engine says who calls; the recording is played here, outside it
import { stageReport } from "./stage-tricks.js";   // quiz rewards in Language Animals: what tests read

// What the animals do when they reach each hidden spot (index 0 to 3). At night the last one is a nap.
export const SPOT_ACTIONS = ["special", "eat", "hop", "rest"];
// Each secret spot also puts on a little show that fits the place, worked out from what the place is.
export function spotTrick(name) {
  const n = String(name).toLowerCase();
  if (/stream|creek|river|lagoon|pond|water|shore|beach/.test(n)) return "splash";
  if (/tree|palm|bamboo|branch|conifer|reeds|pine|banana|trunk|coffee|cecropia/.test(n)) return "shake";
  if (/bush|shrub|fern|flower|grass|leaves|heliconia|tussock/.test(n)) return "peek";
  return "twirl";
}
export const TRICK_LINES = { splash: "Splash! The animals play in the water.", shake: "Rustle! Leaves flutter down from above.",
  peek: "Peekaboo! The animals hide, then pop up.", twirl: "Ta-da! The animals spin right round." };

// The animals are the point of the scene, so only the "Keep the scene still" switch stops them. The device's Reduce
// Motion setting still calms the decorative effects (falling rain, drifting clouds, sparkles) through the style sheet.
// A device set to reduce motion makes the animals gentle: they still walk over, with no spins, jumps or showers.
const reduced = () => !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
const still = () => S.calm || S.speed <= 0;
const gentle = () => reduced();
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

// Where the drawings are: "sprites/" on the web; the iPhone app keeps them beside the page.
const SPRITES = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/";
let sc = null; // the scene now showing
const badLands = new Set(); // lifelike landscape pictures that could not be loaded: those places show the drawn landscape
const clock = { auto: !(typeof window !== "undefined" && window.__wfManualClock), t: 0 }; // tests can start with the clock stopped

// ---------------- Steady random numbers (same arithmetic as the iPhone) ----------------
function genFirst(state) {
  const a = (state + 0x6D2B79F5) >>> 0;
  let t = Math.imul(a ^ (a >>> 15), a | 1);
  t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}
function fnv(id) { let h = 2166136261; for (const ch of String(id)) h = Math.imul(h ^ ch.codePointAt(0), 16777619) >>> 0; return h; }
export const unit = (id, salt) => genFirst((fnv(id) ^ Math.imul(salt, 7919)) >>> 0);

// ---------------- Who is where ----------------
// Same kind moves together, except "Wildcard" (each is a different species and moves alone).
const groupKey = (s) => (s.kind === "Wildcard" || !s.kind ? "id:" + s.id : "kind:" + s.kind);
// Body size next to the others of its kind: a red panda is far smaller than a giant panda.
const SPECIES_SIZE = { "panda-red": 0.72, "panda-chinese-red": 0.72 };
const isBat = (s) => !!(RIGS[s.id] && RIGS[s.id].plan === "bat");
// Each group that walks the ground gets its own stretch of it, so two kinds of animal never stand in each other.
// Bats fly over everyone; when the picture has a roost for them, the ground animals keep clear of it.
export function makeMembers(list, landId) {
  const groups = [];
  for (const s of list) { const g = groups.find((x) => groupKey(x[0]) === groupKey(s)); if (g) g.push(s); else groups.push([s]); }
  const depths = groups.length <= 1 ? [1] : groups.length === 2 ? [1, 0.5] : [1, 0.62, 0.3];
  const walkers = groups.filter((g) => !isBat(g[0])), roost = groups.length > walkers.length ? ROOSTS[landId] : null;
  const out = [];
  groups.forEach((group, g) => {
    const d = depths[Math.min(g, depths.length - 1)], shrink = group.length === 1 ? 1 : group.length === 2 ? 0.85 : 0.75;
    const size = (70 + 80 * d) * shrink, share = size / 430, spacing = share * 1.1, m = share * 0.62 + 0.02,   /* room for a head that reaches forward: nobody is cut off by the edge */ span = spacing * (group.length - 1);
    let low = m, high = Math.max(low, 1 - m - span), home = low + (high - low) * (g + 0.5) / groups.length;
    const w = walkers.indexOf(group);
    if (w >= 0 && (walkers.length > 1 || roost)) {
      let a = w / walkers.length, b = (w + 1) / walkers.length;
      if (roost && walkers.length === 1) { if (roost[0] > 0.5) b = roost[0] - 0.1; else a = roost[0] + 0.1; }
      low = Math.max(low, a + share * 0.5); high = Math.min(high, b - share * 0.5 - span);
      if (high < low) low = high = clamp((low + high) / 2, m, Math.max(m, 1 - m - span));
      home = (low + high) / 2;
    }
    const leader = group[0];
    group.forEach((s, i) => out.push({ s, id: s.id, kind: s.kind, move: s.move, leaderId: leader.id, leaderMove: leader.move, index: i, groupSize: group.length,
      home, low, high, spacing, d, size: size * (SPECIES_SIZE[s.id] || 1) }));
  });
  return out;
}

export function advance(dt) { if (sc && dt > 0) { sc.t += dt; sc.world.step(dt); } }

// Follow my finger: a sideways drag along the ground and the animals trail after it (follow-finger.js). Not a secret spot.
wireFollow({ now: () => sc, still: () => still(), redraw: () => draw(true), say: (text) => toast(text) });

// ---------------- Hidden spots ----------------
const SPOT_KEY = "wf-spots";
function loadFound(key) { const v = store.get(SPOT_KEY, null); return new Set(v && v.key === key && Array.isArray(v.found) ? v.found.filter((n) => n >= 0 && n < 4) : []); }
// n is the spot (0 to 3). With a finger or mouse the animals come to the very place that was touched (clientX);
// from the keyboard they go to the middle of the spot.
export function sendTo(n, clientX) {
  if (!sc || !sc.land.spots[n]) return;
  const spot = sc.land.spots[n], firstTime = !sc.found.has(n);
  if (firstTime) { sc.found.add(n); store.set(SPOT_KEY, { key: sc.key, found: [...sc.found] }); sparkle(n); }
  noteSpot(sc.land.id, n);   // album.js: kept on this device for the secret spot map (it writes only when the spot is new)
  // Hide and seek (hideseek.js): one more tap on the spot the animals are at starts it; taps then look for them.
  if (seekTap(sc, n, firstTime, still() || gentle(), (line) => { toast(line); renderSpotsLine(null, line); draw(true); })) return;
  // Every group goes to the spot (each leader keeps its group inside the scene); followers trail and stop to its right.
  // With the scene still, they are simply there at once and the spot still counts.
  const then = n === 3 && sc.mood === "clearNight" ? "sleep" : SPOT_ACTIONS[n];
  sc.cmd = { spot: n, x: spot.x, at: sc.t, instant: still() };
  const box = clientX != null && sc.canvas ? sc.canvas.getBoundingClientRect() : null;
  const px = box ? clamp(clientX - box.left, 0, sc.layout.W) : spot.x * sc.layout.W;
  sc.cmd.x = px / sc.layout.W;
  const quiet = still() || gentle(), all = isLastSpot(firstTime, sc.found), trick = celebrationTrick(all, quiet, then, quiet ? null : spotTrick(spot.name));   // the fourth spot found today: a party
  sc.world.sendAll(px, gentle() && then === "hop" ? "rest" : then, still(), trick);   // gentle: they walk over and do not jump
  if (still()) sc.world.settle();
  // The words always say what really happens: a show, a nap, or (when the scene is still or gentle) just where they went.
  const line = then === "sleep" ? "Shh. The animals settle down for a nap." : trick ? TRICK_LINES[trick] : `The animals are by ${String(spot.name).replace(/^(a|an) /i, "the ")}.`;
  const said = celebrationLine(all, trick, line);
  toast(said);
  renderSpotsLine(firstTime ? spot.name : null, said);
  draw(true);
}
// A short caption over the picture that says what the spot does. Screen readers get it from the live line instead.
function toast(text) {
  const land = document.getElementById("land"); if (!land) return;
  let el = document.getElementById("spotToast");
  if (!el) {
    el = document.createElement("div"); el.id = "spotToast"; el.setAttribute("aria-hidden", "true");
    el.style.cssText = "position:absolute;left:50%;top:10px;transform:translateX(-50%);max-width:92%;padding:6px 12px;border-radius:999px;background:rgba(10,20,14,.7);color:#fff;font:600 .8125rem/1.25 system-ui,sans-serif;text-align:center;pointer-events:none;z-index:9;transition:opacity .35s;opacity:0";
    land.appendChild(el);
  }
  // In the app the top of the picture lies behind the words above it, and the name key sits just under them:
  // the caption takes the key's place for a moment, so nothing is drawn over anything else.
  const key = sc && sc.args.tagsAbove ? document.getElementById("tags") : null;
  if (key) { el.style.top = (4 + (sc.args.topPad || 0)) + "px"; key.style.transition = "opacity .35s"; key.style.opacity = "0"; }
  el.textContent = text; el.style.opacity = "1";
  clearTimeout(toast.timer); toast.timer = setTimeout(() => { el.style.opacity = "0"; const k = document.getElementById("tags"); if (k) k.style.opacity = ""; }, 3000);
}
function renderSpotsLine(found, show) {
  const el = document.getElementById("spotsLine");
  if (!el || !sc) return;
  el.textContent = `Secret spots found: ${sc.found.size} of 4`;
  // The count stays put; what the spot does is said in the pill over the picture (and read out below).
  const live = document.getElementById("spotsLive");
  if (live && found) { live.textContent = ""; setTimeout(() => { live.textContent = `You found a secret spot: ${found}. ${show || ""} Secret spots found: ${sc.found.size} of 4.`; }, 30); }
  else if (live && show) { live.textContent = ""; setTimeout(() => { live.textContent = show; }, 30); }
}
function sparkle(n) {
  const box = document.getElementById("spots"), b = box && box.querySelector(`[data-spot="${n}"]`);
  if (!b) return;
  const sp = document.createElement("span");
  sp.className = "sparkle"; sp.setAttribute("aria-hidden", "true");
  sp.innerHTML = '<svg viewBox="0 0 40 40"><path d="M20 2 L24 16 L38 20 L24 24 L20 38 L16 24 L2 20 L16 16Z" fill="#fff6b0" stroke="#7a5a00" stroke-width="1.5"/><circle cx="33" cy="8" r="3" fill="#fff6b0"/><circle cx="7" cy="31" r="2.4" fill="#fff6b0"/></svg>';
  b.appendChild(sp);
  setTimeout(() => sp.remove(), 1800);
}
const spotLabel = (name) => "Secret spot: " + String(name).replace(/^(a|an) /i, "the ");

// ---------------- Layout and drawing ----------------
// The picture is as wide as the scene and sits on its bottom. Animals stand on its ground, nearer ones lower and bigger.
// Drawing size: the member's size (as on a 430-wide scene) scaled to this scene's width, a little bigger on wide screens.
// Past a tablet's width the animals stop growing, or a bat ends up as tall as the tree it hangs in.
const sizeOf = (m) => (m.size * Math.min(sc.layout.W, 760)) / 430;
// Where bats sleep in each landscape picture: a branch or big leaf, as a share of the picture's width and height.
const ROOSTS = { thai: [0.73, 0.57], eucalypt: [0.165, 0.615], caribbean: [0.125, 0.555], wettropics: [0.228, 0.6] };
function roostNow() { const r = ROOSTS[sc.land.id], L = sc.layout; return r ? { x: r[0] * L.W, y: L.picTop + r[1] * L.picH } : null; }
// One short name on a tag: "Painted bat (painted woolly bat)" shows as "Painted bat". The full name stays on the animal's card.
const shortName = (name) => String(name).replace(/\s*\([^)]*\)\s*/g, " ").trim();
function groundAt(d) { const L = sc.layout; return L.yFar + (L.yNear - L.yFar) * Math.pow(d, 1.2); }
// A name tag always goes under its animal's feet, never over its body, so the nearest ground line leaves room for one
// (TAG_ROOM) above the floor: the lowest place a tag may reach. `fromTop` puts the picture at the top of the scene
// with spare room under it (the iPhone app); `bottomPad` is how much of the bottom edge is covered by something else.
const TAG_ROOM = 54;
export function layoutFor(W, H, wide, { fromTop = false, bottomPad = null } = {}) {
  const scale = clamp(W / 430, 0.68, 1.5), picH = W / 1.5, picTop = fromTop ? 0 : H - picH;
  const floor = H - (bottomPad != null ? bottomPad : wide ? 6 : 30);
  const yFar = picTop + picH * 0.74;   // the far edge of the grass in the pictures: nobody stands in the treetops
  const yNear = Math.max(yFar + 30, Math.min(picTop + picH * 0.9, floor - TAG_ROOM));
  return { W, H, scale, picH, picTop, yFar, yNear, wide, floor };
}

// Builds the scene for a day. Keeps the animals where they are when only the weather, size or hour changes.
export function setScene(args) {
  const { day, land, list, mood, night: isNight, W, H, wide, fromTop, bottomPad } = args;
  if (!(W > 0) || !(H > 0)) return sc;   // a view that has no size yet: wait for the resize that gives it one
  const key = `${day}:${land.id}`, set = artStyle(S.art).set || "";   // a photo art set has its own pictures, so its own cast
  const prev = sc;
  let fresh = false;
  try {
  if (!sc || sc.key !== key || sc.set !== set || sc.list.map((x) => x.id).join() !== list.map((x) => x.id).join()) {
    // Scene time starts at 0 for each day's scene; the loop is a function of that time.
    sc = { key, day, land, list, members: makeMembers(list, land.id), start: clock.t, t: 0, cmd: null, mood, found: loadFound(key), layout: null, els: [],
      set,
      world: new World({ seed: day, base: SPRITES, rigs: RIGS, photos: set === "photo" ? new Set(PHOTOS.animals) : null, lifeRigs: set === "photo" ? { ...PHOTO_RIGS } : null,
        solid: set === "photo" ? solid3d : null }) };   // Lifelike only: animals with a 3D model are drawn from it where the device can
    fresh = true;
  }
  sc.args = args; sc.mood = mood; sc.night = !!isNight;
  sc.layout = layoutFor(W, H, wide, { fromTop, bottomPad });
  sc.world.setMood(mood);
  sc.world.hush = () => still() || gentle();   // thunder: no brightening and no ducking then, only words
  sc.world.quiet = gentle();   // reduced motion: puddles do not splash and a snow cap melts instead of flying off
  voiceScene(sc.world, { off: () => S.sounds === false, rate: S.speed });   // animal voices (voice.js): the "Animal sounds" switch, and the mouth keeps time with the sound at any speed
  sc.world.setCast(sc.members, { W: sc.layout.W, ground: groundAt, sizeOf, roost: roostNow() });
  if (fresh || still()) sc.world.settle();
  build();
  draw(true);
  return sc;
  } catch (err) {
    // A new scene that could not be built must not leave a half-built page behind: the last good scene comes back
    // (or, with none, an empty stage with no buttons over nothing). The caller still hears of the error.
    if (fresh) {
      sc = prev;
      try { if (sc) { build(); draw(true); } else clearStage(); } catch (again) { sc = null; clearStage(); }
    }
    throw err;
  }
}
function clearStage() {
  for (const id of ["spots", "animals", "tags"]) { const el = document.getElementById(id); if (el) el.innerHTML = ""; }
}

function build() {
  const L = sc.layout, land = sc.land;
  const pic = document.getElementById("landPic");
  if (pic) {
    const src = sc.set === "photo" && PHOTOS.lands.includes(land.id) && !badLands.has(land.id) ? `${SPRITES}photo-land-${land.id}.webp` : landImage(land);
    if (!pic.dataset.wired) {
      pic.dataset.wired = "1";
      pic.addEventListener("load", () => { pic.hidden = false; document.getElementById("land").classList.add("haspic"); });
      // One failed load must not leave the day without its landscape: try once more, then give up.
      pic.addEventListener("error", () => {
        const src = pic.getAttribute("src") || "";
        if (src && !/[?&]again=1/.test(src)) { setTimeout(() => { if (pic.getAttribute("src") === src) pic.setAttribute("src", src + (src.includes("?") ? "&" : "?") + "again=1"); }, 1000); return; }
        // A lifelike landscape that still cannot be loaded gives way to the drawn landscape of the same place.
        const m = /photo-land-([^.?]+)\.webp/.exec(src);
        if (sc && m) { badLands.add(m[1]); if (sc.land.id === m[1]) pic.setAttribute("src", landImage(sc.land)); return; }
        pic.hidden = true; document.getElementById("land").classList.remove("haspic");
      });
    }
    if ((pic.getAttribute("src") || "").replace(/[?&]again=1$/, "") !== src) { document.getElementById("land").classList.remove("haspic"); pic.hidden = false; pic.setAttribute("src", src); }
    pic.style.cssText = `top:${L.picTop.toFixed(1)}px;height:${L.picH.toFixed(1)}px`;
    applyArtStyle(S.art, { night: sc.night }); // after the picture is placed: the paper lies exactly over it
    pic.classList.toggle("night", sc.night);
  }
  document.getElementById("landTitle").textContent = `Today's animals come from ${land.title}`;
  // Hidden spots: real buttons a quarter of the scene wide, from the top of the plants to the ground.
  const top = L.picTop + L.picH * 0.3, bottom = Math.min(L.H - (L.wide ? 0 : 24), L.picTop + L.picH);
  document.getElementById("spots").innerHTML = land.spots.map((s, n) => {
    const w = L.W / 4, left = clamp(s.x * L.W - w / 2, 0, L.W - w);
    return `<button type="button" class="spot" data-spot="${n}" style="left:${left.toFixed(1)}px;top:${top.toFixed(1)}px;width:${w.toFixed(1)}px;height:${Math.max(44, bottom - top).toFixed(1)}px"><span class="spotname">${esc(spotLabel(s.name))}</span></button>`;
  }).join("");
  const words = RESTING_WORDS[restCell(sc.mood)];
  // The canvas has as many pixels as the screen, up to 3 for each point. A very large scene (a whole tall phone
  // screen at 3, a big tablet) is held to about three million pixels, never below 2 for each point: fewer pixels to
  // clear and send to the screen every frame, with no blur the eye can find.
  let dpr = Math.min(3, window.devicePixelRatio || 1);
  if (dpr > 2 && L.W * L.H * dpr * dpr > 3.2e6) dpr = Math.max(2, Math.sqrt(3.2e6 / (L.W * L.H)));
  document.getElementById("animals").innerHTML = `<canvas id="critterCanvas" aria-hidden="true" width="${Math.round(L.W * dpr)}" height="${Math.round(L.H * dpr)}" style="width:${L.W}px;height:${L.H}px"></canvas>` +
    sc.members.map((a) => {
      const w = sc.set === "photo" && PHOTOS.animals.includes(a.id) ? RESTING_WORDS[0] : words;   // a lifelike animal wears no hat
      return `<button type="button" class="critter" data-id="${a.id}" data-kind="${esc(a.kind)}" data-wx="${sc.mood}" aria-haspopup="dialog" aria-label="${esc(a.s.common)}, ${esc(w)}. Learn more"></button>`;
    }).join("");
  sc.canvas = document.getElementById("critterCanvas"); sc.dpr = dpr; sc.ctx = null;
  if (sc.mood === "foggy") sc.canvas.style.opacity = "0.86";   // in fog the animals are a little faint, as one picture
  // At night the animals dim a little with the landscape, so they do not look pasted on.
  applyArtStyle(S.art, { night: sc.night });
  // In the app the name tags are a key that stays put under the caption: a tiny picture of each animal beside its
  // names, in the order the animals stand at the start. Tags that follow the animals about were too restless there.
  const legend = !!sc.args.tagsAbove, n = sc.members.length || 1, base = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/";
  const keyW = legend ? Math.floor((L.W - 12 - 6 * (n - 1)) / n) : 0;
  document.getElementById("tags").classList.toggle("key", legend);
  sc.keyOrder = null;
  document.getElementById("tags").innerHTML = sc.members.map((a) =>
    `<div class="tag" data-card="${a.id}"${legend ? ` style="max-width:${keyW}px"` : ""}>${legend && n > 1 ? `<span class="tagpic" style="background-image:url(${base}${a.id}.webp);background-position:${cellPos(restCell(sc.mood))}"></span><span class="tagwords">` : ""}<b>${esc(shortName(a.s.common))}</b><i>${esc(a.s.latin)}</i>${doingTagHtml()}${legend && n > 1 ? "</span>" : ""}</div>`).join("");
  sc.els = sc.members.map((a) => {
    const el = document.querySelector(`#animals .critter[data-id="${a.id}"]`);
    // A touch makes the animal jump and look; the click that follows opens its card.
    el.addEventListener("pointerdown", () => { if (!still()) sc.world.poke(a.id, !gentle()); voiceTap(sc.world, a.id, { still: still(), gentle: gentle() }); });   // gentle: only the tapped one reacts, no wave
    return { el, tag: document.querySelector(`#tags .tag[data-card="${a.id}"]`), last: {} };
  });
  const narrow = L.W < 300;
  document.getElementById("tags").classList.toggle("off", narrow);
  sc.tagSizes = narrow ? null : sc.els.map((e) => [e.tag.offsetWidth, e.tag.offsetHeight]);
  renderSpotsLine(null);
}

// Draws the animals and moves each animal's button to where it is now.
export function draw(force) {
  if (!sc || !sc.layout || !sc.els.length || !sc.canvas) return;
  if (still() || gentle()) seekEnd(sc.world);   // hide and seek: with the scene kept still nobody stays out of sight
  // (A canvas that cannot give a drawing context, as when the device is out of memory, still has its buttons and tags placed.)
  const L = sc.layout, ctx = sc.ctx || (sc.ctx = sc.canvas.getContext("2d")), info = sc.world.info();
  if (ctx) {
    ctx.setTransform(sc.dpr, 0, 0, sc.dpr, 0, 0);
    ctx.clearRect(0, 0, L.W, L.H);
    ctx.globalAlpha = 1;   // fog thins the whole canvas (its opacity, set in build), never each part: parts drawn faint one by one show darker patches where they overlap at the joints
    sc.world.draw(ctx);
    ctx.globalAlpha = 1;
    sc.glow = thunderShow(ctx, sc, L, still() || gentle(), toast);   // a storm's one soft brightening, over the whole picture
  }
  let moved = force;
  info.forEach((f, i) => {
    const e = sc.els[i]; if (!e || !e.el.isConnected) return;
    const h = Math.max(44, f.bottom - f.top), w = Math.max(44, f.size * 0.9), left = f.x - w / 2, top = f.bottom - h;
    const box = `${left.toFixed(0)}|${top.toFixed(0)}|${w.toFixed(0)}|${h.toFixed(0)}`;
    if (e.last.box !== box) { e.el.style.cssText = `left:${left.toFixed(1)}px;top:${top.toFixed(1)}px;width:${w.toFixed(1)}px;height:${h.toFixed(1)}px;z-index:${2 + Math.round(f.d * 2)}`; e.last.box = box; moved = true; }
    if (e.last.state !== f.state) { e.el.dataset.state = f.state; e.last.state = f.state; }
    if (e.last.hid !== f.hidden) { seekVeil(e.el, e.tag, f.hidden); e.last.hid = f.hidden; }   // out of sight in hide and seek: no button, no name tag
    // "What is it doing?": a short line on the name tag when it starts to eat, sleep or do its special move.
    if (e.last.doing !== f.doing) { e.last.doing = f.doing; if (noteDoing(sc, i, f.doing, shortName(sc.members[i].s.common))) moved = true; }
  });
  sc.info = info;
  if (moved && sc.tagSizes) placeTags();
}
whenPicturesChange(() => {
  // A Lifelike picture that cannot be loaded must not leave an invisible animal: that one animal goes back to its
  // drawn puppet. It is taken off this scene's list of photographs, and the cast is built again so it gets its real body.
  if (sc) {
    // (Lifelike parts that cannot be loaded: that animal goes back to its one whole photograph first.)
    const bad = sc.world.photos ? sc.world.chars.filter((c) => (c.photo && c.sheet.failed) || (c.life && c.partsPic.failed)) : [];
    if (bad.length) {
      for (const c of bad) { if (c.life) delete sc.world.lifeRigs[c.id]; else sc.world.photos.delete(c.id); }
      sc.world.setCast(sc.members, { W: sc.layout.W, ground: groundAt, sizeOf, roost: roostNow() });
      if (still()) sc.world.settle();
    }
  }
  draw(true);
});

// A 3D model that has just arrived (or failed, or lost its graphics context) changes what is drawn: draw again,
// also when the scene is kept still and no other picture would be drawn.
whenModelsChange(() => draw(true));

// The app's key: the tags stand still in one row under the caption, centred, left to right as the animals first stand.
function placeKey() {
  const L = sc.layout, top = 4 + (sc.args.topPad || 0), gap = 6;
  const order = sc.keyOrder || (sc.keyOrder = (sc.info || sc.world.info()).map((f, i) => [f.x, i]).sort((p, q) => p[0] - q[0]).map((p) => p[1]));
  const total = order.reduce((sum, i) => sum + sc.tagSizes[i][0], 0) + gap * (order.length - 1);
  let x = Math.max(6, (L.W - total) / 2);
  for (const i of order) {
    const st = sc.els[i].tag.style, l = x.toFixed(1) + "px", tp = top.toFixed(1) + "px";
    if (st.left !== l) st.left = l;
    if (st.top !== tp) st.top = tp;
    x += sc.tagSizes[i][0] + gap;
  }
}

// Name tags follow their animals and stay inside the scene and apart. Nearest animals are placed first; each tag
// tries under its animal, above its head, then beside it, and takes the spot with the least overlap.
function placeTags() {
  if (sc.args.tagsAbove) { placeKey(); return; }
  const L = sc.layout, floor = L.floor, ceil = 2 + (sc.args.topPad || 0);   // in the app the top of the page lies behind the caption: tags stay under it
  const items = (sc.info || sc.world.info()).map((f, i) => {
    const base = groundAt(f.d);
    return { e: sc.els[i], x: f.x, hung: f.roost != null && !f.airborne, top: base + 4, head: Math.min(f.top, base - f.size * 0.6), w: sc.tagSizes[i][0], h: sc.tagSizes[i][1],
      // An animal flying past is gone in a moment: tags do not dodge it.
      body: f.airborne ? { left: 0, w: 0, top: 0, h: 0 } : { left: f.x - f.size * 0.4, w: f.size * 0.8, top: f.top + (f.bottom - f.top) * 0.1, h: (f.bottom - f.top) * 0.8 } };
  }).sort((p, q) => q.top - p.top);
  const placed = [];
  const clampX = (l, w) => Math.max(6, Math.min(L.W - 6 - w, l));
  const hit = (g, p) => Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top));
  // A tag never sits on another animal, nor on its own bat hanging at its roost (the one body that is not above its tag).
  // In the app (tags above) a tag must not sit on its own animal either, hat included: that outweighs staying put.
  const own = (g) => { const o = g.self, sz = o.top - 4 - o.head; return sc.args.tagsAbove && !o.hung ? 3 * hit(g, { left: o.x - sz * 0.42, w: sz * 0.84, top: o.head - sz * 0.22, h: sz * 1.22 }) : 0; };
  const bodies = (g) => own(g) + items.reduce((sum, o) => sum + (o === g.self && !o.hung ? 0 : hit(g, o.body)), 0);
  // Other tags must not be covered at all; covering part of another animal is allowed only when nothing better exists.
  const overlap = (g) => bodies(g) + 20 * placed.reduce((sum, p) => sum + Math.max(0, Math.min(g.left + g.w, p.left + p.w) + 4 - Math.max(g.left, p.left)) * Math.max(0, Math.min(g.top + g.h, p.top + p.h) + 4 - Math.max(g.top, p.top)), 0);
  for (const g of items) {
    const size = g.top - 4 - g.head, mid = g.head + size / 2 - g.h / 2;
    // Under the feet first; if another tag is there, slide sideways under the animal; only then above or beside it.
    const under = Math.min(g.top, floor - g.h);
    const cands = [[g.x - g.w / 2, under], [g.x - g.w * 0.95, under], [g.x - g.w * 0.05, under], [g.x - g.w * 1.3, under], [g.x + g.w * 0.3, under], [g.x - g.w / 2, g.head - g.h - 4 - (sc.args.tagsAbove ? size * 0.22 : 0)], [g.x - g.w / 2, g.head - g.h * 2 - 8 - (sc.args.tagsAbove ? size * 0.22 : 0)], [g.x + size / 2 + 4, mid], [g.x - size / 2 - 4 - g.w, mid]]
      .map(([l, t]) => ({ left: clampX(l, g.w), top: Math.max(ceil, Math.min(floor - g.h, t)) }));
    let best = null, bestScore = Infinity, pick = 0;
    for (const [k, c] of cands.entries()) { const s = overlap({ ...g, ...c, self: g }) + (sc.args.tagsAbove ? (k <= 4 ? g.w * g.h * 0.6 : k > 6 ? g.w * g.h * 0.15 : 0) : k > 4 ? g.w * g.h * 0.15 : 0) - (k === g.e.cand ? g.w * g.h * 0.2 : 0); /* under the feet is where a tag belongs; in the app the tab bar floats over the feet, so there it goes above the head */ if (s < bestScore) { best = c; bestScore = s; pick = k; } }
    g.e.cand = pick;   // a tag stays where it was unless somewhere else is clearly better, so it does not jump about
    Object.assign(g, best);
    const st = g.e.tag.style, l = g.left.toFixed(1) + "px", tp = g.top.toFixed(1) + "px";
    if (st.left !== l) st.left = l;
    if (st.top !== tp) st.top = tp;
    placed.push(g);
  }
}

// ---------------- The clock ----------------
// In the iPhone app the page is only ever shown on screen, so its own idea of being hidden is not trusted there.
// The app says itself when its view has left the screen (WFScene.away in ios-scene.js): then nothing is stepped or drawn.
const hiddenPage = () => (document.hidden && !window.WF_OWN_STILLNESS) || window.WF_AWAY === true;
let last = 0, lastDraw = 0, running = false, lastTick = 0;
// An error in one frame must not stop the scene or fill the log 60 times a second: the first few are reported.
let frameErrors = 0;
function frame(now, fromTimer) {
  if (!fromTimer) requestAnimationFrame(frame);
  if (!fromTimer) lastTick = now;   // only real animation frames quiet the stand-in timer
  try { tick(now); } catch (err) {
    if (++frameErrors <= 3) {
      const text = "frame: " + (err && err.message ? err.message : String(err));
      try { if (typeof window.WF_REPORT === "function") window.WF_REPORT(text, false); else console.error(text); } catch (e) { /* nothing more to do */ }
    }
  }
}
function tick(now) {
  const dt = Math.min(0.1, Math.max(0, (now - last) / 1000)); last = now;
  if (!clock.auto || hiddenPage() || S.tab !== "forecast" || still()) { lastDraw = now; return; }
  clock.t += dt * S.speed;
  if (sc) { sc.t = clock.t - sc.start; sc.world.step(dt * S.speed); }
  // About 30 pictures a second is plenty for the smooth styles; hand-made styles hold each pose longer (12 or 8 a second).
  if (now - lastDraw < 1000 / artStyle(S.art).fps - 3) return;
  lastDraw = now;
  if (sc) boilArtStyle(S.art, sc.night);
  draw(false);
}
// Changes the art style of the scene that is showing.
export function setArtStyle(id) {
  S.art = artStyle(id).id;
  if (sc && (artStyle(S.art).set || "") !== sc.set && sc.args) setScene(sc.args);   // other pictures: build the scene again
  else if (sc) applyArtStyle(S.art, { night: sc.night });
}
export function startScene() {
  if (running) return;
  running = true; last = performance.now(); lastTick = last;
  requestAnimationFrame(frame);
  // Some web views stop giving animation frames while the page is still on screen. If none has come for a
  // moment, keep the scene going from a plain timer instead.
  setInterval(() => { const now = performance.now(); if (clock.auto && !hiddenPage() && now - lastTick > 300) frame(now, true); }, 50);
}
// Test hook: a clock tests can stop and step. step(s) moves the scene on by s seconds at the current speed.
window.__wfClock = {
  get auto() { return clock.auto; }, set auto(v) { clock.auto = !!v; },
  get t() { return clock.t; },
  step(seconds) { if (!still()) { clock.t += seconds * S.speed; if (sc) { sc.t = clock.t - sc.start; sc.world.step(seconds * S.speed); } } draw(true); },
};
// Test hook: what each animal is doing now (x is 0 to 1 across the scene; lift is height above the ground in body sizes).
window.__wfScene = () => sc && {
  key: sc.key, set: sc.set, photos: sc.world.chars.filter((c) => c.photo || c.life).map((c) => c.id), puppets: sc.world.chars.filter((c) => c.life).map((c) => c.id), solid: sc.world.chars.filter((c) => c.solidDrawn).map((c) => c.id), land: sc.land.id, mood: sc.mood, t: sc.t, found: [...sc.found].sort(), cmd: sc.cmd, seek: seekState(sc.world), follow: followInfo(), props: sc.world.props.length, thunder: { ...thunderInfo(sc.world), drawn: sc.glow || 0 },party: !!sc.world.party, bits: sc.world.drops.map((d) => d.kind || "drop"),
  ground: groundInfo(sc.world),   // { puddles, drawn, places, splashes, caps, capsThrown, snowBits }
  stage: stageReport(sc.world),   // quiz rewards (stage-tricks.js): { level, streak, last, move, hero, friend, cheers, looks, pending, tricks }
  voice: voiceState(sc.world),    // { calling, waiting, t, seconds, count, log: [{ id, at, why, sound, file, seconds, kind, recorded }] } (voice.js)
  animals: sc.world.info().map((f, i) => { const m = sc.members[i];
    return { id: m.id, kind: m.kind, move: m.move, leader: f.leader, index: m.index, size: f.size, W: sc.layout.W, home: m.home, low: m.low, high: m.high, spacing: m.spacing,
      state: f.state, x: f.x / sc.layout.W, d: m.d, lift: f.y / f.size, airborne: f.airborne, facing: f.facing, rig: f.rig, accessory: f.accessory, fetch: f.fetch, fetched: f.fetched,gear: f.gear, trick: f.trick, hidden: f.hidden, hiding: f.hiding, doing: f.doing, caption: doingCaption(m.id, f.doing), startled: f.startled,copy: f.copy, voice: f.voice, asleep: f.asleep, roost: f.roost == null ? null : f.roost / sc.layout.W, top: f.top, bottom: f.bottom, vx: f.vx / f.size }; }),
};
export const sceneNow = () => sc;
// Animal voices (voice.js): asks one of today's animals to call. who: its id, or its place in the cast (0 is the first).
// With the scene kept still, or not on screen, only the sound plays; with reduced motion the movement is much smaller.
export const callOut = (who) => !!sc && voiceAsk(sc.world, who, { still: still() || S.tab !== "forecast", gentle: gentle() });
voiceWire();   // the first touch wakes the sound; the page being hidden stops it
if (window.__wfVoice) window.__wfVoice.callOut = callOut;   // test hook (and a handle for the language quizzes on the web)
export { todayNumber };
