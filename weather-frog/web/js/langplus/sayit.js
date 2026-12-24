// Language Animals "plus", game 4: Say It (the speaking ladder).
//
// One word or short sentence at a time, in small steps (the lily pads):
//   1 listen          hear it, see the picture and the word
//   2 shadow          hear it slowly and say it along with the animal
//   3 alone           say it alone after a beep
//   4 name            see only the picture and name it (left out for a word with no picture)
// Which steps are shown follows what the device can do right now:
//   a voice, microphone "asr"      listen, shadow, alone, name     the device listens for the word: 0 to 3 stars
//   a voice, microphone "compare"  listen, shadow, alone, name     record, hear the animal, hear me, "Does it sound alike?"
//   a voice, microphone off        listen, shadow, aloud           "Say it out loud!" and "I said it"; nothing is recorded
//   no voice (Belize Kriol)        guide, record                   read the sound guide with a grown-up, record, hear yourself
//   no voice, microphone off       guide, aloud
// The microphone is only ever used through ctx.speech, which stays "off" until a grown-up turns it on in the
// grown-up area. This file does no recognising and no recording of its own, and never shows what the device
// thought it heard. A try is saved only as a number of stars, through store.recordSpeak. Steps that are only
// listened to are saved as "seen". Skipping saves nothing. There is no way to fail: every try earns kind words.
import { h, runRounds, wordBlock, speaker } from "./runner.js";

export const MAX_TRIES = 3;   // tries on each speaking step; the best one is shown
export const QUEUE_SIZE = 5;  // words in one sitting
export const FEEDBACK = {
  3: "The animal understood you!",
  2: "So close. Listen once more.",
  1: "I heard you! Let's listen again.",
  0: "I didn't catch that. Try a bit louder?",
};
export const HEARD_YOU = "I heard you!";
export const GROWN_UP_NOTE = "Grown-ups: the microphone can be turned on in the grown-up area.";
export const MIC_GONE_NOTE = "The microphone is not available just now. A grown-up can check it in the grown-up area.";
const STEP_NAMES = { listen: "listen", shadow: "say it along", alone: "say it alone", name: "name the picture", guide: "read the sound guide", record: "say it and hear yourself", aloud: "say it out loud" };
const MIC_SVG = `<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V21M8.5 21h7"/></svg>`;

let beepOn = true, beepCtx = null;
/** For tests: no beep (and no wait for it). */
export function _noBeep() { beepOn = false; }
// A short beep made here in code (no sound file). It ends before the microphone opens.
function beep() {
  if (!beepOn) return Promise.resolve();
  return new Promise((resolve) => {
    let done = false;
    const finish = () => { if (!done) { done = true; resolve(); } };
    try {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return finish();
      beepCtx = beepCtx || new AC();
      const o = beepCtx.createOscillator(), g = beepCtx.createGain();
      o.type = "sine"; o.frequency.value = 880; g.gain.value = 0.08;
      o.connect(g); g.connect(beepCtx.destination);
      o.onended = finish;
      o.start(); o.stop(beepCtx.currentTime + 0.15);
      setTimeout(finish, 320); // a browser that keeps sound asleep must not hold the child up
    } catch (e) { finish(); }
  });
}

function ensureCss() {
  try {
    if (document.getElementById("lpSayItCss")) return;
    const link = document.createElement("link");
    link.id = "lpSayItCss"; link.rel = "stylesheet"; link.href = "css/langplus-sayit.css";
    document.head.appendChild(link);
  } catch (e) { /* the game still works unstyled */ }
}

/** speechMode(ctx) -> "asr" | "compare" | "off". "off" when there is no speaking helper or a grown-up has not turned the microphone on. */
export function speechMode(ctx) {
  try {
    const m = ctx.speech ? ctx.speech.mode() : "off";
    return m === "asr" || m === "compare" ? m : "off";
  } catch (e) { return "off"; }
}

/** stepsFor(ctx, key) -> the steps for this word on this device, in order (see the table at the top). */
export function stepsFor(ctx, key) {
  const it = ctx.get(key), mode = speechMode(ctx);
  if (!ctx.hasVoice) return ["guide", mode === "off" ? "aloud" : "record"];
  if (mode === "off") return ["listen", "shadow", "aloud"];
  return it && it.icon ? ["listen", "shadow", "alone", "name"] : ["listen", "shadow", "alone"];
}

