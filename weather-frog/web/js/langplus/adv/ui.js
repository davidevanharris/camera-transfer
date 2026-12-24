// Language Animals levels 3 to 6: small pieces shared by the screens (elements, text in the language, the letter
// bank, the speaker button, the style sheet). Text-first, keyboard reachable, language marked on every piece of
// target text, Hebrew right to left inside <bdi>.
export const CSS_ID = "lpAdvCss", CSS_HREF = "css/langplus-advanced.css";
import { NAMES as LANG_NAMES, isRTL, isVoiceless } from "../script.js";
export const NAMES = Object.fromEntries(Object.entries(LANG_NAMES).map(([c, n]) => [c, n.en])); // every language the app knows (script.js)

export function h(tag, attrs, ...children) {
  const el = document.createElement(tag);
  for (const k of Object.keys(attrs || {})) {
    const v = attrs[k];
    if (v == null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), v);
    else if (k === "class") el.className = v;
    else if (k === "text") el.textContent = v;
    else if (k === "hidden") el.hidden = !!v;
    else el.setAttribute(k, v === true ? "" : String(v));
  }
  for (const c of children.flat(Infinity)) { if (c == null || c === false) continue; el.appendChild(typeof c === "object" ? c : document.createTextNode(String(c))); }
  return el;
}
export function addStyle() {
  if (typeof document === "undefined" || document.getElementById(CSS_ID)) return;
  document.head.appendChild(h("link", { id: CSS_ID, rel: "stylesheet", href: CSS_HREF }));
}
export const dirOf = (code) => (isRTL(code) ? "rtl" : "ltr"); // Hebrew, Arabic, Egyptian Arabic, Urdu
/** A piece of text in the language: <bdi lang dir>. `extra` may hold tr (romanised) shown under it. */
export function tx(code, text, cls, extra) {
  const b = h("bdi", { lang: code, dir: dirOf(code), class: "lpa-t" + (cls ? " " + cls : "") }, String(text == null ? "" : text));
  if (extra && extra.tr) return h("span", { class: "lpa-tw" }, b, h("span", { class: "lpa-tr", lang: code + "-Latn", text: extra.tr }));
  return b;
}
export const en = (text, cls) => h("span", { class: "lpa-en" + (cls ? " " + cls : ""), lang: "en", text: String(text == null ? "" : text) });
/** Two-language title objects { en, t } as one line each. */
export function both(code, o, tag = "span") {
  if (!o || typeof o !== "object") return h(tag, { text: String(o || "") });
  return h(tag, { class: "lpa-both" }, o.t ? tx(code, o.t, "lpa-both-t", { tr: o.tr }) : null, o.en ? en(o.en, "lpa-both-en") : null);
}
export const canSpeak = (ctx) => { try { return !!ctx && !isVoiceless(ctx.code) && ctx.hasVoice === true && typeof ctx.say === "function"; } catch (e) { return false; } };
const SPEAKER = '<svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true" focusable="false"><path d="M4 9v6h4l5 4V5L8 9H4z" fill="currentColor"/><path d="M16 8.5a5 5 0 0 1 0 7M18.5 6a8.5 8.5 0 0 1 0 12" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/></svg>';
/** A speaker button for a piece of text, or null when there is no voice for this language. */
export function speaker(ctx, text, label = "Hear it") {
  if (!canSpeak(ctx) || !text) return null;
  const b = h("button", { type: "button", class: "lpa-speak", "aria-label": label, onclick: () => { try { ctx.stopSaying(); ctx.say(String(text)); } catch (e) { /* no speech */ } } });
  b.innerHTML = SPEAKER;
  return b;
}

