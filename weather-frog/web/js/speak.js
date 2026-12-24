// Language Animals: speaking practice. Hear the word, say it, and see a small picture of your own voice.
//
// PRIVACY, WHICH SHAPES EVERYTHING HERE: nothing a child says leaves the device.
//   - The browser's built-in speech-to-text is NEVER used (in most browsers it sends the sound to a cloud service).
//   - The microphone is opened only after a grown-up has turned speaking on in Settings (the "wf-speaking" setting,
//     off by default), and only while the child is saying one word. It is let go the moment the word ends.
//   - The sound is held in memory for "Hear myself", looked at by js/pronounce.js on this device, and dropped.
//     Nothing is written to storage, and this file makes no request of any kind.
//
// WHAT THE CHECK IS: a rhythm check (beats and length), not a check that the sounds were right. See pronounce.js.
import { S, persist } from "./state.js";
import { words as numberWords, randomProblem, TRIES_BEFORE_REST, REST_SECONDS, RESTING, WRONG } from "./gate.js";
import { expected, compare, analyseSamples, picture, RHYTHM_NOTE } from "./pronounce.js";

export { expected, compare, picture, RHYTHM_NOTE };

// Every sentence a child or grown-up can see, in one place.
export const WORDS = {
  hear: "Hear it",
  slow: "Hear it slowly",
  sayIt: "Say it",
  done: "I'm done",
  again: "Try again",
  myself: "Hear myself",
  both: "Hear both",
  listening: "I'm listening. Say it now!",
  thinking: "Thinking…",
  off: "A grown-up can turn on speaking in Settings.",
  noVoice: "This device has no voice for this language. Read it together.",
  denied: "The microphone is turned off for this page. A grown-up can allow it in the browser. You can still listen!",
  unavailable: "Speaking practice needs a microphone, and this device or page cannot use one. You can still listen!",
  privacy: "Your voice is checked on this device and is not saved or sent anywhere.",
  rhythm: RHYTHM_NOTE,
  stars: (n) => `${n} out of 3 stars`,
};

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---------------------------------------------------------------- the grown-up setting

export const SPEAKING_KEY = "wf-speaking";
export const speakingOn = () => S.speaking === true;
/** Turn speaking practice on or off. Call it with true only after a grown-up has passed the check (mountSpeakingSetting does). */
export function setSpeaking(on) {
  S.speaking = on === true;
  persist();
  if (!S.speaking) stopRecording();
  try { window.dispatchEvent(new CustomEvent("wf-speaking", { detail: { on: S.speaking } })); } catch (e) { /* old browser: controls refresh when next drawn */ }
}

// ---------------------------------------------------------------- states, for the screen

export const STATES = ["off", "needsGrownUp", "denied", "ready", "listening", "thinking", "result", "unavailable"];
/** A tiny state holder: machine.state, machine.set(state, detail), machine.on(fn) -> stop listening. fn(state, detail, before). */
export function createMachine(start = "off") {
  const fns = new Set();
  const m = {
    state: start, detail: null,
    set(state, detail = null) {
      if (!STATES.includes(state)) return;
      const before = m.state;
      m.state = state; m.detail = detail;
      fns.forEach((fn) => { try { fn(state, detail, before); } catch (e) { /* one listener must not stop the others */ } });
    },
    on(fn) { fns.add(fn); return () => fns.delete(fn); },
  };
  return m;
}
/** The machine record() reports to when it is not given one. */
export const speakState = createMachine("off");

/** Why the microphone cannot be used here, or "" when it can: "insecure" | "no-microphone-api" | "no-audio". */
export function micProblem() {
  if (typeof window === "undefined" || typeof navigator === "undefined") return "no-microphone-api";
  if (window.isSecureContext === false) return "insecure";
  if (!navigator.mediaDevices || typeof navigator.mediaDevices.getUserMedia !== "function") return "no-microphone-api";
  const AC = window.AudioContext || window.webkitAudioContext;
  if (!AC || typeof AC.prototype.createScriptProcessor !== "function") return "no-audio";
  return "";
}
/** The state a control rests in: "off" until a grown-up turns speaking on, "unavailable" with no microphone, else "ready". */
export const restingState = () => (!speakingOn() ? "off" : micProblem() ? "unavailable" : "ready");