/**
 * queue(ctx, { now, limit = 5 }) -> keys to practise saying: words, animals and weather sentences that are a
 * sprout or more (box 2 and up). Those ready for review come first (longest waiting first), then the best known.
 */
export function queue(ctx, { now, limit = QUEUE_SIZE } = {}) {
  const boxes = new Map();
  const all = ["w", "a", "m"].flatMap((kind) => ctx.keys(kind)).filter((k) => {
    const it = ctx.get(k);
    if (!it || !it.t) return false;
    let b = 0; try { b = ctx.store.item(ctx.code, k).b; } catch (e) { b = 0; }
    boxes.set(k, b);
    return b >= 2;
  });
  let ready = [];
  try { ready = ctx.store.due(ctx.code, all, { now }); } catch (e) { ready = []; }
  const first = new Set(ready);
  const rest = all.map((k, i) => ({ k, i, b: boxes.get(k) })).filter((x) => !first.has(x.k))
    .sort((x, y) => y.b - x.b || x.i - y.i).map((x) => x.k);
  return ready.concat(rest).slice(0, Math.max(0, limit));
}

const starCount = (v) => Math.max(0, Math.min(3, Math.floor(Number(v) || 0)));

/**
 * sayRound(ctx, key) -> round or null. The whole ladder for one word, as one round for the runner. The runner
 * does not save it (record: false): the steps save themselves ("seen" for listening, stars for speaking).
 */
