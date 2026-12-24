// Language Animals: how each language is written, in one place for every game.
//   - letters as a reader sees them (grapheme clusters): a Devanagari, Bengali or Telugu letter with its vowel
//     sign and any joined consonant, an Arabic or Hebrew letter with its vowel marks, one Chinese character,
//     one kana, an accented Latin letter: each is ONE letter tile;
//   - words: split on spaces, except in languages written without spaces (Chinese, Japanese), where a sentence is
//     cut at the words the content file itself has (its animal names, words, and the fixed text of a sentence
//     pattern between its {slots}), never at random characters;
//   - which languages run right to left and which have no computer voice on any device.
// Pure functions: no page, no network. The iPhone app has the same rules in LangScript (Core/LanguagePack.swift).

/** Names of every language the app knows, in English and in the language itself. A file's own "language" block wins. */
export const NAMES = {
  en: { en: "English", own: "English" },
  zh: { en: "Chinese", own: "中文" },
  hi: { en: "Hindi", own: "हिन्दी" },
  es: { en: "Spanish", own: "Español" },
  ar: { en: "Arabic", own: "العربية" },
  fr: { en: "French", own: "Français" },
  bn: { en: "Bengali", own: "বাংলা" },
  pt: { en: "Portuguese", own: "Português" },
  ru: { en: "Russian", own: "Русский" },
  id: { en: "Indonesian", own: "Bahasa Indonesia" },
  ur: { en: "Urdu", own: "اردو" },
  de: { en: "German", own: "Deutsch" },
  ja: { en: "Japanese", own: "日本語" },
  pcm: { en: "Nigerian Pidgin", own: "Naijá" },
  arz: { en: "Egyptian Arabic", own: "مصرى" },
  mr: { en: "Marathi", own: "मराठी" },
  vi: { en: "Vietnamese", own: "Tiếng Việt" },
  te: { en: "Telugu", own: "తెలుగు" },
  ha: { en: "Hausa", own: "Hausa" },
  tr: { en: "Turkish", own: "Türkçe" },
  it: { en: "Italian", own: "Italiano" },
  he: { en: "Hebrew", own: "עברית" },
  bzj: { en: "Belize Kriol", own: "Bileez Kriol" },
};
/** The voices to try for each language, best first. An empty list: no device has a voice for it. */
export const VOICES = {
  en: ["en-US", "en-GB", "en-AU", "en"], zh: ["zh-CN", "zh"], hi: ["hi-IN", "hi"], es: ["es-MX", "es-US", "es"],
  ar: ["ar-SA", "ar"], fr: ["fr-FR", "fr"], bn: ["bn-IN", "bn-BD", "bn"], pt: ["pt-BR", "pt"], ru: ["ru-RU", "ru"],
  id: ["id-ID", "id"], ur: ["ur-PK", "ur"], de: ["de-DE", "de"], ja: ["ja-JP", "ja"], pcm: [], arz: [],
  mr: ["mr-IN", "mr"], vi: ["vi-VN", "vi"], te: ["te-IN", "te"], ha: [], tr: ["tr-TR", "tr"], it: ["it-IT", "it"],
  he: ["he-IL", "he"], bzj: [],
};
/** Languages with no computer voice anywhere: pictures, text and the "say it like this" guide only. */
export const VOICELESS = new Set(["bzj", "pcm", "arz", "ha"]);
/** Languages written from right to left. */
export const RTL = new Set(["he", "ar", "arz", "ur", "fa", "yi"]);
/** Languages written without spaces between words. */
export const NO_SPACES = new Set(["zh", "ja"]);

export const baseCode = (code) => { const p = String(code || "").toLowerCase().split(/[-_]/)[0]; return p === "iw" ? "he" : p; };
export const nameOf = (code) => (NAMES[baseCode(code)] || { en: String(code || "").toUpperCase() }).en;
export const isVoiceless = (code) => VOICELESS.has(baseCode(code));
export const isRTL = (code) => RTL.has(baseCode(code));
export const noSpaces = (code) => NO_SPACES.has(baseCode(code));
/** What goes between two words when they are put back together: a space, or nothing in Chinese and Japanese. */
export const joiner = (code) => (noSpaces(code) ? "" : " ");
/** Words joined back into a line for the language. */
export const joinWords = (list, code) => (list || []).join(joiner(code));
/** The line on the games' hub when nothing can be read aloud. */
export function noVoiceLine(code, lang) {
  return isVoiceless(code) ? `${lang || nameOf(code)} has no computer voice yet. A grown-up can read the sound guide aloud.`
    : `This device has no ${lang || "matching"} voice. A grown-up can read the sound guide aloud.`;
}