// ---------------------------------------------------------------- the model voice

const tag = (s) => String(s || "").replace(/_/g, "-").toLowerCase().replace(/^iw(-|$)/, "he$1");
const primary = (s) => tag(s).split("-")[0];
let waiting = null, speaking = null;

/** The device's voices, waiting for the browser to load them (they often arrive a moment after the page). */
export function voicesReady() {
  const synth = typeof window !== "undefined" ? window.speechSynthesis : null;
  if (!synth || typeof window.SpeechSynthesisUtterance === "undefined") return Promise.resolve([]);
  let now = [];
  try { now = synth.getVoices() || []; } catch (e) { return Promise.resolve([]); }
  if (now.length) return Promise.resolve(now);
  if (!waiting) {
    waiting = new Promise((resolve) => {
      let done = false, timer = 0;
      const finish = () => {
        if (done) return;
        done = true; clearTimeout(timer);
        try { synth.removeEventListener("voiceschanged", check); } catch (e) { /* no events */ }
        let v = [];
        try { v = synth.getVoices() || []; } catch (e) { /* none */ }
        if (!v.length) waiting = null; // ask again next time: some browsers answer late
        resolve(v);
      };
      const check = () => { try { if ((synth.getVoices() || []).length) finish(); } catch (e) { finish(); } };
      try { synth.addEventListener("voiceschanged", check); } catch (e) { /* no events: the timer below answers */ }
      timer = setTimeout(finish, 2500);
    });
  }
  return waiting;
}

/**
 * The first installed voice that matches the list, in order. "es-MX" needs exactly that; a bare "es" takes any
 * Spanish. Never a voice of another language. Voices that are not on the device (localService false) are passed
 * over, because those send the words to a server to be spoken.
 */
export function pickVoice(installed, wanted) {
  const pool = (installed || []).filter((v) => v && v.lang && v.localService !== false);
  for (const want of wanted || []) {
    const w = tag(want);
    if (!w) continue;
    const hit = pool.find((v) => (w.includes("-") ? tag(v.lang) === w : primary(v.lang) === w));
    if (hit) return hit;
  }
  return null;
}
/** canSay(voices) -> Promise<boolean>: is there a voice for this list? False for Belize Kriol on every device today. */
export const canSay = (voices) => voicesReady().then((all) => !!pickVoice(all, voices));

export function stopSaying() {
  try { if (window.speechSynthesis) window.speechSynthesis.cancel(); } catch (e) { /* no speech */ }
  if (speaking) { const s = speaking; speaking = null; s(false); }
}
/**
 * say(text, voices, { slow = false }) -> Promise<boolean>
 * Speaks text with the first installed voice matching voices (for example ["es-MX", "es-US", "es"]).
 * Resolves true when it was spoken to the end, false when there is no such voice (hide the speaker then), when
 * speech is missing, or when it was stopped. Never speaks with a voice of another language.
 */
export async function say(text, voices, { slow = false } = {}) {
  const line = String(text == null ? "" : text).trim();
  if (!line) return false;
  const voice = pickVoice(await voicesReady(), voices);
  if (!voice) return false;
  stopSaying();
  return new Promise((resolve) => {
    let done = false, timer = 0;
    const finish = (ok) => { if (done) return; done = true; clearTimeout(timer); if (speaking === finish) speaking = null; resolve(ok); };
    try {
      const u = new window.SpeechSynthesisUtterance(line);
      u.voice = voice; u.lang = voice.lang; u.rate = slow ? 0.6 : 0.9; u.pitch = 1;
      u.onend = () => finish(true);
      u.onerror = () => finish(false);
      speaking = finish;
      finish.utterance = u; // kept so the browser does not drop it before it ends
      window.speechSynthesis.speak(u);
      timer = setTimeout(() => finish(true), 6000 + line.length * (slow ? 350 : 200)); // some browsers forget to say "ended"
    } catch (e) { finish(false); }
  });
}

// ---------------------------------------------------------------- the microphone

let recorder = null; // the one recording in progress, if any
const problem = (code, why = "") => Object.assign(new Error(`speak: ${code}${why ? " (" + why + ")" : ""}`), { code });