export function sayRound(ctx, key) {
  const it = ctx.get(key);
  if (!it || !it.t) return null;
  return {
    key, skill: "s", kind: "sayit", record: false, peek: it.en,
    mount(el, api) {
      ensureCss();
      let steps = stepsFor(ctx, key), at = 0, dead = false, turn = 0;
      let tries = 0, best = -1, busy = false, micNote = "";
      const pads = h("ol", { class: "si-pads", dir: "ltr" });
      const body = h("div", { class: "si-body" });
      const says = h("p", { class: "si-says", role: "status", "aria-live": "polite" });
      const root = h("div", { class: "si-round", "data-lp-key": key }, pads, body, says);
      el.appendChild(root);

      const line = (name) => { const p = ctx.plus && ctx.plus.prompts ? ctx.plus.prompts[name] : null; return p && p.t ? p : null; };
      const cue = (name) => { const p = line(name); return p ? h("p", { class: "si-cue" }, ctx.text(p.t)) : null; };
      const btn = (label, name, fn, quiet) => h("button", { type: "button", class: "lp-next" + (quiet ? " lp-quiet" : ""), "data-si": name, onclick: fn }, label);
      const seen = () => { try { ctx.store.record(ctx.code, key, { result: "seen" }); } catch (e) { /* saving must not stop the game */ } };
      const quiet = () => { try { ctx.stopSaying(); } catch (e) { /* no speech */ } };
      const micOff = () => { try { if (ctx.speech) ctx.speech.stop(); } catch (e) { /* ignore */ } };
      const friend = () => {
        const who = (ctx.animalsToday || [])[0];
        if (!who) return null;
        const pic = ctx.picture("animal:" + who, 64);
        pic.classList.add(ctx.reduceMotion ? "lp-fadein" : "lp-hop");
        return h("div", { class: "si-friend" }, pic);
      };

      function drawPads() {
        pads.textContent = "";
        steps.forEach((s, i) => pads.appendChild(h("li", { class: "si-pad" + (i < at ? " is-done" : i === at ? " is-now" : ""), "aria-hidden": "true" }, i < at ? "✓" : String(i + 1))));
        pads.setAttribute("role", "img");
        pads.setAttribute("aria-label", `Step ${Math.min(at + 1, steps.length)} of ${steps.length}: ${STEP_NAMES[steps[at]] || ""}`);
      }
      // On to the next lily pad. Nothing is saved here: a step saves for itself before it calls this.
      function go() {
        if (dead) return;
        turn++; busy = false;
        quiet(); micOff();
        at++;
        if (at >= steps.length) { api.answer("seen"); return; }
        draw(true);
      }

      function draw(focus) {
        const step = steps[at];
        tries = 0; best = -1; busy = false;
        body.textContent = ""; says.textContent = "";
        root.setAttribute("data-si-step", step);
        drawPads();
        const ask = h("p", { class: "lp-ask", tabindex: "-1" });
        body.appendChild(ask);
        if (step === "listen") {
          ask.textContent = "Listen.";
          body.append(...[cue("listen"), ctx.picture(key, 140), wordBlock(ctx, key, { size: "big", guide: true }),
            h("div", { class: "lp-row" }, speaker(ctx, key)),
            btn("Next", "next", () => { seen(); go(); })].filter(Boolean));
          api.setReplay((o) => ctx.say(key, o));
          ctx.say(key);
        } else if (step === "shadow") {
          ask.textContent = "Now slowly. Say it along with the animal!";
          body.append(...[cue("slowly"), friend(), wordBlock(ctx, key, { size: "big", guide: true }),
            h("div", { class: "lp-row" }, speaker(ctx, key, { slow: true })),
            btn("Next", "next", () => { seen(); go(); }), btn("Skip", "skip", go, true)].filter(Boolean));
          api.setReplay((o) => ctx.say(key, o));
          const mine = turn, lead = line("slowly");
          Promise.resolve(lead ? ctx.say(lead.t) : null).catch(() => {}).then(() => { if (!dead && mine === turn) ctx.say(key, { slow: true }); });
        } else if (step === "guide") {
          ask.textContent = "Read the sound guide with a grown-up.";
          body.append(...[ctx.picture(key, 140), wordBlock(ctx, key, { size: "big" }),
            it.say ? h("p", { class: "lp-guidebig" }, h("span", { class: "sr", text: "Say it like this: " }), it.say) : null,
            btn("Next", "next", () => { seen(); go(); })].filter(Boolean));
          api.setReplay(null);
        } else if (step === "aloud") {
          ask.textContent = "Say it out loud!";
          body.append(...[cue("yourTurn"), ctx.picture(key, 120), wordBlock(ctx, key, { size: "big", guide: true }),
            ctx.hasVoice ? h("div", { class: "lp-row" }, speaker(ctx, key)) : null,
            btn("I said it", "said", () => { seen(); go(); }), btn("Skip", "skip", go, true),
            h("p", { class: "la-note si-grown", text: micNote || GROWN_UP_NOTE })].filter(Boolean));
          api.setReplay(ctx.hasVoice ? (o) => ctx.say(key, o) : null);
        } else speakStep(step, ask);
        if (focus) { try { ask.focus(); } catch (e) { /* ignore */ } }
      }

      // Steps 3 and 4 (and "record" where there is no voice): the microphone, up to three tries, the best one shown.
      function speakStep(step, ask) {
        const voice = ctx.hasVoice, naming = step === "name";
        ask.textContent = naming ? "What is it? Say its name after the beep." : step === "record" ? "Now you say it. Tap the microphone and wait for the beep." : "Your turn! Say it alone after the beep.";
        const word = wordBlock(ctx, key, { size: "big", guide: !voice || step === "record" });
        word.hidden = naming; // only the picture, until the first try
        const ring = h("span", { class: "si-ring", "aria-hidden": "true" });
        const micLabel = h("span", { class: "si-miclabel", text: "Tap to talk" });
        const mic = h("button", { type: "button", class: "si-mic", "data-si": "mic", "aria-pressed": "false", onclick: () => listen() });
        mic.innerHTML = MIC_SVG; mic.prepend(ring); mic.appendChild(micLabel);
        const stars = h("p", { class: "si-stars", hidden: true, "data-si-stars": "" });
        const after = h("div", { class: "si-after", hidden: true });
        const skip = btn("Skip", "skip", go, true);
        body.append(...[cue("yourTurn"), ctx.picture(key, 140), word, mic, stars, after, skip].filter(Boolean));
        api.setReplay(naming ? null : (o) => ctx.say(key, o));

        const listening = (on) => {
          mic.classList.toggle("is-listening", on);
          mic.setAttribute("aria-pressed", String(on));
          micLabel.textContent = on ? "Listening. Tap to stop" : tries ? "Try again" : "Tap to talk";
          if (on) says.textContent = "Listening";
        };
        async function listen() {
          if (dead) return;
          if (busy) { micOff(); return; }          // a second tap ends the listening early
          if (tries >= MAX_TRIES || !ctx.speech) return;
          const mine = turn;
          busy = true; quiet();
          after.hidden = true; mic.hidden = false;
          listening(true);
          await beep();
          let r = null;
          if (!dead && mine === turn) { try { r = await ctx.speech.attempt(key); } catch (e) { r = null; } }
          if (dead || mine !== turn) return;
          busy = false; listening(false);
          if (!r || r.mode === "off") return micGone(); // refused or missing: no try was made, nothing is saved
          tries++;
          let s = starCount(r.stars);
          if (r.mode !== "asr") s = Math.min(1, s);  // without recognition nothing above "I heard you"
          try { ctx.store.recordSpeak(ctx.code, key, s); } catch (e) { /* saving must not stop the game */ }
          best = Math.max(best, s);
          result(r.mode, s);
        }
        function result(mode, s) {
          const left = tries < MAX_TRIES;
          word.hidden = false;
          api.setReplay(voice ? (o) => ctx.say(key, o) : null);
          micLabel.textContent = "Try again";
          after.textContent = ""; after.hidden = false;
          const hearAnimal = voice ? btn("Hear the animal", "model", () => ctx.say(key), true) : null;
          const hearMe = s >= 1 ? btn("Hear me", "me", () => { quiet(); try { ctx.speech.playback(); } catch (e) { /* ignore */ } }, true) : null;
          const listenRow = hearAnimal || hearMe ? h("div", { class: "lp-row" }, hearAnimal, hearMe) : null;
          const next = btn("Next", "next", go);
          if (mode === "asr") {
            stars.hidden = false;
            stars.textContent = "★".repeat(best) + "☆".repeat(3 - best);
            stars.setAttribute("data-si-stars", String(best));
            stars.setAttribute("role", "img");
            stars.setAttribute("aria-label", best === 1 ? "1 star" : best + " stars");
            says.textContent = FEEDBACK[s];
            mic.hidden = !left || best >= 3;
            skip.hidden = true;
            after.append(...[s === 3 ? friend() : null, listenRow, next].filter(Boolean));
            if (s === 2) ctx.say(key, { slow: true }); else if (s === 1) ctx.say(key);
            if (mic.hidden) { try { next.focus(); } catch (e) { /* ignore */ } }
            return;
          }
          // Record and listen: the child is the judge. No stars are shown.
          stars.hidden = true;
          if (s < 1) {
            says.textContent = FEEDBACK[0];
            mic.hidden = !left;
            skip.hidden = !left;
            if (!left) after.appendChild(next); else after.hidden = true;
            return;
          }
          says.textContent = HEARD_YOU;
          mic.hidden = true; skip.hidden = true;
          const again = left ? btn("One more try", "again", () => listen(), true) : null;
          if (voice) {
            const yes = btn("Yes", "yes", go);
            after.append(...[listenRow, h("p", { class: "si-question", text: "Does it sound alike?" }), h("div", { class: "lp-row" }, yes, again)].filter(Boolean));
          } else {
            after.append(...[listenRow, h("div", { class: "lp-row" }, next, again)].filter(Boolean));
          }
        }
      }
      // The microphone was refused or is missing: carry on without it, with one line for a grown-up.
      function micGone() {
        micNote = MIC_GONE_NOTE;
        steps = steps.slice(0, at).concat(["aloud"]);
        draw(true);
      }

      draw(false);
      return () => {
        dead = true; turn++;
        try { if (ctx.speech) { ctx.speech.stop(); ctx.speech.drop(); } } catch (e) { /* ignore */ } // the recording is dropped with the round
      };
    },
  };
}

