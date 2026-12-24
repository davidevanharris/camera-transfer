// Language Animals levels 3 to 6: the drill engine (spec section 6, screen 6). One item at a time, the letter bank
// under every typing box, "Check", then "Next". "I don't know" shows the answer and counts as wrong. A wrong item comes
// back once later in the set. Nothing is counted on screen but where you are in the set: no score, no timer.
import { h, tx, en, typing, speaker, canSpeak, live, focus, dirOf } from "./ui.js";
import { checkAnswer, fillGaps, gapCount } from "./core.js";
import { record } from "./state.js";

const ASK = {
  cloze: "Fill the gap", reorder: "Put the words in order", match: "Match the pairs", table: "Fill the table", forms: "Give the form",
  translate: "Translate", rephrase: "Say it another way", transform: "Change the sentence", fix: "Find and mend the slip",
  dictation: "Listen and write", lookcover: "Look, cover, write", minpair: "Which one did you hear?", listen: "Listen and choose", spell: "Listen and spell",
};
const SKILL = { dictation: "l", minpair: "l", listen: "l", spell: "l", reorder: "b", match: "r" };
const shuffle = (list, rng) => { const a = list.slice(); for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rng() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; } return a; };

/** The progress key for an item: its word ("v<N>:<id>"), else its grammar point ("g:<id>"), else none. */
export function keyFor(d, level) {
  const w = d.w || (d.type === "forms" ? d.word : null);
  if (w && level) return `v${level}:${w}`;
  const g = d.g || d.grammar;
  return g ? "g:" + g : null;
}

/**
 * mountDrills(host, ctx, items, { level, title, onFinish, onBack, rng }) -> cleanup.
 * onFinish(seeAgain) is called when the set ends; seeAgain lists the items that were wrong or helped.
 */
