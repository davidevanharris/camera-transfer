// Language Animals "plus", game 7: Frog Says (move your body).
//
// The frog says a command in the language ("Jump!", "Touch your nose!"). The child does it and taps "I did it!".
//   The first two times a command is met it is said AND shown at once (saved as "seen" for the command and for the
//   word it is linked to). From the third time it is only said (and written, in the language); after "I did it!",
//   or after six quiet seconds, the animal shows it and the child checks themself: "Did you do the same?"
//   "Yes!" is saved as "right" (listening), "Show me again" as "helped". Nothing here is ever saved as "wrong".
// The six seconds only bring the answer: nothing is lost, nothing counts down on screen.
// "Play sitting down" uses the hand actions only (wave, clap, touch your head, touch your nose).
// Trick rounds ("Only when the frog says please") exist only when a grown-up has turned "tricky mode" on
// (settings().tricky === true, off by default), only for commands at the top level (flower), and only when the
// language file has the word "please". Staying still or moving by mistake is "right" or "helped", never "wrong".
// The commands come from the plus file (plus.commands); without them the game is not offered.
// No pictures of its own: it shows the picture of the linked word (or today's animal) and moves it with code.
import { runRounds, h, wordBlock, speaker } from "./runner.js";

export const ROUNDS = 8;
export const REVEAL_MS = 6000;
export const MAX_NEW = 3; // new commands in one sitting
export const SITTING = ["wave", "clap", "touchHead", "touchNose"];
export const ICON = "animal:glass-manduriacu:1";
export const TRICKY_SETTING = "tricky";
const MOTIONS = { jump: "bounce", walk: "sway", sleep: "sway", wave: "sway", clap: "bounce", touchHead: "bounce", touchNose: "bounce", spin: "spin" };

const idOf = (key) => String(key).slice(2);
/** The code-drawn movement for a command id: "bounce", "sway" or "spin". */
export const motionFor = (id) => MOTIONS[id] || "bounce";

/** The commands that can be played, as keys ("c:jump"), in file order. sitting: hand actions only. */
export function commandKeys(ctx, { sitting = false } = {}) {
  let keys = [];
  try { keys = ctx.keys("c"); } catch (e) { keys = []; }
  return keys.filter((k) => { const c = ctx.get(k); return !!c && typeof c.t === "string" && c.t.trim() !== "" && (!sitting || SITTING.includes(idOf(k))); });
}

/** How often the child has met a command so far: times shown ("seen") plus times answered. */
export function timesMet(ctx, key) {
  try { const it = ctx.store.item(ctx.code, key); return (Number(it.seen) || 0) + (Number(it.n) || 0); } catch (e) { return 0; }
}

/** The word a command is linked to ("w:hops"), or null when it has none or the word is not in the language file. */
export function linkedWord(ctx, key) {
  const c = ctx.get(key), w = c && typeof c.word === "string" && c.word.startsWith("w:") ? ctx.get(c.word) : null;
  return w && w.t ? c.word : null;
}

/** The picture for a command: its linked word's picture (for action words that is the animal doing it), else today's animal. */
export function pictureSpec(ctx, key) {
  const w = linkedWord(ctx, key), it = w ? ctx.get(w) : null;
  if (it && it.icon) return it.icon;
  const who = (ctx.animalsToday || [])[0];
  return who ? "animal:" + who : "animal:glass-manduriacu";
}

function settingsOf(ctx) { try { return (ctx.settings ? ctx.settings() : ctx.store.settings()) || {}; } catch (e) { return {}; } }
/** The word "please" for trick rounds, or null: tricky mode is off, or the language file has no such word. */
export function pleaseKey(ctx) {
  if (settingsOf(ctx)[TRICKY_SETTING] !== true) return null;
  const w = ctx.get("w:please");
  return w && w.t ? "w:please" : null;
}

/**
 * plan(ctx, { sitting, rounds = 8 }) -> [{ key, mode }]
 * mode "show" (said and shown at once), "listen" (said only, then checked), and with tricky mode "please" (said
 * with "please": do it) or "trick" (said without "please": stay still).
 * A command is shown the first two times it is met and only said after that. One command is never asked twice in
 * a row (nor with only one other between, when there are enough commands). At most three new commands a sitting.
 */
