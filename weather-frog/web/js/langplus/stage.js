// Language Animals: the stage. A short strip of the real animated scene at the top of every quiz, with today's
// animals in today's weather. Right answers make them do things (a ladder: hop, flip, their special move, a friend
// joins in, a party); a wrong answer only makes them look toward the right one. No scores, nothing to lose.
//
// It is the same animation engine as the forecast scene (critters.js: World), a second small world on its own
// canvas with the same members (scene.js: makeMembers), not another engine. The tricks are in ../stage-tricks.js.
//
//   const stage = mountStage(host, stageOptions(ctx), { before: someChildOfHost });
//   stage.right()            a right answer: one step up the ladder; returns the trick ("hop", "flip", ..., or "stars")
//   stage.cheer(level)       a given level (1 to 6) without counting
//   stage.look(el | 0..1)    a wrong answer: the animals look toward that element; the ladder goes back to the start
//   stage.finish()           the end of a set of rounds: the party, then a bow
//   stage.reset()            a new game
//   stage.info()             for tests (also window.__wfStage(), and window.__wfScene().stage)
//   stage.unmount()
// Motion: with the scene kept still, or a device set to reduce motion, nothing moves and a row of stars shows
// instead. "gentle" (opts.motion or window.__wfStageMotion) is hops only.
import { S } from "../state.js";
import { World } from "../critters.js";
import { makeMembers } from "../scene.js";
import { RIGS } from "../data/rigs.js";
import { animalById, landscapeById, landImage, dayPlan, todayNumber } from "../animals.js";
import { stageCheer, stageLook, stageFinish, stageInfo, stageWatch, ladderLevel } from "../stage-tricks.js";
import { showStars, sparkleOn, stageCall } from "../stage-page.js";

const SPRITES = typeof window !== "undefined" && window.WF_SPRITES != null ? window.WF_SPRITES : "sprites/";
const MOTIONS = ["full", "gentle", "still"];
const stages = [];   // the stages on screen, oldest first (a quiz in the first-version screen and one in a game may both show)
let current = null;  // the newest of them: what the test hooks report

/** How much may move just now: "still", "gentle" or "full". */
export function stageMotion(asked) {
  const forced = typeof window !== "undefined" ? window.__wfStageMotion : null;
  if (MOTIONS.includes(forced)) return forced;
  let reduced = false, calm = false;
  try { reduced = typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) { reduced = false; }
  try { calm = document.documentElement.classList.contains("calm"); } catch (e) { calm = false; }
  if (S.calm || S.speed <= 0 || calm || reduced || asked === "still") return "still";
  return asked === "gentle" ? "gentle" : "full";
}

/** The options for a context from context.js: today's animals, weather and their names in the language. */
export function stageOptions(ctx) {
  const wx = ctx.weather || {};
  return {
    animals: (ctx.animalsToday || []).slice(0, 3), mood: wx.mood || "sunny", night: wx.isDay === false || wx.mood === "clearNight",
    code: ctx.code, dir: ctx.dir,
    name: (id) => { const it = ctx.get ? ctx.get("a:" + id) : null; return it && it.t ? it.t : ""; },
  };
}

/**
 * mountStage(host, { animals: [ids], mood, night, name(id), code, dir, seed, motion, height }, { before }) -> stage
 * animals defaults to today's; seed (the world's) defaults to today's day number.
 */
