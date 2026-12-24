// Animal voices: when an animal calls, and how its mouth, throat and body move while it does.
//
// Two halves, kept apart on purpose:
//   1. The engine half (voiceTick, voiceCall, voiceCalm and the small drawing helpers) is part of the deterministic
//      animation engine in critters.js. It never plays anything. It decides who calls and when, raises one "voice"
//      event per call (world.onVoice, and kept in world.voice.log), and moves the mouth from a loudness envelope on
//      the engine's own fixed-step clock. Same seed + same steps + same sound index = same voice timeline.
//   2. The page half (voicePlay, voiceWire, loadVoiceIndex, ...) plays the real recording OUTSIDE the engine, through
//      one shared <audio> element that is unlocked on the first touch. scene.js (web) and ios-scene.js (the iPhone's
//      web view) hand the engine's events to it.
//
// The recordings and their envelopes come from sounds/index.json (the iPhone app: sounds-index.json, handed to the page
// by the app), shaped { version, sounds: { id: { file, seconds, env: [loudness 0..1 every 20 ms], pitch, what, credit,
// licence, source, url, standin } }, none: [ids], needsOwner: [...] }. A missing index or a missing entry means
// "this animal has no recorded voice": it then only moves (a built-in envelope for its kind), only when it is
// tapped or asked to, and no sound is requested. An entry with "off": true is treated the same way everywhere (the
// web and the iPhone app): the recording is never played and it is left out of the credits. An entry's optional
// "note" (where it was recorded, or whose call it is) is shown at the end of its credit line.
//
// In the iPhone app the page plays nothing itself: a sound from a web view would ignore the silent switch and
// interrupt music. ios-scene.js sets voiceConfig({ play, stop }), the page only tells the app which animal calls,
// and the app plays its own copy of the recording (AnimalSoundPlayer in WeatherFrog/Core/AnimalSounds.swift).
//
// What each kind really does when it calls (see KIND below):
//   frogs call with the mouth shut: the vocal sac under the chin swells and pulses; birds open the beak, tip
//   forward and dip the tail; a koala lifts its head, opens its mouth and pumps its chest to bellow; pandas and red
//   pandas lift the head a little and open a small mouth; bats open the mouth for an instant and quiver; snakes
//   flick the tongue and tense, mouth shut; sloths open a small mouth slowly; maras and guinea pigs make quick small
//   mouth movements with a twitching nose.

const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const lerp = (a, b, t) => a + (b - a) * t;
const TAU = Math.PI * 2;
import { SOUND_INDEX } from "./data/sounds.js";   // where the web's list of recordings is, or null when the site has none
export const ENV_STEP = 0.02;      // seconds between two values of a loudness envelope
export const MAX_CALL = 6;         // no call (movement or sound) lasts longer than this many seconds
export const AUTO_GAP = 12;        // after any call, nobody calls by itself for this many seconds
export const TAP_DELAY = 0.5;      // a tapped animal jumps first (its tap reaction), then calls
export const GENTLE_AMOUNT = 0.3;  // reduced motion: the same sound, with this share of the movement