export function plan(ctx, { sitting = false, rounds = ROUNDS } = {}) {
  const pool = commandKeys(ctx, { sitting });
  if (!pool.length) return [];
  const times = new Map(pool.map((k) => [k, timesMet(ctx, k)]));
  const used = new Map(pool.map((k) => [k, 0]));
  const please = pleaseKey(ctx);
  const least = (list) => list.slice().sort((a, b) => used.get(a) - used.get(b) || pool.indexOf(a) - pool.indexOf(b))[0];
  const out = [];
  let turn = "listen", fresh = 0, tricks = 0;
  for (let i = 0; i < Math.max(0, Math.floor(rounds)); i++) {
    const last = out.length ? out[out.length - 1].key : null, prev = out.length > 1 ? out[out.length - 2].key : null;
    let cand = pool.filter((k) => k !== last);
    if (!cand.length) cand = pool.slice();
    const far = cand.filter((k) => k !== prev);
    if (far.length) cand = far;
    const half = cand.filter((k) => times.get(k) === 1), old = cand.filter((k) => times.get(k) >= 2);
    let young = cand.filter((k) => times.get(k) === 0);
    if (fresh >= MAX_NEW && (half.length || old.length)) young = [];
    let key;
    if (half.length) key = least(half);                       // finish showing a command before a new one starts
    else if (old.length && young.length) { key = turn === "listen" ? least(old) : young[0]; turn = turn === "listen" ? "new" : "listen"; }
    else key = old.length ? least(old) : young.length ? young[0] : least(cand);
    const met = times.get(key);
    let mode = met < 2 ? "show" : "listen";
    if (mode === "listen" && please) {
      let top = false;
      try { top = ctx.store.level(ctx.code, key) >= 4; } catch (e) { top = false; }
      if (top) {
        mode = "please";
        if (i > 0 && tricks < 2 && ctx.rand() < 1 / 3) { mode = "trick"; tricks++; }
      }
    }
    if (met === 0) fresh++;
    times.set(key, met + 1); used.set(key, used.get(key) + 1);
    out.push({ key, mode });
  }
  return out;
}

// Moves a picture with code: a hop, a sway or a slow turn. With reduced motion it only fades in. No flashing.
function move(node, motion, reduce) {
  if (!node || typeof node.animate !== "function") return null;
  try {
    if (reduce) return node.animate([{ opacity: 0.35 }, { opacity: 1 }], { duration: 500, iterations: 1 });
    if (motion === "spin") return node.animate([{ transform: "rotate(0deg)" }, { transform: "rotate(360deg)" }], { duration: 1600, iterations: 2, easing: "ease-in-out" });
    if (motion === "sway") return node.animate([{ transform: "rotate(-9deg)" }, { transform: "rotate(9deg)" }, { transform: "rotate(-9deg)" }], { duration: 1400, iterations: 3, easing: "ease-in-out" });
    return node.animate([{ transform: "translateY(0)" }, { transform: "translateY(-22%)" }, { transform: "translateY(0)" }], { duration: 700, iterations: 4, easing: "ease-in-out" });
  } catch (e) { return null; }
}

/**
 * frogRound(ctx, key, { mode = "show", revealMs = 6000 }) -> round or null (null for anything that is not a usable command)
 * The round for the shared runner. skill "l". The runner saves the command itself:
 *   show            "I did it!" -> "seen" (this file also saves "seen" for the linked word)
 *   listen, please  "I did it!" or six seconds -> the animal shows it -> "Yes!" = "right", "Show me again" = "helped"
 *   please          "I stayed still" -> the animal shows it, "helped"
 *   trick           "I stayed still" = "right"; "I did it!" = "helped"; six seconds -> "Did you stay still?" "Yes!" = "right", "I moved" = "helped"
 */