const MARK = /\p{M}/u;
const LETTER = /[\p{L}\p{N}]/u;
// A virama (halant) joins the next consonant to this letter: क्ष, ক্ষ, క్ష are one letter for a reader.
const VIRAMA = /[\u094D\u09CD\u0A4D\u0ACD\u0B4D\u0BCD\u0C4D\u0CCD\u0D4D]/u;
const JOINERS = /[\u200C\u200D\uFE0E\uFE0F]/u;
let segmenter = null;
try { if (typeof Intl !== "undefined" && typeof Intl.Segmenter === "function") segmenter = new Intl.Segmenter(undefined, { granularity: "grapheme" }); } catch (e) { segmenter = null; }

/** graphemes(text) -> the letters as a reader sees them, in logical order. Works without Intl.Segmenter too. */
export function graphemes(text, { fallback = false } = {}) {
  const s = String(text == null ? "" : text).normalize("NFC");
  if (!s) return [];
  let out;
  if (segmenter && !fallback) out = Array.from(segmenter.segment(s), (x) => x.segment);
  else {
    out = [];
    for (const ch of s) {
      const n = out.length, last = n ? out[n - 1] : "";
      if (n && (MARK.test(ch) || JOINERS.test(ch) || /\u200D$/u.test(last))) out[n - 1] += ch;
      else out.push(ch);
    }
  }
  // Older engines split at a virama; join the consonant after it to the letter before (Devanagari, Bengali, Telugu…).
  const joined = [];
  for (const g of out) {
    const n = joined.length;
    if (n && VIRAMA.test(Array.from(joined[n - 1]).pop() || "") && LETTER.test(g)) joined[n - 1] += g;
    else joined.push(g);
  }
  return joined;
}
export const isLetterCluster = (g) => LETTER.test(Array.from(String(g || ""))[0] || "");
/** Hebrew and Arabic letters are compared without their vowel marks; every other script keeps its signs. */
export function plainLetter(g) {
  const s = String(g || "").normalize("NFC"), first = Array.from(s)[0] || "";
  if (/[\p{Script=Hebrew}\p{Script=Arabic}]/u.test(first)) return Array.from(s).filter((ch) => !MARK.test(ch)).join("");
  return s.toLowerCase();
}
/** True for Chinese characters (kanji in Japanese): a single character is not a letter that spells a sound. */
export const isHan = (g) => /\p{Script=Han}/u.test(Array.from(String(g || ""))[0] || "");
export const isKana = (g) => /[\p{Script=Hiragana}\p{Script=Katakana}]/u.test(Array.from(String(g || ""))[0] || "");

const PUNCT_END = /^[^\p{L}\p{N}\p{M}]+$/u;
/**
 * words(text, code, known) -> the words of a line, punctuation staying on the word before it.
 * Spaces always cut. In Chinese and Japanese each piece between spaces is then cut at the content's own words
 * (`known`: texts of the animal names and words, longest first wins); what is left between them stays whole.
 */
export function words(text, code, known = []) {
  const pieces = String(text == null ? "" : text).normalize("NFC").trim().split(/\s+/).filter(Boolean);
  if (!noSpaces(code)) return pieces;
  const list = Array.from(new Set((known || []).map((k) => String(k || "").normalize("NFC").trim()).filter((k) => k && !/\s/.test(k)))).sort((a, b) => b.length - a.length);
  const out = [];
  for (const piece of pieces) {
    let rest = piece, free = "";
    const flush = () => { if (free) { out.push(free); free = ""; } };
    while (rest) {
      const hit = list.find((k) => rest.startsWith(k));
      if (hit) { flush(); out.push(hit); rest = rest.slice(hit.length); continue; }
      const g = graphemes(rest)[0];
      if (PUNCT_END.test(g) && !free && out.length) out[out.length - 1] += g; else free += g;
      rest = rest.slice(g.length);
    }
    flush();
  }
  // Punctuation alone is never a word: it joins the word before it.
  const tidy = [];
  for (const w of out) { if (PUNCT_END.test(w) && tidy.length) tidy[tidy.length - 1] += w; else tidy.push(w); }
  return tidy;
}
/** The known word texts of a content file (animal names and words), for words(). */
const knownCache = new WeakMap();
export function knownWords(content) {
  if (!content || typeof content !== "object") return [];
  if (knownCache.has(content)) return knownCache.get(content);
  const out = [];
  for (const a of Object.values(content.animals || {})) if (a && a.t) out.push(a.t);
  for (const w of content.words || []) if (w && w.t) out.push(w.t);
  knownCache.set(content, out);
  return out;
}
/**
 * Beats a written line has when it can be told from the letters alone: one per Chinese character, one per kana
 * (small ゃゅょ and vowels glide into the one before). Null for any other script.
 */
export function scriptBeats(text, code) {
  const c = baseCode(code), gs = graphemes(text).filter(isLetterCluster);
  if (!gs.length) return null;
  if (c === "zh" && gs.every(isHan)) return gs.length;
  if (c === "ja" && gs.every(isKana)) return gs.filter((g) => !/^[ゃゅょぁぃぅぇぉャュョァィゥェォ]$/u.test(g)).length;
  return null;
}