export function mountDrills(host, ctx, items, opts = {}) {
  const code = ctx.code, rng = typeof opts.rng === "function" ? opts.rng : ctx.rand || Math.random;
  const queue = items.slice(), seeAgain = [], requeued = new Set();
  let pos = 0, cur = null, answered = false, gone = false, getGiven = null, reveal = null;
  const root = h("section", { class: "lpa-drills", "aria-labelledby": "lpaDrillTitle" });
  const where = h("p", { class: "lpa-where" });
  const stage = h("div", { class: "lpa-stage" });
  const out = h("div", { class: "lpa-result", hidden: true });
  const say = live();
  const check = h("button", { type: "button", class: "lpa-go", id: "lpaCheck", onclick: () => settle(false) }, "Check");
  const idk = h("button", { type: "button", class: "lpa-soft", id: "lpaIdk", onclick: () => settle(true) }, "I don't know");
  const next = h("button", { type: "button", class: "lpa-go", id: "lpaNext", hidden: true, onclick: () => advance() }, "Next");
  root.append(h("h3", { id: "lpaDrillTitle", class: "lpa-h", text: opts.title || "Practise" }), where, stage, h("div", { class: "lpa-row" }, check, idk, next), out, say);
  host.appendChild(root);

  function keep(d, result) {
    const key = keyFor(d, opts.level);
    if (key) record(code, key, result === "judge" ? "helped" : result, SKILL[d.type] || "r");
    if (result !== "right" && !seeAgain.some((x) => x.id === d.id)) seeAgain.push(d);
    if (result === "wrong" && !requeued.has(d.id)) { requeued.add(d.id); queue.splice(Math.min(queue.length, pos + 3), 0, d); }
  }
  function showResult(r, d) {
    out.hidden = false; out.textContent = "";
    const head = r.result === "right" ? "That's it." : r.result === "helped" ? "Nearly: that counts." : r.result === "judge" ? "Compare with yours." : "Here is the answer.";
    out.appendChild(h("p", { class: "lpa-result-head", "data-lpa-result": r.result, text: head }));
    if (r.result !== "right" && r.show) {
      const lines = String(r.show).split("\n");
      out.appendChild(h("div", { class: "lpa-show" }, lines.map((l) => h("p", null, tx(code, l)))));
    }
    if (r.diff) out.appendChild(h("p", { class: "lpa-diff" }, "The first difference: yours has ", tx(code, `“${r.diff.got || "…"}”`), ", the sentence has ", tx(code, `“${r.diff.want || "…"}”`), "."));
    if (r.note) out.appendChild(h("p", { class: "lpa-note", text: r.note }));
    if (d.en && d.type !== "translate") out.appendChild(h("p", { class: "lpa-meaning" }, en(d.en)));
    say.textContent = head + (r.note ? " " + r.note : "");
  }
  function settle(gaveUp) {
    if (answered || !cur) return;
    const d = cur;
    let r;
    if (gaveUp) r = { ...checkAnswer(d, d.type === "reorder" || d.type === "match" ? [] : "", code), result: "wrong" };
    else {
      const g = getGiven ? getGiven() : "";
      if (g === undefined) { say.textContent = "Choose or type an answer first, or press “I don't know”."; return; }
      r = checkAnswer(d, g, code);
    }
    answered = true;
    check.hidden = true; idk.hidden = true;
    if (reveal) reveal(r);
    if (r.result === "judge") {
      showResult(r, d);
      const same = h("button", { type: "button", class: "lpa-go", id: "lpaSame", onclick: () => { keep(d, "helped"); judgeDone("Kept as yours.") } }, "Mine means the same");
      const miss = h("button", { type: "button", class: "lpa-soft", id: "lpaMissed", onclick: () => { keep(d, "wrong"); judgeDone("It will come back later in the set.") } }, "I missed it");
      const row = h("div", { class: "lpa-row lpa-judge" }, same, miss);
      out.appendChild(row);
      focus(same);
      function judgeDone(text) { row.remove(); out.appendChild(h("p", { class: "lpa-note", text })); next.hidden = false; focus(next); }
      return;
    }
    keep(d, r.result);
    showResult(r, d);
    next.hidden = false; focus(next);
  }
  function advance() {
    if (gone) return;
    pos++;
    if (pos >= queue.length) return finish();
    show(queue[pos]);
  }
  function finish() {
    root.textContent = "";
    const head = h("h3", { class: "lpa-h", id: "lpaSetDone", text: "Set finished" });
    root.appendChild(head);
    if (seeAgain.length) {
      root.appendChild(h("p", { text: "To see again:" }));
      root.appendChild(h("ul", { class: "lpa-again" }, seeAgain.map((d) => h("li", null, tx(code, promptText(d)), d.en ? h("span", { class: "lpa-again-en" }, " — ", en(d.en)) : null))));
    } else root.appendChild(h("p", { text: "Nothing to look at again from this set." }));
    root.appendChild(h("div", { class: "lpa-row" },
      opts.onAgain ? h("button", { type: "button", class: "lpa-go", id: "lpaAnother", onclick: () => opts.onAgain() }, "Another set") : null,
      opts.onBack ? h("button", { type: "button", class: "lpa-soft", id: "lpaSetBack", onclick: () => opts.onBack() }, "Back") : null));
    if (typeof opts.onFinish === "function") { try { opts.onFinish(seeAgain); } catch (e) { /* ignore */ } }
    focus(head);
  }
  function show(d) {
    cur = d; answered = false; getGiven = null; reveal = null;
    try { ctx.stopSaying(); } catch (e) { /* no speech */ }
    stage.textContent = ""; out.hidden = true; out.textContent = ""; say.textContent = "";
    check.hidden = false; idk.hidden = false; next.hidden = true;
    where.textContent = `${pos + 1} of ${queue.length}`;
    stage.setAttribute("data-lpa-type", d.type);
    const ask = h("p", { class: "lpa-ask", tabindex: "-1", text: ASK[d.type] || "Practise" });
    stage.appendChild(ask);
    (RENDER[d.type] || RENDER.unknown)(d);
    focus(ask);
  }

  // ---- one renderer per type: each draws the item and sets getGiven (undefined = nothing given yet) ----
  const hear = (text, label) => {
    const b = h("button", { type: "button", class: "lpa-go lpa-hear", onclick: () => { try { ctx.stopSaying(); ctx.say(String(text)); } catch (e) { /* no speech */ } } }, label || "Hear it");
    return b;
  };
  const typed = (label, multi, value) => { const t = typing(code, { multi, label, value }); stage.appendChild(t.wrap); return t.input; };
  const RENDER = {
    cloze(d) {
      const n = gapCount(d);
      if (Array.isArray(d.options) && d.options.length && n === 1) {
        stage.appendChild(h("p", { class: "lpa-sentence" }, tx(code, d.t)));
        let picked = null;
        const list = h("div", { class: "lpa-options", role: "group", "aria-label": "Choices" });
        for (const o of shuffle(d.options, rng)) list.appendChild(h("button", { type: "button", class: "lpa-option", "aria-pressed": "false", onclick: (e) => { picked = o; list.querySelectorAll(".lpa-option").forEach((b) => b.setAttribute("aria-pressed", String(b === e.currentTarget))); } }, tx(code, o)));
        stage.appendChild(list);
        getGiven = () => (picked == null ? undefined : [picked]);
      } else {
        const parts = String(d.t || "").split(/_{2,}/), inputs = [];
        const line = h("p", { class: "lpa-sentence lpa-gaps", lang: code, dir: dirOf(code) });
        parts.forEach((p, i) => { line.appendChild(document.createTextNode(p)); if (i < parts.length - 1) { const inp = h("input", { class: "lpa-gap", lang: code, dir: dirOf(code), "aria-label": `Gap ${i + 1}`, autocomplete: "off", autocapitalize: "off", spellcheck: "false", type: "text" }); inputs.push(inp); line.appendChild(inp); } });
        if (!inputs.length) { const inp = h("input", { class: "lpa-gap", lang: code, "aria-label": "Answer", type: "text" }); inputs.push(inp); line.appendChild(inp); }
        stage.appendChild(line);
        let last = inputs[0];
        inputs.forEach((i) => i.addEventListener("focus", () => { last = i; }));
        const proxy = { get selectionStart() { return last.selectionStart; }, get selectionEnd() { return last.selectionEnd; }, get value() { return last.value; }, set value(v) { last.value = v; }, setSelectionRange: (a, b) => last.setSelectionRange(a, b), dispatchEvent: (e) => last.dispatchEvent(e), focus: () => last.focus() };
        const bank = typing(code, {}).wrap.querySelector(".lpa-bank");
        if (bank) { bank.remove(); stage.appendChild(rebank(bank, proxy)); }
        getGiven = () => (inputs.every((i) => !i.value.trim()) ? undefined : inputs.map((i) => i.value));
      }
      if (d.en) stage.appendChild(h("p", { class: "lpa-meaning" }, en(d.en)));
    },
    reorder(d) {
      const tokens = (d.tokens || []).map(String), built = [];
      const line = h("ol", { class: "lpa-built", "aria-label": "Your sentence", lang: code, dir: dirOf(code) });
      const pool = h("ul", { class: "lpa-tiles", "aria-label": "Words", lang: code, dir: dirOf(code) });
      const draw = () => {
        line.textContent = ""; pool.textContent = "";
        built.forEach((i, at) => line.appendChild(h("li", null, h("button", { type: "button", class: "lpa-tile lpa-tile-in", "aria-label": `Take out ${tokens[i]}`, onclick: () => { built.splice(at, 1); draw(); } }, h("bdi", { text: tokens[i] })))));
        shuffled.forEach((i) => { if (!built.includes(i)) pool.appendChild(h("li", null, h("button", { type: "button", class: "lpa-tile", onclick: () => { built.push(i); draw(); const f = pool.querySelector("button"); if (f) f.focus(); } }, h("bdi", { text: tokens[i] })))); });
      };
      let shuffled = shuffle(tokens.map((_, i) => i), rng);
      if (shuffled.every((v, i) => v === i) && tokens.length > 1) shuffled = shuffled.slice(1).concat(shuffled[0]);
      draw();
      stage.append(line, pool);
      if (d.en) stage.appendChild(h("p", { class: "lpa-meaning" }, en(d.en)));
      getGiven = () => (built.length ? built.slice() : undefined);
    },
    match(d) {
      const pairs = (d.pairs || []).filter((p) => Array.isArray(p) && p.length >= 2);
      const rights = shuffle(pairs.map((p) => String(p[1])), rng), chosen = new Map();
      let left = null;
      const lc = h("ul", { class: "lpa-match-l", "aria-label": "Words" }), rc = h("ul", { class: "lpa-match-r", "aria-label": "Meanings" });
      const rightLang = d.kind === "word-en" ? "en" : code;
      const draw = () => {
        lc.textContent = ""; rc.textContent = "";
        pairs.forEach((p) => { const l = String(p[0]), got = chosen.get(l);
          lc.appendChild(h("li", null, h("button", { type: "button", class: "lpa-option" + (left === l ? " is-on" : ""), "aria-pressed": String(left === l), onclick: () => { left = left === l ? null : l; draw(); } },
            tx(code, l), got ? h("span", { class: "lpa-paired" }, " → ", rightLang === "en" ? en(got) : tx(code, got)) : null))); });
        rights.forEach((r) => { const used = Array.from(chosen.values()).includes(r);
          rc.appendChild(h("li", null, h("button", { type: "button", class: "lpa-option" + (used ? " is-used" : ""), "aria-label": (used ? "Used: " : "") + r, onclick: () => {
            if (!left) { say.textContent = "Choose a word on the left first."; return; }
            for (const [k, v] of chosen) if (v === r) chosen.delete(k);
            chosen.set(left, r); left = null; draw(); } }, rightLang === "en" ? en(r) : tx(code, r)))); });
      };
      draw();
      stage.appendChild(h("div", { class: "lpa-match" }, lc, rc));
      getGiven = () => (chosen.size ? Array.from(chosen.entries()) : undefined);
    },
    table(d) {
      const t = d.table || {}, inputs = [];
      if (d.title) stage.appendChild(h("p", { class: "lpa-sub" }, d.title.en ? en(d.title.en) : null));
      const hideKey = new Set((d.hide || []).map((p) => p[0] + ":" + p[1]));
      const table = h("table", { class: "lpa-table" });
      if (t.caption && (t.caption.en || t.caption.t)) table.appendChild(h("caption", null, t.caption.en || t.caption.t));
      table.appendChild(h("thead", null, h("tr", null, h("th", null, ""), (t.cols || []).map((c) => h("th", { scope: "col" }, tx(code, typeof c === "object" ? c.t : c))))));
      const body = h("tbody");
      (t.rows || []).forEach((r, ri) => {
        const tr = h("tr", null, h("th", { scope: "row" }, tx(code, r.h || "")));
        (r.cells || []).forEach((c, ci) => {
          if (hideKey.has(ri + ":" + ci)) { const inp = h("input", { class: "lpa-cell", lang: code, dir: dirOf(code), type: "text", autocomplete: "off", autocapitalize: "off", spellcheck: "false", "aria-label": `${r.h || "row " + (ri + 1)}, ${typeof t.cols?.[ci] === "object" ? t.cols[ci].t : t.cols?.[ci] || "column " + (ci + 1)}` }); inputs.push(inp); tr.appendChild(h("td", null, inp)); }
          else tr.appendChild(h("td", null, tx(code, typeof c === "object" && c ? c.t : c, null, typeof c === "object" && c ? { tr: c.tr } : null)));
        });
        body.appendChild(tr);
      });
      table.appendChild(body);
      stage.appendChild(h("div", { class: "lpa-tablewrap" }, table));
      let last = inputs[0];
      inputs.forEach((i) => i.addEventListener("focus", () => { last = i; }));
      if (last) { const bank = typing(code, {}).wrap.querySelector(".lpa-bank"); if (bank) stage.appendChild(rebank(bank, { get selectionStart() { return last.selectionStart; }, get selectionEnd() { return last.selectionEnd; }, get value() { return last.value; }, set value(v) { last.value = v; }, setSelectionRange: (a, b) => last.setSelectionRange(a, b), dispatchEvent: (e) => last.dispatchEvent(e), focus: () => last.focus() })); }
      getGiven = () => (inputs.every((i) => !i.value.trim()) ? undefined : inputs.map((i) => i.value));
      reveal = (r) => { inputs.forEach((inp, i) => { inp.readOnly = true; const want = (d.answers[i] || [""])[0]; if (r.result !== "right") inp.after(h("span", { class: "lpa-cellwant" }, " ", tx(code, want))); }); };
    },
    forms(d) {
      stage.appendChild(h("p", { class: "lpa-sentence" }, "The ", h("b", { text: d.label }), " of ", tx(code, d.prompt, null, { tr: d.tr }), d.en ? h("span", null, " (", en(d.en), ")") : null));
      const inp = typed("The form");
      getGiven = () => (inp.value.trim() ? [inp.value] : undefined);
    },
    translate(d) {
      const fromT = d.from === "t";
      stage.appendChild(h("p", { class: "lpa-sentence" }, fromT ? tx(code, d.prompt) : en(d.prompt)));
      stage.appendChild(h("p", { class: "lpa-sub", text: fromT ? "Write it in English." : "Write it in the language." }));
      const t = typing(fromT ? "en" : code, { multi: true, label: "Your translation", rows: 2 });
      stage.appendChild(t.wrap);
      getGiven = () => (t.input.value.trim() ? t.input.value : undefined);
    },
    rephrase(d) { RENDER.transform(d); },
    transform(d) {
      stage.appendChild(h("p", { class: "lpa-sentence" }, tx(code, d.prompt)));
      if (d.instruction) stage.appendChild(h("p", { class: "lpa-sub" }, d.instruction.en ? en(d.instruction.en) : null, d.instruction.t && d.instruction.t !== d.instruction.en ? h("span", null, " ", tx(code, d.instruction.t)) : null));
      const inp = typed("Your sentence", true);
      getGiven = () => (inp.value.trim() ? inp.value : undefined);
    },
    fix(d) {
      stage.appendChild(h("p", { class: "lpa-sentence" }, tx(code, d.t)));
      stage.appendChild(h("p", { class: "lpa-sub", text: "One thing in this sentence is wrong. Write the sentence again with it mended." }));
      const inp = typed("The mended sentence", true, d.t);
      getGiven = () => (inp.value.trim() ? inp.value : undefined);
    },
    dictation(d) {
      stage.appendChild(hear(d.t, "Hear the sentence"));
      const slow = h("button", { type: "button", class: "lpa-soft", onclick: () => { try { ctx.stopSaying(); ctx.say(d.t, { slow: true }); } catch (e) { /* ignore */ } } }, "Slowly");
      stage.appendChild(slow);
      const inp = typed("What you heard", true);
      getGiven = () => (inp.value.trim() ? inp.value : undefined);
      try { ctx.say(d.t); } catch (e) { /* no speech */ }
    },
    lookcover(d) {
      const shown = h("p", { class: "lpa-sentence" }, tx(code, d.t, null, { tr: d.tr }));
      const cover = h("button", { type: "button", class: "lpa-go", id: "lpaCover", onclick: () => { shown.hidden = true; cover.hidden = true; wrap.hidden = false; focus(input); } }, "Hide it and write it");
      const t = typing(code, { multi: true, label: "Write it from memory", rows: 2 }), wrap = t.wrap, input = t.input;
      wrap.hidden = true;
      stage.append(shown, cover, wrap);
      getGiven = () => (input.value.trim() ? input.value : undefined);
      reveal = () => { shown.hidden = false; };
    },
    spell(d) {
      stage.appendChild(hear(d.t, "Hear the word"));
      const inp = typed("The spelling");
      getGiven = () => (inp.value.trim() ? inp.value : undefined);
      try { ctx.say(d.t); } catch (e) { /* no speech */ }
    },
    minpair(d) {
      stage.appendChild(hear(d[d.spoken === "b" ? "b" : "a"].t, "Hear it"));
      let picked;
      const list = h("div", { class: "lpa-options", role: "group", "aria-label": "Choices" });
      for (const k of ["a", "b"]) list.appendChild(h("button", { type: "button", class: "lpa-option", "aria-pressed": "false", onclick: (e) => { picked = k; list.querySelectorAll(".lpa-option").forEach((b) => b.setAttribute("aria-pressed", String(b === e.currentTarget))); } }, tx(code, d[k].t), d[k].en ? h("span", null, " ", en(d[k].en)) : null));
      stage.appendChild(list);
      getGiven = () => picked;
      try { ctx.say(d[d.spoken === "b" ? "b" : "a"].t); } catch (e) { /* no speech */ }
    },
    listen(d) {
      if (d.asText || !canSpeak(ctx)) stage.appendChild(h("p", { class: "lpa-sentence" }, tx(code, d.t, null, { tr: d.tr })));
      else { stage.appendChild(hear(d.t, "Hear it")); try { ctx.say(d.t); } catch (e) { /* no speech */ } }
      if (d.q) stage.appendChild(h("p", { class: "lpa-q" }, d.q.t ? tx(code, d.q.t) : null, d.q.en ? h("span", null, " ", en(d.q.en)) : null));
      let picked;
      const list = h("div", { class: "lpa-options", role: "group", "aria-label": "Choices" });
      d.options.forEach((o, i) => list.appendChild(h("button", { type: "button", class: "lpa-option", "aria-pressed": "false", onclick: (e) => { picked = i; list.querySelectorAll(".lpa-option").forEach((b) => b.setAttribute("aria-pressed", String(b === e.currentTarget))); } }, tx(code, o))));
      stage.appendChild(list);
      getGiven = () => picked;
    },
    unknown() { stage.appendChild(h("p", { text: "This item cannot be shown here." })); getGiven = () => ""; },
  };
  function rebank(bank, proxy) {
    bank.querySelectorAll(".lpa-key").forEach((k) => {
      const ch = k.textContent;
      const nk = k.cloneNode(true);
      nk.addEventListener("mousedown", (e) => e.preventDefault());
      nk.addEventListener("click", () => { const s = proxy.selectionStart ?? proxy.value.length, e = proxy.selectionEnd ?? s; proxy.value = proxy.value.slice(0, s) + ch + proxy.value.slice(e); try { proxy.setSelectionRange(s + ch.length, s + ch.length); } catch (err) { /* ignore */ } proxy.focus(); });
      k.replaceWith(nk);
    });
    return bank;
  }

  if (!queue.length) { stage.appendChild(h("p", { text: "There is nothing to practise here yet." })); check.hidden = true; idk.hidden = true; }
  else show(queue[0]);
  // For tests: the item on screen.
  root.__lpa = { current: () => cur, settle, advance };
  return () => { gone = true; try { ctx.stopSaying(); } catch (e) { /* ignore */ } };
}

/** A short line naming an item, for the "to see again" list. */
export function promptText(d) {
  if (d.type === "cloze") return fillGaps(d.t, (d.answers || []).map((a) => (Array.isArray(a) ? a[0] : a)));
  if (d.type === "reorder") return (d.accept && d.accept[0] ? d.accept[0].map((i) => d.tokens[i]) : d.tokens || []).join(" ");
  if (d.type === "match") return (d.pairs || []).map((p) => p[0]).join(", ");
  if (d.type === "table") return (d.answers || []).map((a) => a[0]).join(", ");
  if (d.type === "forms") return `${d.prompt}: ${(d.answers[0] || [""])[0]}`;
  if (d.type === "minpair") return `${d.a.t} / ${d.b.t}`;
  if (d.type === "translate" || d.type === "rephrase" || d.type === "transform") return (d.accept || [d.prompt])[0];
  if (d.type === "fix") return (d.accept || [d.t])[0];
  return d.t || d.prompt || "";
}