/** Ends the recording in progress now (the "I'm done" button). Safe to call at any time. */
export function stopRecording() { if (recorder && recorder.finish) recorder.finish(); }

/**
 * record({ maxSeconds = 4, machine = speakState }) -> Promise<{ samples: Float32Array, sampleRate, duration }>
 * Call it from a tap. Listens for one word: stops by itself about 0.8 s after the speaking ends, or at maxSeconds.
 * The microphone is let go before the promise settles. Nothing is stored.
 * Rejects with an Error whose .code is "needsGrownUp" (speaking is off in Settings), "denied" (the browser or the
 * person said no), "unavailable" (no microphone, no audio, or not a secure page) or "busy"; the machine is put in
 * the state of the same name ("busy" leaves it alone). On success the machine goes listening -> thinking, and the
 * caller sets "result" (or "ready") when it has shown something.
 */
export async function record({ maxSeconds = 4, machine = speakState } = {}) {
  if (!speakingOn()) { machine.set("needsGrownUp"); throw problem("needsGrownUp"); }
  const why = micProblem();
  if (why) { machine.set("unavailable", why); throw problem("unavailable", why); }
  if (recorder) throw problem("busy");
  const mine = recorder = { finish: null };
  const AC = window.AudioContext || window.webkitAudioContext;
  const chunks = [];
  let ctx = null, stream = null, source = null, proc = null, sink = null, timer = 0, total = 0, rate = 0;
  try {
    ctx = new AC(); // made in the tap itself, so phones let it run
    const awake = ctx.state === "suspended" && ctx.resume ? ctx.resume().catch(() => {}) : null;
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    } catch (e) {
      const no = e && /NotAllowed|PermissionDenied|Security/.test(e.name || "");
      machine.set(no ? "denied" : "unavailable", e && e.name);
      throw problem(no ? "denied" : "unavailable", e && e.name);
    }
    await awake;
    rate = ctx.sampleRate;
    const limit = Math.round(Math.min(10, Math.max(0.5, Number(maxSeconds) || 4)) * rate);
    source = ctx.createMediaStreamSource(stream);
    proc = ctx.createScriptProcessor(2048, 1, 1);
    sink = ctx.createGain(); sink.gain.value = 0; // the microphone is never played out loud
    machine.set("listening");
    await new Promise((resolve) => {
      let done = false, quietest = Infinity, loud = 0, quiet = 0, begun = false;
      const finish = () => { if (done) return; done = true; resolve(); };
      mine.finish = finish;
      proc.onaudioprocess = (ev) => {
        if (done) return;
        const block = new Float32Array(ev.inputBuffer.getChannelData(0));
        chunks.push(block); total += block.length;
        let sum = 0;
        for (let i = 0; i < block.length; i++) sum += block[i] * block[i];
        const rms = Math.sqrt(sum / block.length), secs = block.length / rate;
        if (rms < quietest) quietest = rms;
        if (rms > Math.max(0.015, quietest * 4)) { loud += secs; quiet = 0; if (loud >= 0.08) begun = true; } else quiet += secs;
        if ((begun && quiet >= 0.8) || total >= limit) finish(); // quiet after speaking, or time is up
      };
      source.connect(proc); proc.connect(sink); sink.connect(ctx.destination);
      timer = setTimeout(finish, (limit / rate + 1.5) * 1000); // in case the device never sends any sound
    });
  } catch (e) {
    if (!e || !e.code) { machine.set("unavailable", e && e.name); throw problem("unavailable", e && e.name); }
    throw e;
  } finally {
    // Let the microphone go straight away, whatever happened.
    clearTimeout(timer);
    try { if (proc) { proc.onaudioprocess = null; proc.disconnect(); } } catch (e) { /* already gone */ }
    try { if (source) source.disconnect(); } catch (e) { /* already gone */ }
    try { if (sink) sink.disconnect(); } catch (e) { /* already gone */ }
    try { if (stream) stream.getTracks().forEach((t) => t.stop()); } catch (e) { /* already gone */ }
    try { if (ctx && ctx.state !== "closed") ctx.close().catch(() => {}); } catch (e) { /* already gone */ }
    if (recorder === mine) recorder = null;
  }
  const limit = Math.round(Math.min(10, Math.max(0.5, Number(maxSeconds) || 4)) * rate);
  const samples = new Float32Array(Math.min(total, limit));
  let at = 0;
  for (const c of chunks) { if (at >= samples.length) break; const part = c.length > samples.length - at ? c.subarray(0, samples.length - at) : c; samples.set(part, at); at += part.length; }
  machine.set("thinking");
  return { samples, sampleRate: rate, duration: rate ? samples.length / rate : 0 };
}