// The special letters of each language. Russian and Hebrew get the whole alphabet (as well as the system keyboard).
const BANKS = {
  es: "á é í ó ú ü ñ ¿ ¡", fr: "à â æ ç é è ê ë î ï ô œ ù û ü ÿ « »", pt: "á à â ã ç é ê í ó ô õ ú ü", it: "à è é ì í î ò ó ù ú",
  en: "", bzj: "",
  ru: "а б в г д е ё ж з и й к л м н о п р с т у ф х ц ч ш щ ъ ы ь э ю я",
  he: "א ב ג ד ה ו ז ח ט י כ ך ל מ ם נ ן ס ע פ ף צ ץ ק ר ש ת ־ ׳",
  // Added with levels 3 to 6 for 15 more languages. A key starting with ◌ types only its mark (a vowel sign or tone mark).
  de: "ä ö ü ß Ä Ö Ü „ “", tr: "ç ğ ı İ ö ş ü â Ç Ğ Ö Ş Ü", vi: "ă â đ ê ô ơ ư Đ ◌̀ ◌́ ◌̉ ◌̃ ◌̣", ha: "ɓ ɗ ƙ ƴ ʼ Ɓ Ɗ Ƙ",
  id: "", pcm: "", zh: "", ja: "",
  ar: "ء آ أ ؤ إ ئ ا ب ة ت ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ه و ى ي ◌َ ◌ُ ◌ِ ◌ّ ◌ْ ◌ً ◌ٌ ◌ٍ ؟ ، ؛",
  arz: "ء آ أ إ ا ب ة ت ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ه و ى ي ؟ ،",
  ur: "ا آ ب پ ت ٹ ث ج چ ح خ د ڈ ذ ر ڑ ز ژ س ش ص ض ط ظ ع غ ف ق ک گ ل م ن ں و ہ ھ ء ی ے ۔ ؟ ،",
  hi: "अ आ इ ई उ ऊ ऋ ए ऐ ओ औ क ख ग घ ङ च छ ज झ ञ ट ठ ड ढ ण त थ द ध न प फ ब भ म य र ल व श ष स ह ◌ा ◌ि ◌ी ◌ु ◌ू ◌ृ ◌े ◌ै ◌ो ◌ौ ◌ं ◌ँ ◌ः ◌् ◌़ ।",
  mr: "अ आ इ ई उ ऊ ऋ ए ऐ ओ औ क ख ग घ ङ च छ ज झ ञ ट ठ ड ढ ण त थ द ध न प फ ब भ म य र ल व श ष स ह ळ ◌ा ◌ि ◌ी ◌ु ◌ू ◌ृ ◌े ◌ै ◌ो ◌ौ ◌ं ◌ँ ◌ः ◌्",
  bn: "অ আ ই ঈ উ ঊ ঋ এ ঐ ও ঔ ক খ গ ঘ ঙ চ ছ জ ঝ ঞ ট ঠ ড ঢ ণ ত থ দ ধ ন প ফ ব ভ ম য র ল শ ষ স হ ড় ঢ় য় ৎ ◌া ◌ি ◌ী ◌ু ◌ূ ◌ৃ ◌ে ◌ৈ ◌ো ◌ৌ ◌ং ◌ঁ ◌ঃ ◌্ ।",
  te: "అ ఆ ఇ ఈ ఉ ఊ ఋ ఎ ఏ ఐ ఒ ఓ ఔ క ఖ గ ఘ ఙ చ ఛ జ ఝ ఞ ట ఠ డ ఢ ణ త థ ద ధ న ప ఫ బ భ మ య ర ల వ శ ష స హ ళ ఱ ◌ా ◌ి ◌ీ ◌ు ◌ూ ◌ృ ◌ె ◌ే ◌ై ◌ొ ◌ో ◌ౌ ◌ం ◌ః ◌్",
};
export const bankLetters = (code) => (BANKS[code] || "").split(" ").filter(Boolean);
/** The letter bank under a typing box: each key types its letter where the caret is. Null when the language needs none. */
export function letterBank(code, input) {
  const letters = bankLetters(code);
  if (!letters.length || !input) return null;
  const box = h("div", { class: "lpa-bank" + (letters.length > 20 ? " lpa-bank-full" : ""), role: "group", "aria-label": "Letters" });
  for (const ch of letters) {
    const ins = ch.startsWith("\u25CC") ? ch.slice(1) : ch;
    box.appendChild(h("button", { type: "button", class: "lpa-key", lang: code, "aria-label": ins === ch ? `Type ${ch}` : `Add the mark ${ch}`, onmousedown: (e) => e.preventDefault(), onclick: () => {
      const s = input.selectionStart == null ? input.value.length : input.selectionStart, e = input.selectionEnd == null ? s : input.selectionEnd;
      input.value = input.value.slice(0, s) + ins + input.value.slice(e);
      try { input.setSelectionRange(s + ins.length, s + ins.length); } catch (err) { /* ignore */ }
      input.dispatchEvent(new Event("input", { bubbles: true }));
      try { input.focus(); } catch (err) { /* ignore */ }
    } }, h("bdi", { dir: dirOf(code), text: ch })));
  }
  return box;
}
/** A typing box in the language (input or textarea) with its letter bank. Returns { wrap, input }. */
export function typing(code, { multi = false, label = "Your answer", value = "", rows = 3, id } = {}) {
  const input = h(multi ? "textarea" : "input", { class: "lpa-input", lang: code, dir: dirOf(code), "aria-label": label, autocomplete: "off", autocapitalize: "off", spellcheck: "false", rows: multi ? rows : null, type: multi ? null : "text", id });
  input.value = value;
  const wrap = h("div", { class: "lpa-typing" }, input, letterBank(code, input));
  return { wrap, input };
}
export function notChecked(doc, code) {
  if (doc && doc.reviewed === true) return null;
  return h("p", { class: "la-note la-notchecked lpa-notchecked", text: `Not yet checked by speakers of ${NAMES[code] || "this language"}. Tell a grown-up if something looks wrong.` });
}
export function live() { return h("p", { class: "lpa-sr", role: "status", "aria-live": "polite" }); }
export function focus(el) { if (!el) return; if (!el.hasAttribute("tabindex") && !/^(BUTTON|INPUT|TEXTAREA|A|SELECT)$/.test(el.tagName)) el.setAttribute("tabindex", "-1"); try { el.focus({ preventScroll: false }); } catch (e) { /* ignore */ } }
export const reduceMotion = () => { try { return window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) { return false; } };