export function frogRound(ctx, key, { mode = "show", revealMs = REVEAL_MS } = {}) {
  const cmd = String(key).startsWith("c:") ? ctx.get(key) : null;
  if (!cmd || typeof cmd.t !== "string" || !cmd.t.trim()) return null;
  let kind = ["show", "listen", "please", "trick"].includes(mode) ? mode : "show";
  const please = kind === "please" || kind === "trick" ? pleaseKey(ctx) : null;
  if ((kind === "please" || kind === "trick") && !please) kind = "listen";
  const word = linkedWord(ctx, key), motion = motionFor(idOf(key));
  const pleaseEn = please ? (ctx.get(please).en || "please") : "";
  const peek = (cmd.en || "") + (kind === "please" && cmd.en ? " " + pleaseEn.charAt(0).toUpperCase() + pleaseEn.slice(1) + "." : "");

  return {
    key, skill: "l", kind: "frogsays", mode: kind, motion, word, peek,
    mount(el, api) {
      let timer = 0, gone = false, revealed = false, anim = null;
      let level = 0;
      try { level = ctx.store.level(ctx.code, key); } catch (e) { level = 0; }
      const guide = !ctx.hasVoice || level <= 2;
      const sayIt = async (o) => {
        await ctx.say(key, o);
        if (kind === "please" && !gone) await ctx.say(please, o);
      };
      const pic = ctx.picture(pictureSpec(ctx, key), 150);
      const stage = h("div", { class: "lp-prompt fs-stage", "data-fs-motion": motion, hidden: kind !== "show" }, pic,
        kind === "show" && word ? wordBlock(ctx, word, { size: "mid", guide }) : null);
      const check = h("div", { class: "fs-check", role: "status", "aria-live": "polite" });
      const row = h("div", { class: "lp-row lp-two" });
      const act = (still) => {
        if (anim) { try { anim.cancel(); } catch (e) { /* already over */ } anim = null; }
        stage.hidden = false;
        if (still) { stage.setAttribute("data-fs-moving", "still"); return; }
        stage.setAttribute("data-fs-moving", ctx.reduceMotion ? "fade" : motion);
        anim = move(pic, motion, ctx.reduceMotion);
      };
      const button = (name, text, fn, quiet) => h("button", { type: "button", class: "lp-next" + (quiet ? " lp-quiet" : ""), "data-fs": name, onclick: fn }, text);
      const ask = (text, ...buttons) => {
        check.textContent = ""; row.textContent = "";
        check.appendChild(h("p", { class: "lp-ask", text }));
        for (const b of buttons) row.appendChild(b);
      };
      const again = () => button("again", "Show me again", () => { act(false); sayIt(); api.answer("helped"); }, true);
      // The animal shows the action; the child checks themself.
      const reveal = (byTap) => {
        if (revealed || gone) return;
        revealed = true; clearTimeout(timer);
        act(false);
        const yes = button("yes", "Yes!", () => { yes.disabled = true; api.answer("right"); });
        ask("Did you do the same?", yes, again());
        if (byTap) { try { yes.focus(); } catch (e) { /* not on the page */ } }
      };
      const onDid = () => {
        if (gone) return;
        if (kind === "show") {
          if (api.scored && word) { try { ctx.store.record(ctx.code, word, { result: "seen" }); } catch (e) { /* saving must not stop the game */ } }
          api.answer("seen");
        } else if (kind === "trick") {
          if (revealed) return;
          revealed = true; clearTimeout(timer); act(true);
          ask("The frog did not say please that time, so the frog stays still. Listen for it next time!");
          api.answer("helped");
        } else reveal(true);
      };
      const onStill = () => {
        if (gone || revealed) return;
        revealed = true; clearTimeout(timer);
        if (kind === "trick") {
          act(true);
          ask("The frog did not say please. You listened carefully!");
          api.answer("right");
        } else {
          act(false);
          ask("The frog said please! Watch the animal, then you try.", again());
          api.answer("helped");
        }
      };
      const onQuiet = () => {
        if (gone || revealed) return;
        if (kind !== "trick") { reveal(false); return; }
        revealed = true; act(true);
        ask("The frog did not say please, so the frog stays still. Did you stay still?",
          button("yes", "Yes!", () => api.answer("right")), button("moved", "I moved", () => api.answer("helped"), true));
      };

      row.appendChild(button("did", "I did it!", onDid));
      if (please) row.appendChild(button("still", "I stayed still", onStill, true));
      el.appendChild(h("div", { class: "lp-card lp-frogsays", "data-lp-key": key, "data-fs-mode": kind },
        h("p", { class: "lp-ask", text: please ? "Only when the frog says please!" : "Frog says…" }),
        h("div", { class: "lp-prompt" }, speaker(ctx, key, { label: ctx.hasVoice ? "Hear what the frog says" : "Sound guide" }), wordBlock(ctx, key, { size: "big", guide })),
        kind === "please" ? wordBlock(ctx, please, { size: "mid", guide }) : null,
        stage, check, row));
      api.setReplay((o) => sayIt(o));
      if (kind === "show") act(false);
      const said = sayIt();
      if (kind !== "show") {
        // The quiet wait starts when the frog has finished speaking. It only brings the answer.
        Promise.resolve(said).catch(() => {}).then(() => { if (!gone && !revealed) timer = setTimeout(onQuiet, Math.max(0, Number(revealMs) || 0)); });
      }
      return () => {
        gone = true; clearTimeout(timer);
        if (anim) { try { anim.cancel(); } catch (e) { /* already over */ } }
      };
    },
  };
}