/** analyse(recording) -> see analyseSamples in pronounce.js: loudness every 10 ms, stretches of sound, beats, length, pitch. */
export const analyse = (recording) => analyseSamples(recording && recording.samples, recording && recording.sampleRate);

// ---------------------------------------------------------------- playing the child's own voice back

let playing = null;
export function stopPlayBack() { if (playing) { const p = playing; playing = null; p(); } }
/** playBack(recording) -> Promise<boolean>: plays the recording through the speaker (made a little louder if it was quiet). */
export function playBack(recording) {
  stopPlayBack();
  return new Promise((resolve) => {
    const AC = typeof window !== "undefined" && (window.AudioContext || window.webkitAudioContext);
    if (!AC || !recording || !recording.samples || !recording.samples.length || !recording.sampleRate) { resolve(false); return; }
    let ctx = null, src = null, done = false, timer = 0;
    const finish = (ok) => {
      if (done) return;
      done = true; clearTimeout(timer);
      if (playing === stop) playing = null;
      try { if (src) src.onended = null; } catch (e) { /* gone */ }
      try { if (ctx) ctx.close().catch(() => {}); } catch (e) { /* gone */ }
      resolve(ok);
    };
    const stop = () => { try { if (src) src.stop(); } catch (e) { /* not started */ } finish(false); };
    try {
      ctx = new AC();
      const buffer = ctx.createBuffer(1, recording.samples.length, recording.sampleRate);
      buffer.getChannelData(0).set(recording.samples);
      let top = 0;
      for (let i = 0; i < recording.samples.length; i++) { const v = Math.abs(recording.samples[i]); if (v > top) top = v; }
      const gain = ctx.createGain();
      gain.gain.value = top > 0.001 ? Math.min(6, Math.max(1, 0.7 / top)) : 1;
      src = ctx.createBufferSource(); src.buffer = buffer;
      src.connect(gain); gain.connect(ctx.destination);
      src.onended = () => finish(true);
      playing = stop;
      if (ctx.state === "suspended" && ctx.resume) ctx.resume().catch(() => {});
      src.start();
      timer = setTimeout(() => finish(true), (recording.samples.length / recording.sampleRate + 1.5) * 1000);
    } catch (e) { finish(false); }
  });
}
/** listenBoth(text, voices, recording, { slow }) -> Promise<boolean>: the model voice, a short pause, then the child's recording. */
export async function listenBoth(text, voices, recording, { slow = false } = {}) {
  await say(text, voices, { slow });
  await sleep(250);
  return playBack(recording);
}

// ---------------------------------------------------------------- the picture, on a canvas

const still = () => {
  try { return document.documentElement.classList.contains("calm") || window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) { return true; }
};
/**
 * drawPicture(canvas, data) draws picture() data: the loudness line, the pitch line, the beats that were heard and
 * the word's beats as dots underneath. It sweeps in from the left over about a third of a second, or appears at
 * once when the device asks for less motion or the app's "Keep the scene still" is on. Returns a function that
 * stops the sweep.
 */
