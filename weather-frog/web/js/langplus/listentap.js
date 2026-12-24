// Language Animals "plus", game 2: Listen and Tap (free practice by group).
//
// The child picks a group (weather, clothes, colours ...) or "animals", hears a word and taps its picture. As a
// word grows the game changes: three pictures instead of two, then "see the picture, find the speaker that says
// it", then written words for readers. Nothing is timed or counted against the child: the shared runner does the
// kind feedback, and every answer is saved through the store as it is given.
//
// How a word is asked, by its box (see modeFor):
//   box 0-1   hear -> picture, 2 choices        box 3     picture -> speaker tiles, 3 choices
//   box 2     hear -> picture, 3 choices        box 4-5   hear -> written words, 4 choices
// A word with no picture is only ever asked with written words, and only once it is a sprout (box 2 or more):
// reading comes after listening. Where the device has no voice for the language (Belize Kriol), every round is
// picture -> written words with the sound guide under each word, and words with no picture are left out.
import { choicesForBox } from "./store.js";
import { pickSession } from "./pick.js";
import { runRounds, choiceRound, h, plant, speaker } from "./runner.js";

export const ANIMALS = "animals"; // the id of the extra group that holds the animals
export const SIZE = 8;            // rounds in one sitting, at most
export const MAX_NEW = 2;         // new words in one sitting, at most

/**
 * modeFor(box, { hasIcon, hasVoice }) -> { prompt, answers, count } or null (the word cannot be asked here yet).
 * prompt: "hear" | "picture"; answers: "picture" | "sound" | "text"; count: how many choices.
 */
export function modeFor(box, { hasIcon = true, hasVoice = true } = {}) {
  const b = Math.max(0, Math.min(5, Math.floor(Number(box) || 0)));
  if (!hasVoice) return hasIcon ? { prompt: "picture", answers: "text", count: choicesForBox(b) } : null;
  if (!hasIcon) return b >= 2 ? { prompt: "hear", answers: "text", count: choicesForBox(b) } : null;
  if (b <= 1) return { prompt: "hear", answers: "picture", count: 2 };
  if (b === 2) return { prompt: "hear", answers: "picture", count: 3 };
  if (b === 3) return { prompt: "picture", answers: "sound", count: 3 };
  return { prompt: "hear", answers: "text", count: 4 };
}

/** planFor(ctx, key) -> the mode for this word as it stands now, or null. */
export function planFor(ctx, key) {
  const it = ctx.get(key);
  if (!it || !it.t) return null;
  let b = 0;
  try { b = ctx.store.item(ctx.code, key).b; } catch (e) { b = 0; }
  return modeFor(b, { hasIcon: !!it.icon, hasVoice: !!ctx.hasVoice });
}

// "Where is {word}?" from the plus file, when a writer has filled it in.
function leadFor(ctx) {
  const p = ctx.plus && ctx.plus.prompts ? ctx.plus.prompts.whereIs : null;
  return p && typeof p.t === "string" && p.t.includes("{word}") && p.t.replace("{word}", "").trim() ? "whereIs" : null;
}

/**
 * roundFor(ctx, key) -> a round for the shared runner, or null when the word cannot be asked here (no picture
 * yet, or nothing else to choose from). Also the game's makeRound, so other games can borrow a round.
 */
export function roundFor(ctx, key) {
  const plan = planFor(ctx, key);
  if (!plan) return null;
  const inner = choiceRound(ctx, key, { prompt: plan.prompt, answers: plan.answers, mode: "meaning", count: plan.count, lead: plan.prompt === "hear" ? leadFor(ctx) : null });
  if (!inner) return null;
  return {
    ...inner, plan,
    mount(el, api) {
      const cleanup = inner.mount(el, api);
      // Keyboard use: start each round on its first choice, so Tab does not begin again at the top of the page.
      const first = el.querySelector(".lp-choices button");
      if (first) { try { first.focus({ preventScroll: true }); } catch (e) { /* not focusable */ } }
      return cleanup;
    },
  };
}

