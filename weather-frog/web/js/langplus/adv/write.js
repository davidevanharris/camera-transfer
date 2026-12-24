// Language Animals levels 3 to 6: the writing desk (spec section 5). Guided writing with a checklist and a model
// answer. It never marks the writing: "Check my draft" only mirrors it back (how many words, which of the listed
// words appear, the longest sentences, words used four times or more), with no colours for good or bad.
// The draft is kept on this device as it is typed; "Copy my text" is the only way it leaves the page.
import { h, tx, en, typing, live, focus, dirOf } from "./ui.js";
import { mirror } from "./core.js";
import { draft, saveDraft, deleteDraft, markWrote } from "./state.js";

/** mountDesk(host, ctx, { writing, unit }) -> cleanup. */
export function mountDesk(host, ctx, { writing, unit } = {}) {
  const code = ctx.code, w = writing || {}, id = w.id || "w";
  const kept = draft(code, id);
  const checklist = Array.isArray(w.checklist) ? w.checklist.filter((c) => c && (c.en || c.t)) : [];
  let ticks = checklist.map((_, i) => kept.ticks[i] === true);
  const say = live();
  const root = h("section", { class: "lpa-desk", "aria-labelledby": "lpaDeskTitle", "data-lpa-writing": id });
  const title = h("h3", { class: "lpa-h", id: "lpaDeskTitle", tabindex: "-1", text: "Writing desk" });
  root.appendChild(title);
  if (w.prompt) root.appendChild(h("div", { class: "lpa-prompt" }, w.prompt.en ? h("p", null, en(w.prompt.en)) : null, w.prompt.t && w.prompt.t !== w.prompt.en ? h("p", null, tx(code, w.prompt.t)) : null));
  const byChars = (code === "zh" || code === "ja") && Array.isArray(w.chars) && w.chars.length >= 2;
  const unitWord = byChars ? "characters" : "words";
  const range = byChars ? w.chars : Array.isArray(w.words) && w.words.length >= 2 ? w.words : null;
  if (range) root.appendChild(h("p", { class: "lpa-small", text: `Length: about ${range[0]} to ${range[1]} ${unitWord}.` }));
  const useful = Array.isArray(w.useful) ? w.useful.filter((u) => u && u.t) : [];
  if (useful.length) root.appendChild(h("details", { class: "lpa-details", open: true }, h("summary", { text: "Useful phrases" }),
    h("ul", { class: "lpa-useful" }, useful.map((u) => h("li", null, tx(code, u.t), u.en ? h("span", null, " — ", en(u.en)) : null, u.note ? h("span", { class: "lpa-small" }, ` (${u.note})`) : null)))));
  const words = unit && Array.isArray(unit.words) ? unit.words.filter((x) => x && x.t) : [];
  if (words.length) root.appendChild(h("details", { class: "lpa-details" }, h("summary", { text: "This unit's words" }),
    h("ul", { class: "lpa-wordlist lpa-compact" }, words.map((x) => h("li", null, tx(code, x.t), " — ", en(x.en || ""))))));

  const tp = typing(code, { multi: true, label: "Your text", value: kept.text, rows: 10, id: "lpaDraft" });
  const saved = h("p", { class: "lpa-small lpa-saved", "aria-live": "polite", text: kept.text ? "Your draft is kept on this device." : "" });
  let timer = 0;
  tp.input.addEventListener("input", () => {
    clearTimeout(timer);
    timer = setTimeout(() => { saveDraft(code, id, { text: tp.input.value, ticks }); saved.textContent = "Your draft is kept on this device."; }, 300);
  });
  root.append(h("label", { class: "lpa-label", for: "lpaDraft", text: "Your text" }), tp.wrap, saved);

  const out = h("div", { class: "lpa-mirror", hidden: true });
  const model = h("div", { class: "lpa-model", hidden: true });
  const checkBtn = h("button", { type: "button", class: "lpa-go", id: "lpaMirror", onclick: () => showMirror() }, "Check my draft");
  const modelBtn = w.model && w.model.t ? h("button", { type: "button", class: "lpa-soft", id: "lpaModel", "aria-expanded": "false", onclick: () => toggleModel() }, "Show a model answer") : null;
  const copyBtn = h("button", { type: "button", class: "lpa-soft", id: "lpaCopy", onclick: () => copy() }, "Copy my text");
  root.append(h("div", { class: "lpa-row" }, checkBtn, modelBtn, copyBtn), out);

  if (checklist.length) {
    root.appendChild(h("h4", { class: "lpa-h4", text: "Checklist" }));
    root.appendChild(h("p", { class: "lpa-small", text: "Tick each line yourself when your text does it." }));
    root.appendChild(h("ul", { class: "lpa-checklist" }, checklist.map((c, i) => {
      const box = h("input", { type: "checkbox", id: `lpaTick${i}` });
      box.checked = ticks[i];
      box.addEventListener("change", () => { ticks[i] = box.checked; saveDraft(code, id, { text: tp.input.value, ticks }); });
      return h("li", null, box, h("label", { for: `lpaTick${i}` }, c.en ? en(c.en) : null, c.t && c.t !== c.en ? h("span", null, " ", tx(code, c.t)) : null));
    })));
  }
  root.appendChild(model);
  const zone = h("div", { class: "lpa-row" });
  const del = h("button", { type: "button", class: "lpa-soft", id: "lpaDeleteDraft", onclick: () => confirmDelete() }, "Delete this draft");
  zone.appendChild(del);
  root.append(zone, say);
  host.appendChild(root);
  focus(title);

  function showMirror() {
    const m = mirror(tp.input.value, w, code);
    if (tp.input.value.trim() && unit && unit.id) markWrote(code, unit.id, id);
    out.hidden = false; out.textContent = "";
    out.appendChild(h("h4", { class: "lpa-h4", text: "What your draft has" }));
    const unitName = m.unit === "chars" ? "characters" : "words";
    const len = m.min != null ? `${m.count} ${unitName}. The task asks for about ${m.min} to ${m.max}.` : `${m.count} ${unitName}.`;
    out.appendChild(h("p", { "data-lpa-count": String(m.count), text: len }));
    out.appendChild(h("p", null, m.used.length ? h("span", null, "You used: ", m.used.map((u, i) => [i ? ", " : "", tx(code, u)])) : "None of the listed words appear yet."));
    if (m.longest.length) out.appendChild(h("div", null, h("p", { text: "Your longest sentences:" }), h("ol", { class: "lpa-longest" }, m.longest.map((s) => h("li", null, tx(code, s.text), h("span", { class: "lpa-small" }, ` (${s.words} ${unitName})`))))));
    if (m.repeats.length) out.appendChild(h("p", null, "Words you used four times or more: ", m.repeats.map((r, i) => [i ? ", " : "", tx(code, r.word), ` (${r.n})`])));
    say.textContent = len;
    focus(out.querySelector("h4"));
  }
  function toggleModel() {
    const open = model.hidden;
    model.hidden = !open;
    modelBtn.setAttribute("aria-expanded", String(open));
    modelBtn.textContent = open ? "Hide the model answer" : "Show a model answer";
    if (open && !model.firstChild) {
      model.append(h("h4", { class: "lpa-h4", text: "A model answer" }), h("p", { class: "lpa-small", text: "One way to write it. Yours can be different." }),
        h("p", { class: "lpa-modeltext", lang: code, dir: dirOf(code) }, tx(code, w.model.t)),
        w.model.en && w.model.en !== w.model.t ? h("details", { class: "lpa-details" }, h("summary", { text: "In English" }), h("p", null, en(w.model.en))) : null);
    }
    if (open) focus(model.querySelector("h4"));
  }
  async function copy() {
    const text = tp.input.value;
    try { await navigator.clipboard.writeText(text); say.textContent = "Your text is copied."; }
    catch (e) { try { tp.input.select(); document.execCommand("copy"); say.textContent = "Your text is copied."; } catch (err) { say.textContent = "Copying is not possible here. Select the text and copy it yourself."; } }
  }
  function confirmDelete() {
    zone.textContent = "";
    const keep = h("button", { type: "button", class: "lpa-go", onclick: () => { zone.textContent = ""; zone.appendChild(del); focus(del); say.textContent = "Nothing was deleted."; } }, "Keep it");
    zone.append(h("p", { text: "Delete this draft from this device? It cannot be brought back." }), keep,
      h("button", { type: "button", class: "lpa-soft", id: "lpaDeleteYes", onclick: () => { deleteDraft(code, id); tp.input.value = ""; ticks = ticks.map(() => false); root.querySelectorAll(".lpa-checklist input").forEach((b) => { b.checked = false; }); zone.textContent = ""; zone.appendChild(del); saved.textContent = ""; say.textContent = "The draft is deleted."; focus(tp.input); } }, "Delete"));
    focus(keep);
  }
  return () => { clearTimeout(timer); if (tp.input.value !== kept.text || timer) saveDraft(code, id, { text: tp.input.value, ticks }); };
}