export function mountStage(host, opts = {}, { before = null } = {}) {
  const day = todayNumber();
  let list = (opts.animals || []).map(animalById).filter(Boolean).slice(0, 3);
  if (!list.length) list = dayPlan(day).animals.slice(0, 3);
  const land = (list[0] && landscapeById(list[0].landscape)) || dayPlan(day).landscape;
  const mood = typeof opts.mood === "string" && opts.mood ? opts.mood : "sunny", night = !!opts.night;
  const seed = Number.isFinite(opts.seed) ? Math.floor(opts.seed) : day;

  const root = document.createElement("div");
  root.className = "wf-stage" + (night ? " is-night" : ""); root.dataset.mood = mood; root.dataset.wfStage = "1";
  root.setAttribute("aria-hidden", "true");   // a picture of what the words already say; the quiz itself speaks
  const pic = document.createElement("div"); pic.className = "wf-stage-pic";
  if (land) pic.style.backgroundImage = `url(${landImage(land)})`;
  const canvas = document.createElement("canvas"); canvas.className = "wf-stage-canvas";
  const tags = document.createElement("div"); tags.className = "wf-stage-tags";
  root.append(pic, canvas, tags);
  if (before && before.parentNode === host) host.insertBefore(root, before); else host.appendChild(root);

  const world = new World({ seed, base: SPRITES, rigs: RIGS });
  const members = makeMembers(list, land ? land.id : "");
  world.setMood(mood);
  world.voiceAuto = false;   // nobody calls by itself over the words of a quiz: only as a reward
  // Animal voices (voice.js), when the app has them: the cheered animal calls from level three up.
  import("../voice.js").then((v) => { if (v && typeof v.voiceScene === "function") v.voiceScene(world, { off: () => S.sounds === false, rate: S.speed > 0 ? S.speed : 1 }); }).catch(() => {});
  const tagEls = members.map((m) => {
    const el = document.createElement("div"); el.className = "wf-stage-tag"; el.dataset.id = m.id;
    const said = typeof opts.name === "function" ? opts.name(m.id) : "";
    const b = document.createElement("bdi");
    if (said) { b.textContent = said; if (opts.code) b.lang = opts.code; b.dir = opts.dir === "rtl" ? "rtl" : "ltr"; }
    else b.textContent = String(m.s.common).replace(/\s*\([^)]*\)\s*/g, " ").trim();
    el.appendChild(b); tags.appendChild(el);
    return el;
  });

  let W = 0, H = 0, rawW = -1, rawH = -1, dpr = 1, streak = 0, stars = 0, sparkles = 0, calls = 0, dead = false, raf = 0, last = 0, lastDraw = 0, lastKind = null;
  let ground = () => 0, gone = 0;
  const motion = () => stageMotion(opts.motion);
  function layout() {
    const w = Math.round(root.clientWidth || host.clientWidth || 360), h = Math.round(root.clientHeight || opts.height || 150);
    if (w === rawW && h === rawH) return;
    rawW = w; rawH = h; W = Math.max(160, w); H = Math.max(110, h);
    dpr = Math.min(3, window.devicePixelRatio || 1);
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    canvas.style.width = W + "px"; canvas.style.height = H + "px";
    // Small enough to leave head room for a jump, and room under the feet for a name tag.
    const unit = Math.min(W / 430, (H * 0.5) / 150), yNear = H - 30, yFar = yNear - Math.min(24, H * 0.16);
    ground = (d) => yFar + (yNear - yFar) * Math.pow(d, 1.2);
    world.setCast(members, { W, ground, sizeOf: (m) => m.size * unit, roost: null });
    world.settle();
  }
  function draw() {
    if (dead || !W) return;
    const g = canvas.getContext("2d"); if (!g) return;
    g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, W, H);
    if (mood === "foggy") g.globalAlpha = 0.86;
    world.draw(g); g.globalAlpha = 1;
    world.info().forEach((f, i) => {
      const el = tagEls[i]; if (!el) return;
      const tw = el.offsetWidth || 60, th = el.offsetHeight || 20;
      const left = Math.max(2, Math.min(W - tw - 2, f.x - tw / 2)), top = Math.min(H - th - 2, ground(f.d) + 5);
      const at = `${left.toFixed(0)}|${top.toFixed(0)}`;
      if (el.dataset.at !== at) { el.dataset.at = at; el.style.left = left.toFixed(1) + "px"; el.style.top = top.toFixed(1) + "px"; }
    });
  }
  // Tests stop the clock (window.__wfManualClock, or __wfClock.auto = false) and call stage.step(seconds).
  const manual = () => !!window.__wfManualClock || !!(window.__wfClock && window.__wfClock.auto === false);
  function frame(now) {
    if (dead) return;
    raf = requestAnimationFrame(frame);
    const dt = Math.min(0.1, Math.max(0, (now - last) / 1000)); last = now;
    // Taken out of the page and not put back (a screen was closed without telling the stage): stop after a while.
    if (!root.isConnected) { if (++gone > 600) stage.unmount(); return; }
    gone = 0;
    if (document.hidden || root.offsetParent === null) return;   // not on screen: nothing moves and nothing is drawn
    layout();
    const still = motion() === "still";
    if (!still && !manual()) world.step(dt * (S.speed > 0 ? S.speed : 1));
    if (now - lastDraw < (still ? 250 : 30)) return;   // kept still: only so that pictures that arrive late are drawn
    lastDraw = now; draw();
  }
  // A touch makes that animal jump, as on the forecast (never when the scene is kept still).
  canvas.addEventListener("pointerdown", (e) => {
    if (motion() !== "full") return;
    const box = canvas.getBoundingClientRect(), x = e.clientX - box.left, y = e.clientY - box.top;
    const hit = world.info().find((f) => Math.abs(x - f.x) < f.size * 0.5 && y > f.top - 6 && y < f.bottom + 6);
    if (hit) world.poke(hit.id, true);
  });

  function after(kind, level) {
    lastKind = kind;
    stars = showStars(root, kind === "stars" ? Math.min(5, level || 1) : 0);
    const info = stageInfo(world), m = motion();
    if (kind === "hop" && info.hero && sparkleOn(tagEls[members.findIndex((x) => x.id === info.hero)])) sparkles++;
    if (kind && kind !== "stars" && level >= 3 && info.hero && stageCall(world, info.hero, m === "gentle")) calls++;
    draw();
    return kind;
  }
  const xOf = (target) => {
    if (typeof target === "number" && isFinite(target)) return Math.max(0, Math.min(1, target)) * W;
    if (target && typeof target.getBoundingClientRect === "function" && target.isConnected) {
      const a = target.getBoundingClientRect(), b = root.getBoundingClientRect();
      return Math.max(0, Math.min(W, a.left + a.width / 2 - b.left));
    }
    return null;
  };

  const stage = {
    el: root, world,
    cheer(level) { layout(); return after(stageCheer(world, level, { motion: motion(), streak }), Math.floor(Number(level) || 0)); },
    right() { streak++; return stage.cheer(ladderLevel(streak)); },
    look(target) { layout(); streak = 0; stars = showStars(root, 0); lastKind = stageLook(world, xOf(target), { motion: motion() }); draw(); return lastKind; },
    wrong(target) { return stage.look(target); },
    finish() { layout(); return after(stageFinish(world, { motion: motion() }), 5); },
    reset() { streak = 0; stars = showStars(root, 0); },
    /** Moves the stage into another parent (a screen that draws itself again keeps the same animals). */
    attach(parent, beforeEl = null) { if (!parent) return; if (root.parentNode !== parent || (beforeEl && root.nextSibling !== beforeEl)) parent.insertBefore(root, beforeEl && beforeEl.parentNode === parent ? beforeEl : parent.firstChild); layout(); draw(); },
    /** For tests: moves the stage's world on by this many seconds (never when it is kept still). */
    step(seconds) { layout(); if (motion() !== "still" && seconds > 0) world.step(seconds); draw(); },
    info() {
      const base = stageInfo(world);
      return { ...base, streak, motion: motion(), stars, sparkles, calls, lastKind, mounted: root.isConnected, mood, night, land: land ? land.id : null, seed, t: world.time, W, H,
        bits: world.drops.map((d) => d.kind || "drop"), props: world.props.length, party: !!world.party,
        animals: world.info().map((f) => ({ id: f.id, x: f.x / (W || 1), lift: f.y / f.size, airborne: f.airborne, accessory: f.accessory, state: f.state, trick: f.trick, facing: f.facing, rig: f.rig, asleep: f.asleep })) };
    },
    unmount() {
      if (dead) return; dead = true;
      cancelAnimationFrame(raf);
      if (observer) observer.disconnect();
      if (root.parentNode) root.parentNode.removeChild(root);
      const at = stages.indexOf(stage); if (at >= 0) stages.splice(at, 1);
      if (current === stage) { current = stages[stages.length - 1] || null; stageWatch(current ? current.world : null); }
    },
  };
  // A quiz must go on whatever happens here: no call to the stage ever throws.
  for (const name of ["cheer", "right", "look", "wrong", "finish", "reset", "attach", "step"]) {
    const fn = stage[name];
    stage[name] = (...args) => { try { return fn(...args); } catch (e) { return null; } };
  }
  let observer = null;
  try { if (typeof ResizeObserver === "function") { observer = new ResizeObserver(() => { layout(); draw(); }); observer.observe(root); } } catch (e) { observer = null; }
  layout(); draw();
  last = typeof performance !== "undefined" ? performance.now() : 0;
  raf = requestAnimationFrame(frame);
  stages.push(stage); current = stage; stageWatch(world);
  return stage;
}