function rngFrom(seed) {
  let s = seed >>> 0;
  return () => { s = (s + 0x6D2B79F5) >>> 0; let t = Math.imul(s ^ (s >>> 15), s | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}

// ---------------------------------------------------------------- the sound index (shared by every scene on the page)
let INDEX = null, SOUNDS = {};
const PEAKS = new WeakMap();
export function setVoiceIndex(index) {
  INDEX = index && typeof index === "object" && index.sounds && typeof index.sounds === "object" ? index : null;
  SOUNDS = INDEX ? INDEX.sounds : {};
}
export const voiceIndex = () => INDEX;
const entryOf = (id) => (Object.prototype.hasOwnProperty.call(SOUNDS, id) ? SOUNDS[id] : null);
// A recording that can be used: it has a loudness envelope to move the mouth with, and is not switched off ("off": true).
const usable = (e) => !!e && e.off !== true && Array.isArray(e.env) && e.env.length >= 2;
export const hasVoice = (id) => usable(entryOf(id));
function peakOf(env) {
  let p = PEAKS.get(env);
  if (p == null) { p = 0; for (const x of env) if (x > p) p = x; if (!(p > 0.02)) p = 1; PEAKS.set(env, p); }
  return p;
}

// ---------------------------------------------------------------- kinds of caller
export function voiceKind(c) {
  const id = String(c.id || ""), plan = c.shape || (c.rig && c.rig.plan) || "";
  if (plan === "frog") return "frog";
  if (plan === "bird") return id === "sihek" ? "kingfisher" : "crow";
  if (plan === "bat") return "bat";
  if (plan === "snake") return "snake";
  if ((c.rig && c.rig.style === "sloth") || id.startsWith("sloth")) return "sloth";
  if (id.startsWith("koala")) return "koala";
  if (id.startsWith("panda")) return id.includes("red") ? "redpanda" : "panda";
  if (id === "capy-mara") return "mara";
  if (id.startsWith("capy")) return "cavy";
  return plan === "quad" ? "panda" : "other";
}
// How each kind moves with the loudness of its call (level, 0 to 1).
//   open: how far the mouth or beak opens; sac: throat sac (frogs) or chest (koala) swell
//   nod: head movement in the engine's own "nod" (four legs: negative lifts the head; birds: positive tips forward;
//        snakes: positive raises the head); twitch: a fast small nose and whisker tremble on top of it
//   att, rel: how fast the movement follows the sound up and down (per second)
//   on each beat of the call (loudness rising through a third): tail (birds: dips), pump (chest heave),
//   quiver (bats: a small shake of the whole hanging body, since the ears are part of one picture), tongue, tense (snakes)
const KIND = {
  frog: { open: 0, sac: 1, nod: 0, att: 34, rel: 10 },
  kingfisher: { open: 1, sac: 0, nod: 0.5, tail: 5, att: 50, rel: 20 },
  crow: { open: 1, sac: 0, nod: 0.55, tail: 6, att: 30, rel: 12 },
  koala: { open: 0.9, sac: 1, nod: -0.5, pump: 1, att: 14, rel: 6 },
  panda: { open: 0.5, sac: 0.3, nod: -0.2, att: 22, rel: 10 },
  redpanda: { open: 0.45, sac: 0, nod: -0.18, att: 32, rel: 14 },
  bat: { open: 0.75, sac: 0, nod: 0.2, quiver: 0.5, att: 60, rel: 26 },
  snake: { open: 0, sac: 0, nod: 0.3, tongue: 1, tense: 1, att: 10, rel: 5 },
  sloth: { open: 0.4, sac: 0, nod: -0.12, att: 5, rel: 3 },
  mara: { open: 0.4, sac: 0, nod: -0.06, twitch: 0.05, att: 50, rel: 22 },
  cavy: { open: 0.4, sac: 0, nod: -0.06, twitch: 0.05, att: 50, rel: 22 },
  other: { open: 0, sac: 0, nod: -0.15, att: 20, rel: 10 },
};
// Built-in envelopes, for an animal with no recording: [start, length, peak, wobbles a second] in seconds.
const BUILT_IN = {
  frog: [1.5, [0.05, 0.3, 1, 22], [0.5, 0.3, 0.95, 22], [0.95, 0.4, 1, 22]],                       // three pulsing croaks
  kingfisher: [0.95, [0.05, 0.1, 0.9], [0.21, 0.1, 1], [0.37, 0.1, 1], [0.53, 0.1, 0.95], [0.69, 0.12, 0.85]],   // a rattle of short notes
  crow: [1.15, [0.05, 0.38, 1], [0.6, 0.42, 0.9]],                                                 // two caws
  koala: [2.1, [0.05, 0.35, 0.5, 30], [0.45, 0.5, 1, 18], [1.05, 0.35, 0.5, 30], [1.45, 0.55, 1, 18]],   // a bellow: snoring breath in, belch out, twice
  panda: [0.7, [0.05, 0.55, 0.9, 9]],                                                              // one bleat
  redpanda: [0.7, [0.05, 0.12, 0.8], [0.25, 0.12, 0.9], [0.45, 0.14, 0.8]],                        // a short twitter
  bat: [0.5, [0.04, 0.07, 1], [0.2, 0.07, 0.9], [0.36, 0.07, 1]],                                  // three clicks
  snake: [1.15, [0.05, 1, 0.8]],                                                                   // one long hiss
  sloth: [1.5, [0.1, 1.3, 0.8]],                                                                   // one slow call
  mara: [0.8, [0.05, 0.16, 0.8], [0.28, 0.18, 0.9], [0.52, 0.2, 1]],                               // three quick squeaks
  cavy: [0.8, [0.05, 0.16, 0.8], [0.28, 0.18, 0.9], [0.52, 0.2, 1]],
  other: [0.5, [0.05, 0.4, 0.6]],
};
const builtCache = {};
export function builtInEnvelope(kind) {
  if (builtCache[kind]) return builtCache[kind];
  const [total, ...parts] = BUILT_IN[kind] || BUILT_IN.other, n = Math.round(total / ENV_STEP), out = new Array(n).fill(0);
  for (const [at, len, peak, hz] of parts) for (let i = 0; i < n; i++) {
    const u = (i * ENV_STEP - at) / len; if (u < 0 || u > 1) continue;
    const v = peak * Math.pow(Math.sin(Math.PI * u), 0.6) * (hz ? 0.75 + 0.25 * Math.sin(u * len * hz * TAU) : 1);
    out[i] = Math.max(out[i], Math.round(v * 1000) / 1000);
  }
  return (builtCache[kind] = out);
}
// Loudness (0 to 1 of the call's own loudest moment) at t seconds into a call. Quiet parts are lifted a little,
// so a soft note still shows.
function levelAt(call, t) {
  const env = call.env, x = t / ENV_STEP, i = Math.floor(x);
  if (!(x >= 0) || i >= env.length - 1) return 0;
  const a = +env[i] || 0, b = +env[i + 1] || 0;
  return Math.pow(clamp(lerp(a, b, x - i) / call.peak, 0, 1), 0.7);
}

// ---------------------------------------------------------------- the engine half
// world.voice: { now: the call in progress, next: a call waiting to start, clock: seconds of voice time, log: events }
function stateOf(world) {
  if (!world.voice) {
    // Its own dice, made from the world's seed, so automatic calls never change what the other dice roll.
    const rand = rngFrom(((world.seed | 0) ^ 0x51ed270b) >>> 0);
    world.voice = { now: null, next: null, clock: 0, wait: 5 + rand() * 8, quietUntil: 6, rand, log: [], count: 0 };
  }
  return world.voice;
}
const isOff = (world) => (typeof world.voiceOff === "function" ? !!world.voiceOff() : !!world.voiceOff);
const findChar = (world, who) => (typeof who === "number" ? world.chars[who] : world.chars.find((c) => c.id === who)) || null;

// Asks an animal to call. who: its id, or its place in the cast. Returns false when it cannot (nobody of that name,
// it is out of sight in hide and seek, or somebody is already calling or about to: never two at once).
//   why: "tap", "auto" or "ask" (a quiz); delay: seconds before it starts; amount: 0..1 share of the movement.
export function voiceCall(world, who, { why = "ask", delay = 0, amount = 1 } = {}) {
  const v = stateOf(world), c = findChar(world, who);
  if (!c || c.hidden || v.now || v.next) return false;
  if (why === "auto" && !hasVoice(c.id)) return false;   // without a recording an animal never calls by itself
  v.next = { id: c.id, delay: Math.max(0, +delay || 0), amount: clamp(+amount || 0, 0, 1), why: String(why) };
  return v.next.delay > 0 ? true : begin(world, v);
}
function begin(world, v) {
  const q = v.next; v.next = null;
  const c = world.chars.find((k) => k.id === q.id);
  if (!c || c.hidden) return false;
  const e = entryOf(q.id), rec = usable(e), kind = voiceKind(c), env = rec ? e.env : builtInEnvelope(kind);
  const dur = Math.min(MAX_CALL, env.length * ENV_STEP, rec && e.seconds > 0 ? +e.seconds : Infinity);
  const sound = rec && !isOff(world);   // no recording, or "Animal sounds" switched off: movement only
  v.now = { id: q.id, t: 0, dur, env, peak: peakOf(env), kind, amount: q.amount, why: q.why, prev: 0, beats: 0 };
  const ev = { type: "voice", id: q.id, at: Math.round(world.time * 1e4) / 1e4, why: q.why, sound, file: sound ? soundUrl(q.id, e) : null,
    seconds: Math.round(dur * 1000) / 1000, kind, recorded: rec, standin: !!(rec && e.standin) };
  v.count++; v.log.push(ev); if (v.log.length > 40) v.log.shift();
  if (typeof world.onVoice === "function") { try { world.onVoice(ev); } catch (err) { /* playing a sound must never stop the animals */ } }
  return true;
}
function finish(v) { v.now = null; v.quietUntil = v.clock + AUTO_GAP; }
// Stops any call at once and shuts every mouth (the scene is kept still, or has just been built).
export function voiceCalm(world) {
  const v = world.voice; if (!v) return;
  const was = v.now;
  v.now = null; v.next = null;
  // A call was cut short: say so, so a sound played outside the page (the iPhone app) stops with the mouth.
  if (was && typeof world.onVoice === "function") { try { world.onVoice({ type: "voiceStop", id: was.id }); } catch (err) { /* stopping a sound must never stop the animals */ } }
  for (const c of world.chars) if (c.voice) { c.voice.on = false; c.voice.level = c.voice.open = c.voice.sac = 0; c.voice.t = 0; }
}
const restingNow = (c) => c.state === "rest" && !c.plan && !c.airborne && !c.trick && !c.hidden && c.hideAt == null && !(c.asleep > 0.3);
// Now and then a resting animal that has a recording calls by itself. Never with the scene still or gentle
// (world.hush), never with the sounds switched off, never while anybody else is calling, and at most one call
// every AUTO_GAP seconds.
function autoStep(world, v, ds) {
  if (world.voiceAuto === false || isOff(world) || (typeof world.hush === "function" && world.hush())) return;
  v.wait -= ds; if (v.wait > 0) return;
  v.wait = 4 + v.rand() * 10;
  if (v.clock < v.quietUntil) return;
  const able = world.chars.filter((c) => restingNow(c) && hasVoice(c.id));
  if (!able.length) return;
  const c = able[Math.floor(v.rand() * able.length) % able.length];
  if (v.rand() < 0.4) voiceCall(world, c.id, { why: "auto" });
}
// One fixed step. world.voiceRate is how many engine seconds pass in one real second (the movement speed), so the
// mouth keeps time with the recording at every speed.
export function voiceTick(world, dt) {
  const v = stateOf(world), ds = dt / (world.voiceRate > 0 ? world.voiceRate : 1);
  v.clock += ds;
  if (v.next) { v.next.delay -= ds; if (v.next.delay <= 1e-9) begin(world, v); }
  else if (v.now) { v.now.t += ds; if (v.now.t >= v.now.dur || !world.chars.some((c) => c.id === v.now.id)) finish(v); }
  else autoStep(world, v, ds);
  const now = v.now;
  for (const c of world.chars) {
    const s = c.voice || (c.voice = { on: false, open: 0, sac: 0, t: 0, level: 0, kind: voiceKind(c) });
    const mine = !!now && now.id === c.id;
    if (!mine && s.level < 0.002) { if (s.on || s.level) { s.on = false; s.level = s.open = s.sac = 0; s.t = 0; } continue; }
    if (mine) s.kind = now.kind;
    const K = KIND[s.kind] || KIND.other, loud = mine ? levelAt(now, now.t) : 0, want = mine ? loud * now.amount : 0;
    s.level += (want - s.level) * (1 - Math.exp(-(want > s.level ? K.att : K.rel) * ds));
    s.on = mine; s.t = mine ? now.t : 0; s.open = s.level * K.open; s.sac = s.level * K.sac;
    if (mine) move(c, K, s, now, loud, dt);
  }
}
// The body's part in a call, through what the engine already has: the head's nod, the squash spring (a chest heave
// that the 3D models and the lifelike puppets show too), a bird's tail, a bat's sway and a snake's tongue.
function move(c, K, s, now, loud, dt) {
  const b = c.body || {};
  if (K.nod) c.nod += (K.nod * s.level + (K.twitch ? K.twitch * Math.sin(now.t * 40) * s.level : 0) - c.nod) * (1 - Math.exp(-18 * dt));
  const beat = loud >= 0.33 && now.prev < 0.33; now.prev = loud;
  if (!beat) return;
  now.beats++;
  const a = now.amount;
  if (K.tail && b.tail && !b.bat) b.tail.v -= K.tail * a;
  if (K.pump && c.squash) c.squash.v += K.pump * a;
  if (K.quiver && b.sway) b.sway.v += (now.beats % 2 ? 1 : -1) * K.quiver * a;
  if (K.tongue && a > 0.5 && typeof b.tongue === "number") b.tongue = 0.3;
  if (K.tense) c.ripple = Math.max(c.ripple || 0, 0.4 * a);
}
const r3 = (x) => Math.round(x * 1000) / 1000;
// What tests and the page read about one animal's voice.
export function voiceInfo(c) {
  const s = c.voice;
  return s ? { on: s.on, open: r3(s.open), sac: r3(s.sac), level: r3(s.level), t: r3(s.t), kind: s.kind } : { on: false, open: 0, sac: 0, level: 0, t: 0, kind: voiceKind(c) };
}
// What tests and the page read about the scene's voices.
export function voiceState(world) {
  const v = world && world.voice;
  if (!v) return { calling: null, waiting: null, t: 0, count: 0, log: [] };
  return { calling: v.now ? v.now.id : null, waiting: v.next ? v.next.id : null, t: v.now ? r3(v.now.t) : 0, seconds: v.now ? r3(v.now.dur) : 0, count: v.count,
    log: v.log.map((e) => ({ id: e.id, at: e.at, why: e.why, sound: e.sound, file: e.file, seconds: e.seconds, kind: e.kind, recorded: e.recorded })) };
}

// ---------------------------------------------------------------- drawing (called from the bodies' own draw code)
const ZERO = { on: false, open: 0, sac: 0, t: 0, level: 0 };
export const voiceOf = (c) => c.voice || ZERO;
// Where the mouth is in each drawn head picture (four legs) or body picture (bats): [across, down, half width], as
// shares of the picture. Read off the drawings; the lifelike pictures are different pictures and get no drawn mouth.
const MOUTH = {
  "koala-nsw": [0.8, 0.79, 0.045], "koala-qld": [0.71, 0.67, 0.04], "koala-vic": [0.77, 0.7, 0.04], "koala-joey": [0.69, 0.73, 0.045],
  "panda-giant": [0.76, 0.63, 0.045], "panda-qinling": [0.73, 0.66, 0.045], "panda-red": [0.75, 0.73, 0.045], "panda-chinese-red": [0.78, 0.68, 0.04],
  "sloth-maned": [0.81, 0.43, 0.035], "sloth-pygmy": [0.73, 0.61, 0.035], "sloth-southern-maned": [0.65, 0.52, 0.035],
  "capy-mara": [0.87, 0.59, 0.03], "capy-guineapig": [0.73, 0.61, 0.035],
  "bat-flyingfox": [0.93, 0.45, 0.02], "bat-spectacled": [0.83, 0.47, 0.022], "bat-painted": [0.89, 0.56, 0.028], "bat-white": [0.83, 0.56, 0.025],
};
// The lower half of each drawn beak: [top of its root, bottom of its root, tip], as shares of the body picture.
const BEAK = {
  alala: { a: [0.785, 0.32], b: [0.795, 0.385], c: [0.985, 0.345], swing: 0.42, tint: "#2a2a30" },
  sihek: { a: [0.63, 0.37], b: [0.64, 0.415], c: [0.99, 0.335], swing: 0.3, tint: "#1d1d21" },
};
// An open mouth: a dark oval that drops open below the mouth line, with a little tongue once it is wide.
function mouthShape(ctx, x, y, w, open) {
  const rx = w * (0.6 + 0.4 * open), ry = w * (0.22 + 1.0 * open);
  ctx.save(); ctx.globalAlpha *= clamp(open * 8, 0, 1);
  ctx.fillStyle = "#4a1820"; ctx.beginPath(); ctx.ellipse(x, y + ry * 0.6, rx, ry, 0, 0, TAU); ctx.fill();
  if (open > 0.3) { ctx.fillStyle = "#e07a86"; ctx.beginPath(); ctx.ellipse(x, y + ry * 1.1, rx * 0.6, ry * 0.42, 0, 0, TAU); ctx.fill(); }
  ctx.restore();
}
// The colour of the parts picture at one place (r: the part's rect; sx, sy: shares of it). Looked up once per body.
function colourAt(body, key, r, sx, sy, fallback) {
  const got = body.voiceTints || (body.voiceTints = {});
  if (got[key]) return got[key];
  let out = fallback;
  try {
    const c = document.createElement("canvas"); c.width = 1; c.height = 1;
    const g = c.getContext("2d"); g.drawImage(body.ch.partsPic.img, r[0] + r[2] * sx, r[1] + r[3] * sy, 1, 1, 0, 0, 1, 1);
    const d = g.getImageData(0, 0, 1, 1).data;
    if (d[3] > 160) out = [d[0], d[1], d[2]];
  } catch (e) { /* no canvas to look with (or the picture may not be read): the usual colour */ }
  return (got[key] = out);
}
const rgb = (c, lift = 0) => (typeof c === "string" ? c : `rgb(${c.map((x) => Math.round(x + (255 - x) * lift)).join(",")})`);
// Four legs: the mouth on the head picture. hp is the head's pose (QuadBody.headPose); call right after the head is drawn.
export function quadMouth(ctx, body, hp) {
  const ch = body.ch, s = ch.voice, m = MOUTH[ch.id], P = body.P.head;
  if (!s || s.open < 0.02 || !m || !P || ch.life) return;
  ctx.save(); ctx.translate(hp.x, hp.y); ctx.rotate(hp.rot); ctx.scale(body.hs || 1, body.hs || 1);
  mouthShape(ctx, (m[0] - 0.34) * P[2], (m[1] - 0.7) * P[3], m[2] * P[2], s.open);
  ctx.restore();
}
// Frogs: the vocal sac, a pale balloon of throat skin under the chin. Call before the body picture is drawn (in the
// body's own turned space), so only the part that swells out below and in front of the chin shows.
export function frogSac(ctx, body, r) {
  const ch = body.ch, s = ch.voice;
  if (!s || s.sac < 0.02 || !r || !ch.partsPic.ok) return;
  const bw = body.bw, bh = body.bh, rad = bh * 0.21 * Math.sqrt(s.sac), skin = colourAt(body, "throat", r, 0.74, 0.62, [226, 220, 176]);
  const x = bw * (0.8 - 0.5), y = bh * (0.7 - 0.5) + rad * 0.25;
  ctx.save(); ctx.globalAlpha *= 0.94;
  ctx.fillStyle = rgb(skin, 0.3); ctx.beginPath(); ctx.ellipse(x, y, rad * 1.08, rad, 0, 0, TAU); ctx.fill();
  ctx.globalAlpha *= 0.4; ctx.fillStyle = "#fff"; ctx.beginPath(); ctx.ellipse(x + rad * 0.3, y + rad * 0.25, rad * 0.32, rad * 0.2, -0.5, 0, TAU); ctx.fill();
  ctx.restore();
}
// Birds and bats, in the body picture's own space (origin at its middle). Call right after the body picture is drawn.
// A bird's lower beak swings down from its root, showing the dark inside of the mouth; a bat's small mouth opens.
export function flyerMouth(ctx, body) {
  const ch = body.ch, s = ch.voice;
  if (!s || s.open < 0.02 || ch.life || !ch.partsPic.ok) return;
  const bw = body.bw, bh = body.bh, at = (p) => [(p[0] - 0.5) * bw, (p[1] - 0.5) * bh];
  if (body.bat) { const m = MOUTH[ch.id]; if (m) mouthShape(ctx, (m[0] - 0.5) * bw, (m[1] - 0.5) * bh, m[2] * bw, s.open); return; }
  const k = BEAK[ch.id]; if (!k) return;
  const A = at(k.a), B = at(k.b), C = at(k.c), ang = s.open * k.swing, cs = Math.cos(ang), sn = Math.sin(ang);
  const turn = (p) => [A[0] + (p[0] - A[0]) * cs - (p[1] - A[1]) * sn, A[1] + (p[0] - A[0]) * sn + (p[1] - A[1]) * cs];
  const B2 = turn(B), C2 = turn(C), r = body.P.body;
  const tint = colourAt(body, "beak", r, lerp((k.a[0] + k.b[0]) / 2, k.c[0], 0.3), lerp((k.a[1] + k.b[1]) / 2, k.c[1], 0.3), k.tint);
  ctx.save();
  ctx.fillStyle = "#5a1c22"; ctx.beginPath(); ctx.moveTo(A[0], A[1]); ctx.lineTo(C[0], C[1]); ctx.lineTo(C2[0], C2[1]); ctx.closePath(); ctx.fill();   // inside the mouth
  ctx.fillStyle = rgb(tint); ctx.beginPath(); ctx.moveTo(A[0], A[1]); ctx.lineTo(C2[0], C2[1]); ctx.lineTo(B2[0], B2[1]); ctx.closePath(); ctx.fill();   // the lower beak
  ctx.restore();
}

// ---------------------------------------------------------------- the page half: playing the recordings
// Only names made of plain letters, digits, dots, dashes and underscores ever become part of an address.
const cleanName = (s) => String(s || "").split(/[\\/]/).pop().replace(/[^A-Za-z0-9._-]/g, "");
const P = {
  el: null, armed: false, playing: false, timer: 0, requests: [],
  cfg: {
    url: (id) => "sounds/" + cleanName(id) + ".m4a",                                 // the web: sounds/<animal id>.m4a; the iPhone page sets "snd-<animal id>.m4a"
    index: SOUND_INDEX,                                                              // "sounds/index.json"; null: the site has none, or the index is handed over (the iPhone app)
    // The iPhone app: play(ev) asks the app to play the recording and stop() asks it to be quiet. With play set
    // this page never makes an audio element and never plays anything itself. null on the web.
    play: null, stop: null,
    // Sounds never play while the page is hidden. (In the iPhone app the page is only ever shown on screen, and its
    // own idea of being hidden is not trusted there: see scene.js.)
    hidden: () => typeof document !== "undefined" && document.hidden && !window.WF_OWN_STILLNESS,
  },
};
export function voiceConfig(o) { Object.assign(P.cfg, o || {}); }
function soundUrl(id, e) { try { return String(P.cfg.url(id, e) || "") || null; } catch (err) { return null; } }
let silence = null;
// A fraction of a second of silence, to wake the audio element on the first touch.
function silentWav() {
  if (silence) return silence;
  const n = 400, b = new Uint8Array(44 + n), dv = new DataView(b.buffer), put = (o, s) => { for (let i = 0; i < s.length; i++) b[o + i] = s.charCodeAt(i); };
  put(0, "RIFF"); dv.setUint32(4, 36 + n, true); put(8, "WAVEfmt "); dv.setUint32(16, 16, true); dv.setUint16(20, 1, true); dv.setUint16(22, 1, true);
  dv.setUint32(24, 8000, true); dv.setUint32(28, 8000, true); dv.setUint16(32, 1, true); dv.setUint16(34, 8, true); put(36, "data"); dv.setUint32(40, n, true); b.fill(128, 44);
  let s = ""; for (const x of b) s += String.fromCharCode(x);
  return (silence = "data:audio/wav;base64," + btoa(s));
}
function done() { P.playing = false; clearTimeout(P.timer); }
function element() {
  if (!P.el) {
    P.el = new Audio(); P.el.preload = "auto";
    P.el.addEventListener("ended", done); P.el.addEventListener("error", done);
  }
  return P.el;
}
// Stops whatever is playing (the page was hidden, or the sounds were switched off).
export function voiceStop() {
  if (P.cfg.play) { if (P.playing && P.cfg.stop) { try { P.cfg.stop(); } catch (e) { /* nobody to tell */ } } done(); return; }
  try { if (P.el) P.el.pause(); } catch (e) { /* nothing was playing */ } done();
}
// Plays the recording for one engine "voice" event. Never throws; returns true when the sound was started.
// Every request is kept in a short list (window.__wfVoice.requests) so tests can see what was asked for.
export function voicePlay(ev) {
  if (ev && ev.type === "voiceStop") { if (P.cfg.play) voiceStop(); return false; }   // a call was cut short (voiceCalm): the web's own sound plays on, as before
  if (!ev || !ev.sound || !ev.file || (!P.cfg.play && typeof Audio === "undefined")) return false;
  const r = { id: ev.id, why: ev.why, file: ev.file, played: false, skipped: null };
  P.requests.push(r); if (P.requests.length > 50) P.requests.shift();
  if (P.cfg.hidden()) { r.skipped = "hidden"; return false; }
  if (P.playing) { r.skipped = "busy"; return false; }   // one voice at a time, whatever asked for it
  const cap = Math.min(MAX_CALL, ev.seconds > 0 ? ev.seconds : MAX_CALL) * 1000 + 200;
  if (P.cfg.play) {   // the iPhone app plays its own copy of the recording: no audio element here
    try { r.played = !!P.cfg.play(ev); } catch (e) { r.played = false; }
    if (!r.played) { r.skipped = "error"; return false; }
    P.playing = true; clearTimeout(P.timer); P.timer = setTimeout(done, cap);
    return true;
  }
  try {
    const el = element(); el.muted = false; el.volume = 0.9; el.src = ev.file;
    P.playing = true; r.played = true;
    const p = el.play();
    if (p && p.catch) p.catch(() => { r.played = false; r.skipped = "blocked"; done(); });
    clearTimeout(P.timer); P.timer = setTimeout(voiceStop, cap);
  } catch (e) { r.played = false; r.skipped = "error"; done(); }
  return r.played;
}
// A tap with the scene kept still: no movement at all, so the engine is not asked; the sound alone plays.
function soundOnly(world, c, why) {
  const e = entryOf(c.id);
  if (!usable(e) || isOff(world) || c.hidden) return false;
  return voicePlay({ type: "voice", id: c.id, why, sound: true, file: soundUrl(c.id, e), seconds: Math.min(MAX_CALL, e.env.length * ENV_STEP, e.seconds > 0 ? +e.seconds : Infinity) });
}
// A child tapped an animal (after its usual tap reaction). still: the scene is kept still (sound only, nothing
// moves); gentle: reduced motion (the sound, with a much smaller movement).
export function voiceTap(world, id, { still = false, gentle = false } = {}) {
  const c = findChar(world, id); if (!c) return false;
  if (still) return soundOnly(world, c, "tap");
  return voiceCall(world, c.id, { why: "tap", delay: TAP_DELAY, amount: gentle ? GENTLE_AMOUNT : 1 });
}
// The same for anything else that wants an animal to call (the language quizzes): id, or place in the cast.
export function voiceAsk(world, who, { still = false, gentle = false } = {}) {
  const c = findChar(world, who); if (!c) return false;
  if (still) return soundOnly(world, c, "ask");
  return voiceCall(world, c.id, { why: "ask", amount: gentle ? GENTLE_AMOUNT : 1 });
}
// Gives a scene's world what it needs: who plays its events, whether the sounds are switched off, and the speed.
export function voiceScene(world, { off = null, rate = 1 } = {}) {
  world.onVoice = voicePlay; world.voiceOff = off; world.voiceRate = rate > 0 ? rate : 1;
}
let loading = null;
// Fetches the sound index once (the web). Resolves to the index, or null when there is none: never rejects.
export function loadVoiceIndex() {
  if (loading) return loading;
  const url = P.cfg.index;
  loading = INDEX || !url || typeof fetch !== "function" ? Promise.resolve(INDEX)
    : fetch(url).then((r) => (r.ok ? r.json() : null)).then((j) => { if (j && !INDEX) setVoiceIndex(j); return INDEX; }).catch(() => INDEX);
  return loading;
}
// The first touch or key press wakes the audio element (browsers only let a page make sound after one) and
// fetches the index. Until then nothing calls by itself, since nothing could be heard.
function arm() {
  if (P.armed) return; P.armed = true;
  if (!P.cfg.play) try {
    const el = element(); el.muted = true; el.src = silentWav();
    const p = el.play();
    if (p && p.then) p.then(() => { if (!P.playing) el.pause(); el.muted = false; }).catch(() => { el.muted = false; });
  } catch (e) { /* no audio here: the animals still move */ }
  loadVoiceIndex();
}
let wired = false;
// Called once by the page that shows a scene (scene.js). Safe to call again.
export function voiceWire() {
  if (wired || typeof document === "undefined") return; wired = true;
  document.addEventListener("pointerdown", arm, true); document.addEventListener("keydown", arm, true);
  document.addEventListener("visibilitychange", () => { if (P.cfg.hidden()) voiceStop(); });
  // Test hook: the index in use, what has been asked of the audio element, and ways to stand in for both.
  window.__wfVoice = {
    setIndex(index) { setVoiceIndex(index); loading = Promise.resolve(INDEX); return !!INDEX; },
    get index() { return INDEX; }, get requests() { return P.requests.slice(); }, get armed() { return P.armed; }, get playing() { return P.playing; }, get hasElement() { return !!P.el; },
    config: voiceConfig, load: loadVoiceIndex, stop: voiceStop, silence: silentWav, credits: voiceCreditLines, kinds: Object.keys(KIND),
  };
}

// ---------------------------------------------------------------- credits
// One plain line per recording (no links: this is a children's app), in the order of the animals' names:
//   "Golden frog. Recording: A. Person. Licence: CC BY 4.0. Source: xeno-canto."
// A stand-in is marked honestly: "... This is a recording of a close relative: Domestic guinea pig (Cavia porcellus)."
// The index's "note", when there is one, comes last: "... Source: iNaturalist. Wild koala, Millbrook, Victoria."
// A recording that is switched off ("off": true) is not played anywhere, so it is not listed.
export function voiceCreditLines(index = INDEX, nameOf = (id) => id) {
  const sounds = index && index.sounds && typeof index.sounds === "object" ? index.sounds : {};
  const clean = (s) => String(s == null ? "" : s).replace(/\s+/g, " ").trim().replace(/[.]+$/, "");
  return Object.keys(sounds).filter((id) => sounds[id] && typeof sounds[id] === "object" && sounds[id].off !== true).map((id) => {
    const e = sounds[id], bits = [clean(nameOf(id) || id)];
    bits.push("Recording: " + (clean(e.credit) || "recordist not named"));
    if (clean(e.licence)) bits.push("Licence: " + clean(e.licence));
    if (clean(e.source)) bits.push("Source: " + clean(e.source));
    const relative = clean(typeof e.standin === "string" ? e.standin : e.standinName);   // the relative's name, when the index gives one
    if (e.standin || relative) bits.push("This is a recording of a close relative" + (relative ? ": " + relative : ""));
    if (typeof e.note === "string" && clean(e.note)) bits.push(clean(e.note));
    return { id, name: bits[0], text: bits.join(". ") + "." };
  }).sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
}
