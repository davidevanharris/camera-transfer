// Language Animals levels 3 to 6: the reader (spec section 6, screen 5). The text with its title, a speaker per
// paragraph where there is a voice, tap any word for a small card (meaning, dictionary form, hear it, "Add to my
// words"), then the questions. "Show me where" scrolls to the paragraph that holds an answer.
// Keyboard: every gloss of the text is also listed under "Words in this text", so nothing depends on tapping.
import { h, tx, en, both, speaker, live, focus, dirOf, typing } from "./ui.js";
import { glossAt, tokens, checkQuestion } from "./core.js";
import { isMine, toggleMine, record, markRead } from "./state.js";

const KIND = { dialogue: "Dialogue", message: "Message", reading: "Reading", fieldnote: "Field notes", article: "Article", opinion: "Opinion", datanote: "Data note", essay: "Essay", abstract: "Abstract" };

/** mountReader(host, ctx, { text, unitId, level, index, doc }) -> cleanup. `index` is a wordIndex Map (may be empty). */
export function mountReader(host, ctx, { text, unitId, level, index, doc } = {}) {
  const code = ctx.code, t = text || {};
  const body = Array.isArray(t.body) ? t.body.map(String) : [];
  const root = h("article", { class: "lpa-reader", "data-lpa-text": t.id || "" });
  const say = live();
  const card = h("div", { class: "lpa-gloss", hidden: true, role: "region", "aria-label": "Word card", "aria-live": "polite" });
  const title = h("h3", { class: "lpa-h", tabindex: "-1" }, both(code, t.title));
  root.append(h("p", { class: "lpa-kind", text: KIND[t.kind] || "Text" }), title);
  if (t.invented === true) root.appendChild(h("p", { class: "lpa-invented", text: "A practice text written for this app. The study and its numbers are made up." }));
  if (t.people) root.appendChild(h("p", { class: "lpa-small", text: String(t.people) }));
  const paras = [];
  const trList = Array.isArray(t.tr) ? t.tr : null;
  body.forEach((p, pi) => {
    const para = h("p", { class: "lpa-para", lang: code, dir: dirOf(code), "data-lpa-p": String(pi), tabindex: "-1" });
    const m = t.kind === "dialogue" ? /^([^:：]{1,30})[:：]\s*/.exec(p) : null;
    let at = 0;
    if (m) { para.appendChild(h("b", { class: "lpa-speaker-name", text: m[1] + ": " })); at = m[0].length; }
    for (const k of tokens(p, code, Array.isArray(t.tok) ? t.tok[pi] : null, index)) {
      if (k.start < at) continue;
      if (k.start > at) para.appendChild(document.createTextNode(p.slice(at, k.start)));
      para.appendChild(h("span", { class: "lpa-w", "data-o": String(k.start) }, k.text));
      at = k.end;
    }
    if (at < p.length) para.appendChild(document.createTextNode(p.slice(at)));
    const row = h("div", { class: "lpa-pararow" }, para, speaker(ctx, m ? p.slice(m[0].length) : p, "Hear this paragraph"));
    if (Array.isArray(t.kana) && t.kana[pi]) row.appendChild(h("p", { class: "lpa-tr", lang: "ja-Hira", text: String(t.kana[pi]) }));
    if (trList && trList[pi]) row.appendChild(h("p", { class: "lpa-tr", lang: code + "-Latn", text: String(trList[pi]) }));
    paras.push(para);
    root.appendChild(row);
  });
  root.appendChild(card);
  root.addEventListener("click", (e) => {
    const w = e.target && e.target.closest ? e.target.closest(".lpa-w") : null;
    if (!w || !root.contains(w)) return;
    const pi = Number(w.parentElement.getAttribute("data-lpa-p")), o = Number(w.getAttribute("data-o"));
    openCard(glossAt(t, pi, o, index, code), w.textContent, w.parentElement);
  });
  if (t.table && typeof t.table === "object") root.appendChild(dataTable(code, t.table));

  function openCard(hit, tapped, para) {
    card.textContent = ""; card.hidden = false;
    paras.forEach((p) => p.querySelectorAll(".is-glossed").forEach((x) => x.classList.remove("is-glossed")));
    if (hit && para) para.querySelectorAll(".lpa-w").forEach((x) => { const o = Number(x.getAttribute("data-o")); if (o >= hit.start && o < hit.end) x.classList.add("is-glossed"); });
    const close = h("button", { type: "button", class: "lpa-close", "aria-label": "Close the word card", onclick: () => { card.hidden = true; } }, "✕");
    if (!hit) { card.append(close, h("p", null, tx(code, tapped)), h("p", { text: "No note for this word yet." })); say.textContent = "No note for this word yet."; return; }
    if (hit.from === "gloss") {
      const word = hit.w && index instanceof Map ? findById(index, hit.w) : null;
      card.append(close, h("p", { class: "lpa-gloss-a" }, tx(code, hit.a)), h("p", null, en(hit.en)));
      if (hit.n) card.appendChild(h("p", { class: "lpa-small", text: hit.n }));
      if (word) addWordBits(word.word, word.level);
      else { const sp = speaker(ctx, hit.a, "Hear it"); if (sp) card.appendChild(sp); } // null when there is no voice
      say.textContent = hit.a + ": " + hit.en;
    } else {
      card.append(close, h("p", { class: "lpa-gloss-a" }, tx(code, tapped)));
      const w = hit.word || {};
      card.appendChild(h("p", null, en(w.en || "")));
      addWordBits(w, hit.level);
      say.textContent = tapped + ": " + (w.en || "");
    }
  }
  function addWordBits(w, lv) {
    if (w.t) card.appendChild(h("p", { class: "lpa-small" }, "Dictionary form: ", tx(code, w.t, null, { tr: w.tr })));
    if (w.say && !ctx.hasVoice) card.appendChild(h("p", { class: "lpa-small" }, "Say it like this: ", w.say));
    const sp = speaker(ctx, w.t, "Hear it"); if (sp) card.appendChild(sp);
    if (w.id && lv >= 1) {
      const key = lv >= 3 ? `v${lv}:${w.id}` : `w:${w.id}`;
      const btn = h("button", { type: "button", class: "lpa-soft", "aria-pressed": String(isMine(code, key)), onclick: () => {
        const on = toggleMine(code, key); btn.setAttribute("aria-pressed", String(on)); btn.textContent = on ? "In my words" : "Add to my words";
        if (on) record(code, key, "seen", "r");
        say.textContent = on ? "Added to your words." : "Taken out of your words.";
      } }, isMine(code, key) ? "In my words" : "Add to my words");
      card.appendChild(btn);
    }
  }

  // ---- words in this text (the keyboard way in) ----
  const glosses = Array.isArray(t.gloss) ? t.gloss.filter((g) => g && g.a) : [];
  if (glosses.length) root.appendChild(h("details", { class: "lpa-details" }, h("summary", { text: "Words in this text" }),
    h("dl", { class: "lpa-glosslist" }, glosses.flatMap((g) => [h("dt", null, tx(code, g.a)), h("dd", null, en(g.en), g.n ? h("span", { class: "lpa-small" }, " ", (g.n && g.n.en) || String(g.n)) : null)]))));
  const facts = Array.isArray(t.facts) ? t.facts.filter((f) => f && f.claim) : [];
  if (facts.length) {
    const srcName = (id) => { const s = doc && Array.isArray(doc.src) ? doc.src.find((x) => x && x.id === id) : null; return s ? [s.what || s.title || s.name || id, s.year].filter(Boolean).join(", ") : String(id || ""); };
    root.appendChild(h("details", { class: "lpa-details" }, h("summary", { text: "Where the facts come from" }),
      h("ul", null, facts.map((f) => h("li", null, en(f.claim), h("span", { class: "lpa-small" }, ` (${srcName(f.src)}${f.year && !String(srcName(f.src)).includes(String(f.year)) ? ", " + f.year : ""})`))))));
  }

  // ---- questions ----
  const qs = Array.isArray(t.questions) ? t.questions.filter((q) => q && q.type) : [];
  if (qs.length) {
    root.appendChild(h("h4", { class: "lpa-h4", text: "Questions" }));
    qs.forEach((q, qi) => root.appendChild(question(q, qi)));
  }
  root.appendChild(say);
  host.appendChild(root);
  if (unitId && t.id) markRead(code, unitId, t.id);
  focus(title);

  function question(q, qi) {
    const box = h("div", { class: "lpa-question", "data-lpa-q": q.id || String(qi) });
    const res = h("div", { class: "lpa-qres", hidden: true });
    box.appendChild(h("p", { class: "lpa-q" }, `${qi + 1}. `, q.q && q.q.t ? tx(code, q.q.t, null, { tr: q.q.tr }) : null, q.q && q.q.en ? h("span", { class: "lpa-q-en" }, " ", en(q.q.en)) : null));
    let done = false;
    const answer = (given) => {
      if (done) return;
      const r = checkQuestion(q, given, code);
      done = true;
      res.hidden = false; res.textContent = "";
      const head = r.result === "right" ? "That's it." : r.result === "helped" ? "Nearly: that counts." : r.result === "judge" ? "Compare with yours." : "Not this time.";
      res.appendChild(h("p", { class: "lpa-result-head", "data-lpa-result": r.result, text: head }));
      if (r.result !== "right" && r.show) res.appendChild(h("p", null, q.type === "truefalse" ? en(r.show) : tx(code, r.show)));
      if (r.note) res.appendChild(h("p", { class: "lpa-note", text: r.note }));
      if (Number.isInteger(Number(q.where)) && paras[Number(q.where)]) res.appendChild(h("button", { type: "button", class: "lpa-soft", onclick: () => showWhere(Number(q.where)) }, "Show me where"));
      box.querySelectorAll("button.lpa-option, .lpa-qgo").forEach((b) => { b.disabled = true; });
      say.textContent = head;
    };
    if (q.type === "choice" || q.type === "truefalse") {
      const opts = q.type === "truefalse" ? [["True", true], ["False", false]] : (q.options || []).map((o, i) => [o, i]);
      box.appendChild(h("div", { class: "lpa-options", role: "group", "aria-label": "Choices" }, opts.map(([label, v]) => h("button", { type: "button", class: "lpa-option", onclick: () => answer(v) }, q.type === "truefalse" ? en(label) : tx(code, label)))));
    } else if (q.type === "order") {
      const picked = [], line = h("ol", { class: "lpa-built" });
      const pool = h("div", { class: "lpa-options" }, (q.options || []).map((o, i) => h("button", { type: "button", class: "lpa-option", onclick: (e) => { if (done || picked.includes(i)) return; picked.push(i); e.currentTarget.disabled = true; line.appendChild(h("li", null, tx(code, o))); if (picked.length === q.options.length) answer(picked); } }, tx(code, o))));
      box.append(h("p", { class: "lpa-sub", text: "Tap them in the order they happen." }), pool, line);
    } else if (q.type === "short") {
      const tp = typing(code, { label: "Your answer" });
      box.append(tp.wrap, h("button", { type: "button", class: "lpa-go lpa-qgo", onclick: () => { if (tp.input.value.trim()) answer(tp.input.value); } }, "Check"));
    }
    box.appendChild(res);
    return box;
  }
  function showWhere(i) {
    const p = paras[i]; if (!p) return;
    paras.forEach((x) => x.classList.remove("is-where"));
    p.classList.add("is-where");
    try { p.scrollIntoView({ block: "center", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" }); } catch (e) { /* ignore */ }
    focus(p);
  }
  return () => { try { ctx.stopSaying(); } catch (e) { /* ignore */ } };
}

function findById(index, id) {
  for (const list of index.values()) for (const x of list) if (x.word && x.word.id === id) return x;
  return null;
}
/** A data note's table: { caption, cols, rows: [{ h, cells }], src }. */
export function dataTable(code, t) {
  const table = h("table", { class: "lpa-table" });
  const cap = t.caption && typeof t.caption === "object" ? t.caption.en || t.caption.t : t.caption;
  if (cap) table.appendChild(h("caption", { text: String(cap) }));
  table.appendChild(h("thead", null, h("tr", null, h("th", null, ""), (t.cols || []).map((c) => h("th", { scope: "col" }, tx(code, typeof c === "object" && c ? c.t : c))))));
  table.appendChild(h("tbody", null, (t.rows || []).map((r) => h("tr", null, h("th", { scope: "row" }, tx(code, r && r.h)), ((r && r.cells) || []).map((c) => h("td", null, tx(code, typeof c === "object" && c ? c.t : c)))))));
  return h("div", { class: "lpa-tablewrap" }, table, t.src === "invented" ? h("p", { class: "lpa-small", text: "Made-up numbers for practice." }) : null);
}