export function drawPicture(canvas, data) {
  const g = canvas && canvas.getContext ? canvas.getContext("2d") : null;
  if (!g || !data) return () => {};
  const css = getComputedStyle(canvas), col = (name, fallback) => (css.getPropertyValue(name) || "").trim() || fallback;
  const ink = col("--speak-line", "#0f7a6b"), tune = col("--speak-pitch", "#b45309"), dot = col("--speak-beat", "#5c5c63"), rule = col("--speak-rule", "#e3e3e8");
  const ratio = Math.min(3, window.devicePixelRatio || 1), W = Math.max(200, canvas.clientWidth || 280), H = Math.max(90, canvas.clientHeight || 120);
  canvas.width = Math.round(W * ratio); canvas.height = Math.round(H * ratio);
  const pad = 10, base = H - 26, topY = 10, X = (x) => pad + x * (W - 2 * pad), Y = (y) => base - y * (base - topY);
  const path = (pts, fy) => { g.beginPath(); pts.forEach((p, i) => (i ? g.lineTo(X(p.x), fy(p.y)) : g.moveTo(X(p.x), fy(p.y)))); };
  const paint = (shown) => {
    g.setTransform(ratio, 0, 0, ratio, 0, 0);
    g.clearRect(0, 0, W, H);
    g.lineCap = "round"; g.lineJoin = "round";
    g.strokeStyle = rule; g.lineWidth = 1; g.beginPath(); g.moveTo(pad, base + 0.5); g.lineTo(W - pad, base + 0.5); g.stroke();
    if (!data.empty) {
      g.save(); g.beginPath(); g.rect(0, 0, pad + shown * (W - 2 * pad) + 2, base + 1); g.clip();
      // the loudness line, softly filled underneath
      path(data.line, Y); g.lineTo(X(data.line[data.line.length - 1].x), base); g.lineTo(X(data.line[0].x), base); g.closePath();
      g.globalAlpha = 0.18; g.fillStyle = ink; g.fill(); g.globalAlpha = 1;
      path(data.line, Y); g.strokeStyle = ink; g.lineWidth = 3; g.stroke();
      // how the voice went up and down, as a dashed line across the upper part
      g.strokeStyle = tune; g.lineWidth = 2; g.setLineDash([2, 5]);
      data.pitch.forEach((run) => { if (run.length > 1) { path(run, (y) => topY + (1 - y) * (base - topY) * 0.6); g.stroke(); } });
      g.setLineDash([]);
      // the beats that were heard: a ring on each top
      data.peaks.forEach((p) => { g.beginPath(); g.arc(X(p.x), Y(p.y), 5, 0, Math.PI * 2); g.fillStyle = "#fff"; g.fill(); g.strokeStyle = ink; g.lineWidth = 2.5; g.stroke(); });
      g.restore();
    }
    // the word's own beats, as dots under the line (a bigger dot for the strong beat when it is known)
    data.beats.forEach((b) => { g.beginPath(); g.arc(X(b.x), base + 13, b.stressed ? 7 : 4.5, 0, Math.PI * 2); g.fillStyle = dot; g.fill(); });
  };
  if (still() || data.empty || typeof requestAnimationFrame !== "function") { paint(1); return () => {}; }
  let frame = 0, id = 0, stopped = false;
  const FRAMES = 22; // counted in frames, not clock time
  const step = () => { if (stopped) return; frame++; paint(Math.min(1, frame / FRAMES)); if (frame < FRAMES) id = requestAnimationFrame(step); };
  paint(0); id = requestAnimationFrame(step);
  return () => { stopped = true; cancelAnimationFrame(id); paint(1); };
}

// ---------------------------------------------------------------- the ready-made control

const ICON = {
  hear: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" fill="currentColor"/><path d="M15 9a4.2 4.2 0 0 1 0 6M17.6 6.4a8 8 0 0 1 0 11.2" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>',
  slow: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 16.5h13.5a4.5 4.5 0 1 0-4.5-4.5v4.5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/><path d="M18 8.5 19.5 5M20 9.5l2.5-2" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/><circle cx="16.5" cy="12" r="1.3" fill="currentColor"/></svg>',
  mic: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3" fill="currentColor"/><path d="M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21M8.5 21h7" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>',
  stop: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2.5" fill="currentColor"/></svg>',
  me: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5.5v13l10-6.5z" fill="currentColor"/></svg>',
  both: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 6v12l7-6zM13 6v12l7-6z" fill="currentColor"/></svg>',
  again: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 12a7 7 0 1 1-2.2-5.1M19 4v4.5h-4.5" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>',
};
const STAR = "M12 2.6l2.9 5.9 6.5.9-4.7 4.6 1.1 6.5L12 17.4l-5.8 3.1 1.1-6.5L2.6 9.4l6.5-.9z";
const starsHTML = (n) => `<span class="speak-stars" role="img" aria-label="${esc(WORDS.stars(n))}">${[1, 2, 3].map((k) =>
  `<svg viewBox="0 0 24 24" aria-hidden="true" class="${k <= n ? "on" : ""}"><path d="${STAR}"/></svg>`).join("")}</span>`;