function emptyCard(ctx) {
  return h("div", { class: "lp-card si-empty" },
    h("h2", { class: "lp-title", text: "Say it" }),
    h("p", { class: "lp-ask", text: "Say It opens when some of your words have grown into sprouts. Play the listening games first!" }),
    h("button", { type: "button", class: "lp-next", "data-si": "back", onclick: () => ctx.close() }, "Back"));
}

export default {
  id: "sayit",
  title: "Say it",
  icon: "wx:star",
  order: 4,
  // Saying comes after understanding: the game appears once at least one word is a sprout.
  available(ctx) { try { return queue(ctx, { limit: 1 }).length > 0; } catch (e) { return false; } },
  mount(el, ctx) {
    ensureCss();
    let stop = null;
    const start = () => {
      if (stop) stop();
      stop = null; el.textContent = "";
      const rounds = queue(ctx).map((k) => sayRound(ctx, k)).filter(Boolean);
      if (!rounds.length) { el.appendChild(emptyCard(ctx)); return; }
      stop = runRounds(el, ctx, rounds, { title: "Say it", onAgain: start });
    };
    start();
    return () => { if (stop) stop(); stop = null; el.textContent = ""; };
  },
  // For Today's Hop: the ladder for one word.
  makeRound(ctx, key) { return sayRound(ctx, key); },
};
