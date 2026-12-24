// Part "Words": hello and thank you in the country's languages, with a sound guide, and a speak button when the
// device itself has a voice for that language. If the language is in Language Animals, a button goes there.
import { el, partData, list, voiceFor, speakIn, say, endMark, soft, COMING } from "../gc-kit.js";

export default {
  id: "words", kind: "part", title: "Words", icon: "emoji:💬", minBand: 1,
  available(ctx) { const w = partData(ctx, "words"); return !!w && list(w.languages).length > 0; },
  mount(host, ctx) {
    const w = partData(ctx, "words") || {};
    const box = el("div", { class: "gc-wordspart" });
    for (const lang of list(w.languages)) {
      if (!lang || !lang.code) continue;
      const sec = el("section", { class: "gc-lang", "data-lang": lang.code });
      sec.appendChild(el("h4", { class: "gc-sub" }, lang.name || lang.code));
      const ul = el("ul", { class: "gc-word-list" });
      for (const it of list(lang.items)) {
        if (!it || !it.t) continue;
        const voice = voiceFor(lang.code);
        ul.appendChild(el("li", { class: "gc-word", "data-src": it.src || "" },
          el("span", { class: "gc-word-t", lang: lang.code }, it.t),
          it.tr ? el("span", { class: "gc-word-tr" }, ` (${it.tr})`) : null,
          it.en ? el("span", { class: "gc-word-en" }, ` means "${it.en}"`) : null,
          it.say ? el("span", { class: "gc-word-say" }, ` Say it: ${it.say}`) : null,
          voice ? el("button", { type: "button", class: "gc-btn gc-speak", "aria-label": `Hear ${it.t}`, onclick: () => { if (!speakIn(lang.code, it.t)) say(ctx, it.say || it.t); } }, "🔊 Hear it") : null));
      }
      sec.appendChild(ul.children.length ? ul : soft(COMING));
      if (lang.inLanguageAnimals === true && typeof ctx.openLanguage === "function") {
        sec.appendChild(el("button", { type: "button", class: "gc-btn gc-btn-main gc-tolang", onclick: () => ctx.openLanguage(lang.code) },
          `Learn more ${lang.name || ""} in Language Animals`.replace("  ", " ")));
      }
      box.appendChild(sec);
    }
    if (!box.children.length) box.appendChild(soft(COMING));
    box.appendChild(endMark());
    host.appendChild(box);
    return () => box.remove();
  },
};