// ---------------- one stage that outlives a screen that draws itself again (Match it in language.js) ----------------
let quiz = null, quizKey = "";
/** showQuizStage(parent or null, () => options with a `key`): shows the quiz stage at the top of parent, or takes it away. */
export function showQuizStage(parent, makeOptions) {
  if (!parent) { if (quiz) { quiz.unmount(); quiz = null; quizKey = ""; } return null; }
  const o = (typeof makeOptions === "function" ? makeOptions() : makeOptions) || {};
  const key = String(o.key != null ? o.key : `${o.code || ""}|${(o.animals || []).join()}|${o.mood || ""}`);
  if (quiz && (key !== quizKey || !stages.includes(quiz))) { quiz.unmount(); quiz = null; }
  if (!quiz) { quiz = mountStage(parent, o, { before: parent.firstChild }); quizKey = key; }
  else quiz.attach(parent, parent.firstChild);
  return quiz;
}
export const quizStage = () => (quiz && stages.includes(quiz) ? quiz : null);
export const stageNow = () => current;

if (typeof window !== "undefined") {
  // Test hooks: what the stage on screen is doing, and a way to move its world on.
  window.__wfStage = () => (current ? current.info() : null);
  window.__wfStageStep = (seconds) => { if (current) current.step(seconds); return current ? current.info() : null; };
}