const button = (cls, icon, label) => `<button type="button" class="speak-btn ${cls}">${ICON[icon]}<span>${esc(label)}</span></button>`;

/**
 * mountSpeakControl(container, { text, tr, say, languageCode, voices, dir, maxSeconds, showText }) -> control
 *   text          the word or sentence in the language being learned
 *   tr            its romanised form, when the word list has one (Hebrew, Russian)
 *   say           the word list's "say it like this" guide ("la RA-na"), shown under the word and used to count beats
 *   languageCode  "es", "pt", "fr", "it", "ru", "he", "bzj"
 *   voices        voice tags to try, in order (the language file's language.voices). Voices of another language are ignored.
 *   dir           "rtl" for Hebrew
 *   maxSeconds    longest recording, 4 by default
 *   showText      false to leave the word itself out (when the screen already shows it just above)
 * Draws: Hear it, Hear it slowly, Say it; then the stars, kind words, the picture, Hear myself, Hear both, Try again.
 * With speaking off (the default) it shows only the hear buttons and a small note for grown-ups.
 * control = { el, machine, state(), refresh(), destroy() }. machine.on(fn) reports every change of state.
 */
export function mountSpeakControl(container, opts = {}) {
  const text = String(opts.text == null ? "" : opts.text), code = primary(opts.languageCode), dir = opts.dir === "rtl" ? "rtl" : "ltr";
  // Only voices of this very language: a list that names another language by mistake is not followed.
  const voices = (Array.isArray(opts.voices) ? opts.voices : []).filter((v) => primary(v) === code);
  const guide = typeof opts.say === "string" ? opts.say : "";
  const want = expected(text, code, { tr: typeof opts.tr === "string" ? opts.tr : "", say: guide });
  const machine = createMachine(restingState());
  let recording = null, result = null, stopDraw = () => {}, alive = true, hasVoice = false, voiceKnown = false;

  const el = document.createElement("div");
  el.className = "speak";
  el.innerHTML =
    (opts.showText === false ? "" : `<p class="speak-word"><span class="speak-text" lang="${esc(code)}" dir="${dir}">${esc(text)}</span>` +
      (opts.tr ? `<span class="speak-tr">${esc(opts.tr)}</span>` : "") + (guide ? `<span class="speak-guide"><span class="sr">Say it like this: </span>${esc(guide)}</span>` : "") + `</p>`) +
    `<div class="speak-btns">${button("speak-hear", "hear", WORDS.hear)}${button("speak-slow", "slow", WORDS.slow)}${button("speak-mic", "mic", WORDS.sayIt)}</div>` +
    `<p class="speak-status" role="status" aria-live="polite"></p>` +
    `<div class="speak-result" hidden><div class="speak-starsrow"></div><canvas class="speak-pic" role="img" aria-label=""></canvas>` +
    `<div class="speak-btns speak-after">${button("speak-me", "me", WORDS.myself)}${button("speak-both", "both", WORDS.both)}${button("speak-again", "again", WORDS.again)}</div></div>` +
    `<p class="speak-note"></p>`;
  const q = (s) => el.querySelector(s);
  const hear = q(".speak-hear"), slow = q(".speak-slow"), mic = q(".speak-mic"), status = q(".speak-status"), box = q(".speak-result"),
    note = q(".speak-note"), canvas = q(".speak-pic"), both = q(".speak-both");
  // The hear buttons name the word for people who do not see it, in its own language.
  [hear, slow, both].forEach((b) => b.insertAdjacentHTML("beforeend", `<span class="sr">: </span><span class="sr" lang="${esc(code)}" dir="${dir}">${esc(text)}</span>`));

  const speakIt = (o) => (typeof opts.say === "function" ? Promise.resolve(opts.say(text, o)).then((ok) => ok !== false) : say(text, voices, o));
  const quiet = () => { stopSaying(); stopPlayBack(); };

  function draw() {
    if (!alive) return;
    const s = machine.state, on = s !== "off" && s !== "needsGrownUp" && s !== "unavailable";
    el.dataset.state = s;
    hear.hidden = slow.hidden = !hasVoice;
    both.hidden = !hasVoice;
    mic.hidden = !on;
    mic.classList.toggle("is-listening", s === "listening");
    mic.disabled = s === "thinking";
    mic.innerHTML = (s === "listening" ? ICON.stop : ICON.mic) + `<span>${esc(s === "listening" ? WORDS.done : WORDS.sayIt)}</span>`;
    box.hidden = !(s === "result" && result);
    const line = s === "listening" ? WORDS.listening : s === "thinking" ? WORDS.thinking : s === "denied" ? WORDS.denied
      : s === "unavailable" ? WORDS.unavailable : s === "result" && result ? result.notes.join(" ") : voiceKnown && !hasVoice ? WORDS.noVoice : "";
    if (status.textContent !== line) status.textContent = line;
    status.hidden = !line;
    note.textContent = s === "off" || s === "needsGrownUp" ? WORDS.off : on ? `${WORDS.privacy} ${WORDS.rhythm}` : "";
    note.hidden = !note.textContent;
  }
  function showResult() {
    q(".speak-starsrow").innerHTML = starsHTML(result.stars);
    box.hidden = false; // shown first, so the canvas has a size to draw at
    const data = picture(want, result.analysis);
    canvas.hidden = data.empty;
    q(".speak-me").hidden = !result.spoke;
    canvas.setAttribute("aria-label", data.label);
    stopDraw(); stopDraw = data.empty ? () => {} : drawPicture(canvas, data);
  }
  async function listen() {
    if (machine.state === "listening") { stopRecording(); return; }
    if (machine.state === "thinking") return;
    quiet(); stopDraw(); recording = null; result = null;
    try {
      const rec = await record({ maxSeconds: opts.maxSeconds || 4, machine });
      if (!alive) return;
      if (!speakingOn()) { machine.set("off"); return; } // a grown-up turned speaking off meanwhile: the sound is dropped
      const analysis = analyse(rec);
      recording = rec;
      result = { ...compare(want, analysis), analysis };
      machine.set("result", result);
      showResult(); draw();
    } catch (e) { /* the machine already says why (denied, unavailable, needsGrownUp); the words on screen stay kind */ }
  }
  const onClick = (ev) => {
    const b = ev.target.closest && ev.target.closest("button");
    if (!b || !el.contains(b)) return;
    if (b === hear || b === slow) { stopPlayBack(); speakIt({ slow: b === slow }); return; }
    if (b === mic || b.classList.contains("speak-again")) { listen(); if (b !== mic) mic.focus(); return; }
    if (b.classList.contains("speak-me")) { stopSaying(); playBack(recording); return; }
    if (b === both) { stopPlayBack(); speakIt({}).then(() => sleep(250)).then(() => alive && playBack(recording)); }
  };
  const refresh = () => {
    if (!alive) return;
    if (machine.state !== "listening" && machine.state !== "thinking" && machine.state !== "result") machine.set(restingState()); else if (!speakingOn()) { recording = null; result = null; machine.set("off"); }
    draw();
  };
  const onVoices = () => { if (typeof opts.say === "function") { hasVoice = voiceKnown = true; draw(); return; } canSay(voices).then((ok) => { hasVoice = ok; voiceKnown = true; draw(); }); };

  el.addEventListener("click", onClick);
  const stopState = machine.on(draw);
  window.addEventListener("wf-speaking", refresh);
  try { if (window.speechSynthesis && window.speechSynthesis.addEventListener) window.speechSynthesis.addEventListener("voiceschanged", onVoices); } catch (e) { /* no speech */ }
  container.appendChild(el);
  draw(); onVoices();

  return {
    el, machine, expected: want,
    state: () => machine.state,
    refresh,
    /** Take the control away: stops any sound, lets the microphone go, forgets the recording. */
    destroy() {
      if (!alive) return;
      alive = false;
      if (machine.state === "listening") stopRecording();
      quiet(); stopDraw(); stopState(); recording = null; result = null;
      el.removeEventListener("click", onClick);
      window.removeEventListener("wf-speaking", refresh);
      try { if (window.speechSynthesis && window.speechSynthesis.removeEventListener) window.speechSynthesis.removeEventListener("voiceschanged", onVoices); } catch (e) { /* no speech */ }
      el.remove();
    },
  };
}

