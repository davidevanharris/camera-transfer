// Language Animals: the older-learner card (spec section 2). Opened from the plain line "I am 11 or older" on the
// level card (level.js), and from "Change my age or level" on the study track. Three steps:
//   1. "How old are you, or where do you study?"  11 to 13, 14 to 17, University, Graduate (or Go back)
//   2. "How much <language> do you know?"          one plain line per starting point the band and language allow
//   3. the level check (can be skipped): 8 short items per level, up after two right, down after two misses;
//      the result is one line, "Level 4 looks like a good place to start". No score, no count, no letter.
// Also: learnerSection(ctx) for the grown-up area (change or clear the band, hide the line on the level card).
import { h, tx, en, live, focus, addStyle, NAMES } from "./ui.js";
import { offeredLevels, newPlacement, stepPlacement, placementResult, checkAnswer, OLDER, STOP_AT_4_NOTE } from "./core.js";
import { loadFramework, loadLevel, levelsListed } from "./load.js";
import { band, setBand, advOf, setAdv, lineShown, setLineShown } from "./state.js";

export const BAND_CHOICES = [["s1", "11 to 13"], ["s2", "14 to 17"], ["ug", "University"], ["gr", "Graduate"]];
export const KNOW = {
  2: "Just starting",
  3: "I can manage everyday things",
  4: "I can tell a story and give reasons",
  5: "I can read articles and argue a case",
  6: "I read and write for study",
};
const shuffle = (list, rng = Math.random) => { const a = list.slice(); for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rng() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; } return a; };

/**
 * openOlderCard(host, code, { back, done, start }) — draws the card into host (it replaces what is there).
 * back(): "Go back" on the first step. done(level): after "Start here" (the choice is already kept).
 */
export async function openOlderCard(host, code, { back, done, start = "band" } = {}) {
  addStyle();
  const lang = NAMES[code] || code;
  let chosenBand = OLDER.includes(band()) ? band() : null;
  const fw = await loadFramework();
  const present = await levelsListed(code);
  const say = live();
  const card = h("section", { class: "lpa-card lpa-older", id: "lpaOlder", "aria-labelledby": "lpaOlderTitle", "data-lpa-code": code });
  host.textContent = "";
  host.appendChild(card);
  if (start === "know" && chosenBand) stepKnow(); else stepBand();

  function frame(titleText) {
    card.textContent = "";
    const title = h("h2", { class: "lpa-h", id: "lpaOlderTitle", tabindex: "-1", text: titleText });
    card.append(title);
    setTimeout(() => focus(title), 0);
    return title;
  }
  function stepBand() {
    card.setAttribute("data-lpa-step", "band");
    frame("How old are you, or where do you study?");
    card.appendChild(h("ul", { class: "lpa-choices" }, BAND_CHOICES.map(([id, label]) => h("li", null,
      h("button", { type: "button", class: "lpa-choice", "data-lpa-band": id, "aria-pressed": String(chosenBand === id), onclick: () => { chosenBand = id; stepKnow(); } }, label)))));
    card.appendChild(h("button", { type: "button", class: "lpa-soft", id: "lpaOlderBack", onclick: () => { if (typeof back === "function") back(); } }, "Go back"));
    card.appendChild(say);
  }
  function levelsFor(b) { return offeredLevels(b, code, fw, present).filter((n) => n >= 3); }
  function stepKnow() {
    card.setAttribute("data-lpa-step", "know");
    frame(`How much ${lang} do you know?`);
    const lv = levelsFor(chosenBand);
    const rows = [2, ...lv];
    card.appendChild(h("ul", { class: "lpa-choices" }, rows.map((n) => h("li", null,
      h("button", { type: "button", class: "lpa-choice", "data-lpa-know": String(n), onclick: () => stepOffer(n) }, KNOW[n] || `Level ${n}`)))));
    if (code === "bzj") card.appendChild(h("p", { class: "lpa-small", text: "Belize Kriol goes up to level 4. For reading and writing about science, carry on in English." }));
    else if (STOP_AT_4_NOTE[code]) card.appendChild(h("p", { class: "lpa-small", text: STOP_AT_4_NOTE[code].short }));
    card.appendChild(h("button", { type: "button", class: "lpa-soft", onclick: stepBand }, "Go back"));
    card.appendChild(say);
  }
  function stepOffer(said) {
    if (said <= 2) return result(2, said, false);
    card.setAttribute("data-lpa-step", "offer");
    frame("A short level check?");
    card.append(h("p", { text: "A few quick questions help find a good place to start. There is no mark, and “I don't know” is always fine." }),
      h("div", { class: "lpa-row" },
        h("button", { type: "button", class: "lpa-go", id: "lpaCheckStart", onclick: () => runCheck(said) }, "Try the level check"),
        h("button", { type: "button", class: "lpa-soft", id: "lpaCheckSkip", onclick: () => result(said, said, false) }, "Skip it")), say);
  }
  async function runCheck(said) {
    const st = newPlacement(said, levelsFor(chosenBand));
    const used = new Set();
    card.setAttribute("data-lpa-step", "check");
    const pool = async (n) => { const d = await loadLevel(code, n); return d && Array.isArray(d.placement) ? d.placement.filter((p) => p && (p.type === "cloze" || p.type === "reorder")) : []; };
    async function nextItem() {
      const order = [st.level, ...st.levels.filter((n) => n !== st.level && n >= 3).sort((a, b) => Math.abs(a - st.level) - Math.abs(b - st.level))];
      for (const n of order) { const list = (await pool(n)).filter((p) => !used.has(n + ":" + p.id)); if (list.length) { used.add(n + ":" + list[0].id); return { item: list[0], n }; } }
      return null;
    }
    async function ask() {
      if (st.done) return result(placementResult(st).level, said, true);
      frame("Level check");
      card.appendChild(h("p", { class: "lpa-small", text: "Getting a question ready…" }));
      const got = await nextItem();
      if (!got) { st.done = true; return result(placementResult(st).level, said, true); }
      const { item } = got;
      frame("Level check");
      const stage = h("div", { class: "lpa-stage", "data-lpa-type": item.type, "data-lpa-level": String(got.n) });
      let given;
      if (item.type === "cloze") {
        stage.appendChild(h("p", { class: "lpa-sentence" }, tx(code, item.t, null, { tr: item.tr })));
        if (item.en) stage.appendChild(h("p", { class: "lpa-meaning" }, en(item.en)));
        const opts = Array.isArray(item.options) && item.options.length ? item.options : (item.answers || []).map((a) => (Array.isArray(a) ? a[0] : a));
        stage.appendChild(h("div", { class: "lpa-options", role: "group", "aria-label": "Choices" }, shuffle(opts).map((o) => h("button", { type: "button", class: "lpa-option", "data-lpa-opt": o, onclick: () => { given = [o]; settle(); } }, tx(code, o)))));
      } else {
        const tokens = (item.tokens || []).map(String), built = [];
        const line = h("ol", { class: "lpa-built", "aria-label": "Your sentence" }), tiles = h("ul", { class: "lpa-tiles", "aria-label": "Words" });
        shuffle(tokens.map((_, i) => i)).forEach((i) => tiles.appendChild(h("li", null, h("button", { type: "button", class: "lpa-tile", onclick: (e) => { built.push(i); e.currentTarget.disabled = true; line.appendChild(h("li", null, tx(code, tokens[i]))); if (built.length === tokens.length) { given = built; settle(); } } }, tx(code, tokens[i])))));
        if (item.en) stage.appendChild(h("p", { class: "lpa-meaning" }, en(item.en)));
        stage.append(line, tiles);
      }
      card.append(stage, h("button", { type: "button", class: "lpa-soft", id: "lpaCheckIdk", onclick: () => { given = null; settle(); } }, "I don't know"),
        h("button", { type: "button", class: "lpa-soft", onclick: () => result(st.level, said, true) }, "Stop here"), say);
      card.__lpaItem = item;
      function settle() {
        const right = given != null && checkAnswer(item, given, code).result !== "wrong";
        stepPlacement(st, right);
        ask();
      }
    }
    card.__lpaState = st;
    ask();
  }
  function result(level, said, placed) {
    card.setAttribute("data-lpa-step", "result");
    const line = placementResult({ level }).line;
    frame(line).setAttribute("data-lpa-level", String(level));
    card.append(h("div", { class: "lpa-row" },
      h("button", { type: "button", class: "lpa-go", id: "lpaStartHere", onclick: () => finish(level, said, placed) }, "Start here"),
      h("button", { type: "button", class: "lpa-soft", id: "lpaChooseOther", onclick: stepKnow }, "Choose another level")), say);
  }
  async function finish(level, said, placed) {
    setBand(chosenBand, "card");
    setAdv(code, { level, said, placed });
    // The fast form of levels 1 and 2: the existing games with the "lots" plan (reading and spelling from the start).
    try { const L = await import("../level.js"); if (L && typeof L.setLevel === "function" && !L.hasLevel(code)) L.setLevel(code, "lots", { said: "lots" }); } catch (e) { /* the plant card stays as it was */ }
    if (typeof done === "function") done(level);
  }
}