/** makeRounds(ctx, { sitting, rounds, revealMs }) -> the rounds of one sitting, in order. */
export function makeRounds(ctx, opts = {}) {
  return plan(ctx, opts).map((p) => frogRound(ctx, p.key, { mode: p.mode, revealMs: opts.revealMs })).filter(Boolean);
}

function available(ctx) {
  return !!ctx && !!ctx.plus && Array.isArray(ctx.plus.commands) && commandKeys(ctx).length > 0;
}

function mount(el, ctx) {
  let stop = null, gone = false;
  const root = h("div", { class: "lp-frogsays-game", "data-fs-game": "1" });
  el.appendChild(root);
  const endRun = () => { if (typeof stop === "function") { try { stop(); } catch (e) { /* leaving must not fail */ } } stop = null; };

  function play(sitting) {
    if (gone) return;
    endRun();
    root.textContent = "";
    const rounds = makeRounds(ctx, { sitting });
    if (!rounds.length) { startCard(); return; }
    root.setAttribute("data-fs-sitting", sitting ? "1" : "0");
    stop = runRounds(root, ctx, rounds, { title: "Frog Says", onAgain: () => play(sitting), onDone: () => ctx.close() });
  }
  function startCard() {
    endRun();
    root.textContent = ""; root.removeAttribute("data-fs-sitting");
    const who = (ctx.animalsToday || [])[0];
    const stand = h("button", { type: "button", class: "lp-next", "data-fs": "stand", onclick: () => play(false) }, "I'm standing up");
    const sit = commandKeys(ctx, { sitting: true }).length
      ? h("button", { type: "button", class: "lp-next lp-quiet", "data-fs": "sit", onclick: () => play(true) }, "Play sitting down") : null;
    root.appendChild(h("div", { class: "lp-card lp-frogsays", "data-fs-card": "start" },
      h("h2", { class: "lp-title", tabindex: "-1", text: "Frog Says" }),
      ctx.picture(who ? "animal:" + who : ICON, 120),
      h("p", { class: "lp-ask", text: "Find some space and stand up." }),
      h("p", { class: "lp-note", text: "The frog says what to do, and you do it. Sitting down, you play with your hands." }),
      h("div", { class: "lp-row lp-two" }, stand, sit),
      h("button", { type: "button", class: "lp-next lp-quiet", "data-fs": "back", onclick: () => ctx.close() }, "Back")));
  }
  startCard();
  return () => {
    if (gone) return;
    gone = true; endRun();
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "frogsays",
  title: "Frog Says",
  icon: ICON,
  order: 7,
  available,
  mount,
  // One round on a command, shown or only said as the child's history with it asks. Null for any other key.
  makeRound(ctx, key) {
    if (!available(ctx) || !String(key).startsWith("c:")) return null;
    return frogRound(ctx, key, { mode: timesMet(ctx, key) < 2 ? "show" : "listen" });
  },
};