// ---------------------------------------------------------------- the switch in Settings, behind the grown-up check

/**
 * mountSpeakingSetting(container) draws the Settings row "Speaking practice" with a switch. Turning it ON first asks
 * the same kind of question as the app's "Ask a grown-up" check (a multiplication written in words, three tries,
 * then a rest). Turning it off needs no question. Called by itself for <div id="speakSetting"> when this file loads.
 */
export function mountSpeakingSetting(container) {
  if (!container || container.dataset.speakMounted) return;
  container.dataset.speakMounted = "1";
  let a = 23, b = 7, misses = 0, restUntil = 0, restTimer = 0;
  container.innerHTML =
    `<div class="group speak-setting"><label class="row"><span class="grow">Speaking practice<small>Lets a child say the words in Language Animals, using the microphone. ${esc(WORDS.privacy)}</small></span>` +
    `<input type="checkbox" id="speakingSwitch" class="switch" role="switch"></label>` +
    `<form class="row col speak-gate" id="speakGate" novalidate hidden><label for="speakGateAnswer" class="speakgateq">Grown-ups: what is <span id="speakGateQ"></span>?</label>` +
    `<input id="speakGateAnswer" type="text" inputmode="numeric" autocomplete="off" enterkeyhint="go" aria-describedby="speakGateMsg">` +
    `<p id="speakGateMsg" class="gatemsg" role="alert"></p>` +
    `<div class="gatebtns"><button type="submit" class="btn" id="speakGateGo">Turn on speaking</button><button type="button" class="btn alt" id="speakGateCancel">Not now</button></div></form></div>` +
    `<p class="groupfoot">${esc(WORDS.rhythm)} The browser will also ask before it uses the microphone.</p>`;
  const $ = (id) => container.querySelector("#" + id);
  const sw = $("speakingSwitch"), form = $("speakGate"), answer = $("speakGateAnswer"), msg = $("speakGateMsg"), go = $("speakGateGo");
  const resting = () => restUntil > Date.now();
  const ask = () => { [a, b] = randomProblem(); $("speakGateQ").textContent = `${numberWords(a)} times ${numberWords(b)}`; };
  const close = () => { form.hidden = true; answer.value = ""; if (!resting()) msg.textContent = ""; answer.removeAttribute("aria-invalid"); };
  const sync = () => { sw.checked = speakingOn(); };
  sw.addEventListener("change", () => {
    if (!sw.checked) { close(); setSpeaking(false); return; }
    sw.checked = false; // stays off until a grown-up answers
    ask(); form.hidden = false; go.disabled = resting(); if (resting()) msg.textContent = RESTING;
    answer.focus();
  });
  form.addEventListener("submit", (e) => {
    e.preventDefault();
    if (resting()) { answer.value = ""; msg.textContent = RESTING; return; }
    const v = answer.value.trim();
    if (/^\d+$/.test(v) && Number(v) === a * b) { misses = 0; close(); setSpeaking(true); sync(); sw.focus(); return; }
    misses += 1; msg.textContent = WRONG; answer.setAttribute("aria-invalid", "true"); ask(); answer.value = "";
    if (misses >= TRIES_BEFORE_REST) {
      misses = 0; restUntil = Date.now() + REST_SECONDS * 1000; go.disabled = true; msg.textContent = RESTING;
      clearTimeout(restTimer);
      restTimer = setTimeout(() => { restUntil = 0; go.disabled = false; if (msg.textContent === RESTING) { msg.textContent = ""; answer.removeAttribute("aria-invalid"); } }, REST_SECONDS * 1000);
    }
    answer.focus();
  });
  $("speakGateCancel").addEventListener("click", () => { close(); sw.focus(); });
  window.addEventListener("wf-speaking", sync);
  sync();
}

if (typeof document !== "undefined") {
  const place = () => mountSpeakingSetting(document.getElementById("speakSetting"));
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", place); else place();
}