/**
 * groupsOf(ctx) -> [{ id, t, tr, say, en, keys, askable, icon }]: the word groups that have words, in file order,
 * then "animals". keys are all the group's words; askable are the ones that can be asked right now.
 */
export function groupsOf(ctx) {
  const out = [];
  const c = ctx.content || {};
  for (const g of Array.isArray(c.groups) ? c.groups : []) {
    if (!g || !g.id || g.id === ANIMALS) continue;
    const keys = ctx.keys("w", g.id);
    if (keys.length) out.push({ id: g.id, t: g.t || "", tr: g.tr || null, say: g.say || null, en: g.en || "", keys });
  }
  const animals = ctx.keys("a");
  if (animals.length) out.push({ id: ANIMALS, t: "", tr: null, say: null, en: "Animals", keys: animals });
  for (const g of out) {
    g.askable = g.keys.filter((k) => !!planFor(ctx, k));
    if (g.id === ANIMALS) {
      const today = (ctx.animalsToday || []).map((id) => "a:" + id).find((k) => g.keys.includes(k));
      g.icon = today || g.keys[0];
    } else {
      g.icon = g.keys.find((k) => { const it = ctx.get(k); return !!(it && it.icon); }) || g.keys[0];
    }
  }
  return out;
}

/** A group gets a tile when one of its words can be asked now and there is another word to choose it from. */
export const playable = (g) => !!g && g.askable.length > 0 && g.keys.length > 1;

/** sessionKeys(ctx, groupId, now) -> the words for one sitting: ready ones first, at most two new ones. */
export function sessionKeys(ctx, groupId, now) {
  const g = groupsOf(ctx).find((x) => x.id === groupId);
  if (!g || !g.askable.length) return [];
  return pickSession(ctx.code, g.askable, { size: SIZE, maxNew: MAX_NEW, now });
}

/** buildRounds(ctx, groupId, now) -> the rounds for one sitting (up to eight). */
export function buildRounds(ctx, groupId, now) {
  return sessionKeys(ctx, groupId, now).map((k) => roundFor(ctx, k)).filter(Boolean);
}

/** levelCounts(ctx, keys, now) -> [new, seed, sprout, bud, flower] for a group, straight from the store's summary. */
export function levelCounts(ctx, keys, now) {
  try { return ctx.store.summary(ctx.code, keys, now).levels.slice(0, 5); } catch (e) { return [keys.length, 0, 0, 0, 0]; }
}

const TITLE = "Listen and tap";
const ROW = "display:flex;flex-wrap:wrap;align-items:center;justify-content:center;gap:2px 8px;font-size:.8125rem";
const PAIR = "display:inline-flex;align-items:center;gap:2px";