/** learnerSection(ctx) -> a section for the grown-up area: the band for this device and the line on the level card. */
export function learnerSection(ctx) {
  addStyle();
  const say = live();
  const box = h("section", { class: "lpg-sec lpa-grown", "data-lpa-section": "older", "aria-labelledby": "lpaGrownTitle" });
  function draw() {
    box.textContent = "";
    const b = band(), name = { u11: "Under 11 (the children's game only)", s1: "11 to 13", s2: "14 to 17", ug: "University", gr: "Graduate" }[b];
    box.append(h("h3", { id: "lpaGrownTitle", text: "Older learners" }),
      h("p", { "data-lpa-grown-band": b, text: `Age or study level on this device: ${name}.` }),
      h("p", { class: "lpg-small", text: "Older learners get study levels 3 to 6: units, a grammar reference, a reader, practice and a writing desk. Younger children never see them." }));
    const list = h("div", { class: "lpa-row", role: "group", "aria-label": "Age or study level" });
    for (const [id, label] of [["u11", "Under 11"], ...BAND_CHOICES]) list.appendChild(h("button", { type: "button", class: "lpg-btn", "data-lpa-setband": id, "aria-pressed": String(b === id), onclick: () => { setBand(id, "grownup"); say.textContent = `Set to ${label}.`; draw(); } }, label));
    box.appendChild(list);
    const a = ctx && ctx.code ? advOf(ctx.code) : null;
    if (a) box.appendChild(h("p", { class: "lpg-small", text: `Study level for ${NAMES[ctx.code] || ctx.code}: ${a.level <= 2 ? "levels 1 and 2" : "level " + a.level}${a.placed ? " (from the level check)" : " (chosen)"}.` }));
    const cb = h("input", { type: "checkbox", id: "lpaLineShown" });
    cb.checked = lineShown();
    cb.addEventListener("change", () => { setLineShown(cb.checked); say.textContent = cb.checked ? "The line is shown." : "The line is hidden."; });
    box.append(h("p", null, cb, h("label", { for: "lpaLineShown", text: " Show “I am 11 or older” on the level card" })), say);
  }
  draw();
  return box;
}