function mount(el, ctx) {
  let stopRun = null, gone = false;
  const root = h("div", { class: "lp-listentap", dir: "ltr", "data-lt-view": "groups" });
  el.appendChild(root);

  const endRun = () => { if (typeof stopRun === "function") { try { stopRun(); } catch (e) { /* leaving must always work */ } } stopRun = null; };
  const clear = () => { endRun(); try { ctx.stopSaying(); } catch (e) { /* no speech */ } root.textContent = ""; };
  const always = () => { try { return ctx.code !== "en" && ctx.store.settings().peek === "always"; } catch (e) { return false; } };

  function tile(g) {
    const levels = levelCounts(ctx, g.keys);
    const btn = h("button", { type: "button", class: "lp-tile", "data-lt-group": g.id, "data-lt-levels": levels.join(","), onclick: () => play(g.id) });
    btn.appendChild(ctx.picture(g.icon, 64));
    if (g.t) {
      const name = h("span", { class: "lp-tiletitle" }, ctx.text(g.t));
      btn.appendChild(name);
      if (g.tr) btn.appendChild(h("span", { class: "la-tr", text: g.tr }));
      if (!ctx.hasVoice && g.say) btn.appendChild(h("span", { class: "la-sayguide" }, h("span", { class: "sr", text: "Say it like this: " }), g.say));
      if (always() && g.en) btn.appendChild(h("span", { class: "la-en", text: g.en }));
    } else {
      btn.appendChild(h("span", { class: "lp-tiletitle", text: g.en }));
    }
    // The group's plants: how many of its words are new, seeds, sprouts, buds and flowers (shape, not colour).
    const row = h("span", { class: "lt-counts", style: ROW });
    levels.forEach((n, lv) => {
      if (!n) return;
      row.appendChild(h("span", { class: "lt-count", style: PAIR, "data-lt-level": lv, "data-lt-n": n }, plant(lv, 24), h("span", { text: String(n) })));
    });
    btn.appendChild(row);
    const li = h("li", null, btn);
    if (g.t && ctx.hasVoice) li.appendChild(h("div", { class: "lp-row" }, speaker(ctx, g.t, { label: "Hear this group's name" })));
    return li;
  }

  function showGroups(focusGroup) {
    if (gone) return;
    clear();
    root.setAttribute("data-lt-view", "groups"); root.removeAttribute("data-lt-playing");
    const groups = groupsOf(ctx).filter(playable);
    const back = h("button", { type: "button", class: "lp-close", "aria-label": "Back to the games", onclick: () => ctx.close() }, h("span", { "aria-hidden": "true", text: "✕" }));
    const head = h("h2", { class: "lp-title", id: "ltTitle", tabindex: "-1", text: TITLE });
    const list = h("ul", { class: "lp-tiles", "aria-label": "Groups of words" });
    for (const g of groups) list.appendChild(tile(g));
    // Arrow keys move between the groups (never mirrored, also for Hebrew).
    list.addEventListener("keydown", (e) => {
      const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
      if (!step) return;
      const tiles = Array.from(list.querySelectorAll(".lp-tile")), at = tiles.indexOf(document.activeElement);
      if (at < 0) return;
      e.preventDefault();
      tiles[(at + step + tiles.length) % tiles.length].focus();
    });
    root.appendChild(h("section", { class: "lp-hub", "aria-labelledby": "ltTitle" },
      h("div", { class: "lp-top" }, back, head),
      h("p", { class: "lp-ask", text: groups.length ? "Pick a group. Listen, then tap." : "There are no words to listen to here yet." }),
      list));
    const again = focusGroup ? list.querySelector(`[data-lt-group="${focusGroup}"]`) : null;
    try { (again || head).focus(); } catch (e) { /* ignore */ }
  }

  function showResting(groupId) {
    clear();
    root.setAttribute("data-lt-view", "resting"); root.setAttribute("data-lt-playing", groupId);
    const other = h("button", { type: "button", class: "lp-next", "data-lt-other": "1", onclick: () => showGroups(groupId) }, "Pick another group");
    root.appendChild(h("div", { class: "lp-card", role: "status" },
      h("p", { class: "lp-ask", text: "You have met today's new words. These ones are waiting for another day." }),
      other));
    try { other.focus(); } catch (e) { /* ignore */ }
  }

  function play(groupId) {
    if (gone) return;
    const rounds = buildRounds(ctx, groupId);
    if (!rounds.length) return showResting(groupId);
    clear();
    root.setAttribute("data-lt-view", "rounds"); root.setAttribute("data-lt-playing", groupId);
    stopRun = runRounds(root, ctx, rounds, {
      title: TITLE,
      onDone: () => showGroups(groupId),
      onAgain: () => play(groupId),   // a fresh pick: what was missed comes first, with up to two more new words
      onClose: () => showGroups(groupId),
    });
  }

  showGroups(null);
  return function unmount() {
    if (gone) return;
    clear(); gone = true;
    if (root.parentNode) root.parentNode.removeChild(root);
  };
}

export default {
  id: "listentap",
  title: TITLE,
  icon: "wx:rainbow",
  order: 2,
  available(ctx) { return groupsOf(ctx).some(playable); },
  mount,
  makeRound: roundFor,
};
