// Language Animals: the sums behind speaking practice. Pure functions, no page, no microphone, no network:
// the same file runs in the browser and in Node.
//
// WHAT THIS IS, HONESTLY: a RHYTHM CHECK. It looks at how loud a recording is over time and works out
//   - whether somebody spoke (voiced sound is present),
//   - how many "beats" (syllable-like bumps of loudness) there were,
//   - how long the speaking lasted,
//   - roughly how the voice went up and down (pitch).
// It then compares the beats and the length with what the written word should have. It does NOT recognise words
// or sounds: saying "la la la" for a three-beat word scores the same as saying the word. Never present the result
// as "correct" or "wrong" pronunciation.
//
// The expected beats come from the SPELLING of the word (rules per language, below), because the model voice's
// sound cannot be captured in a browser. The rules are estimates; where a rule is a guess the result says so.

export const FRAME_SECONDS = 0.01; // loudness is measured once every 10 ms
export const PITCH_MIN_HZ = 60;
export const PITCH_MAX_HZ = 500;
// One line for grown-ups, to show wherever a result is shown.
export const RHYTHM_NOTE = "This checks the beat of the word: how many beats and how long. It cannot tell if each sound is right.";

// ---------------------------------------------------------------- expected beats from spelling

const primary = (code) => { const p = String(code || "").replace(/_/g, "-").toLowerCase().split("-")[0]; return p === "iw" ? "he" : p; };
const isIn = (set, ch) => ch !== undefined && ch !== "" && set.indexOf(ch) >= 0;

// Spanish and Italian share one idea: a, e, o are "strong" and each starts its own beat next to another strong
// vowel (le-ón, le-o-ne); i and u are "weak" and glide into the vowel beside them (pie, guau), unless they carry
// an accent mark (pa-ís), which makes them strong.
function strongWeak(word, strong, weak, marks, finalY) {
  const out = [];
  let open = false;
  for (let k = 0; k < word.length; k++) {
    const ch = word[k];
    let s = isIn(strong, ch), w = isIn(weak, ch);
    // Spanish y is a vowel only at the end of a word or before a consonant: "y", "rey", "muy".
    if (finalY && ch === "y" && !(isIn(strong, word[k + 1]) || isIn(weak, word[k + 1]))) w = true;
    if (!s && !w) { open = false; continue; }
    const last = out[out.length - 1];
    if (!open || (s && last.strong)) out.push({ marked: isIn(marks, ch), strong: s });
    else { last.strong = last.strong || s; if (isIn(marks, ch)) last.marked = true; }
    open = true;
  }
  return out;
}

function spanish(word) {
  const n = strongWeak(word, "aeoáéóíú", "iuü", "áéíóú", true);
  const marked = n.findIndex((x) => x.marked);
  let stress = null;
  if (n.length) stress = marked >= 0 ? marked + 1 : n.length === 1 ? 1 : /[aeiouns]$/.test(word) ? n.length - 1 : n.length;
  return { count: n.length, stress, sure: n.length > 0 };
}

function italian(word) {
  const n = strongWeak(word, "aeoàèéòìù", "iu", "àèéìòù", false);
  let count = n.length;
  // Short words where the i or u is the stressed vowel: zi-o, mi-o, vi-a, du-e, i-o.
  if (count === 1 && /^[bdfhlmnprstvz]*[iu][aeo]$/.test(word)) return { count: 2, stress: 1, sure: true };
  const marked = n.findIndex((x) => x.marked);
  // Without an accent mark Italian usually stresses the beat before last, but not always (A-qui-la): a guess.
  const stress = !count ? null : marked >= 0 ? marked + 1 : count === 1 ? 1 : count - 1;
  return { count, stress, sure: count > 0 && (marked >= 0 || count <= 2) };
}

const PT_V = "aeiouáâãàéêíóôõúü";
function portuguese(word) {
  const out = [];
  let open = false, lastCh = "", glided = false;
  for (let k = 0; k < word.length; k++) {
    const ch = word[k], next = word[k + 1] || "", next2 = word[k + 2] || "";
    if (!isIn(PT_V, ch)) { open = false; continue; }
    // After q or g, a u before another vowel is silent or a glide: que, água, quati.
    if ((ch === "u" || ch === "ü") && (word[k - 1] === "q" || word[k - 1] === "g") && isIn(PT_V, next)) continue;
    const node = { acute: isIn("áâéêíóôú", ch), tilde: isIn("ãõ", ch) };
    if (!open) { out.push(node); open = true; glided = false; lastCh = ch; continue; }
    // An i or u after a vowel glides into it (pei-xe, céu), unless nh or a closing l, r, z, m, n follows (ra-i-nha, ru-im).
    const blocked = (next === "n" && next2 === "h") || (/[lrzmn]/.test(next) && !isIn(PT_V, next2));
    const glide = (ch === "i" || ch === "u") && !blocked && !glided;
    const nasal = (lastCh === "ã" && (ch === "e" || ch === "o")) || (lastCh === "õ" && ch === "e"); // mãe, leão, leões
    if (glide || nasal) glided = true; else { out.push(node); glided = false; }
    lastCh = ch;
  }
  const count = out.length;
  let at = out.findIndex((x) => x.acute);
  if (at < 0) at = out.findIndex((x) => x.tilde);
  const stress = !count ? null : at >= 0 ? at + 1 : count === 1 ? 1 : /(a|e|o|as|es|os|am|em|ens)$/.test(word) ? count - 1 : count;
  return { count, stress, sure: count > 0 };
}

const FR_V = "aeiouyàâäéèêëîïôöùûüœæ";
function french(word0) {
  // A final e (or es) with no accent is silent when the word has another vowel: tortu(e), baleín(e), abeill(es).
  let word = word0;
  const cut = word.replace(/(es|e)$/, "");
  if (cut !== word && [...cut].some((ch) => isIn(FR_V, ch))) word = cut;
  let count = 0, open = false, prev = "";
  for (let k = 0; k < word.length; k++) {
    const ch = word[k];
    if (!isIn(FR_V, ch)) { open = false; prev = ""; continue; }
    if (!open) count++;
    else {
      // Most groups of vowels are one beat (ou, eau, oi, ien, ui). These are two:
      const split = isIn("ïëü", ch) // ma-ïs, No-ël
        || isIn("éè", prev) // lé-o-pard, o-cé-an
        || (isIn("éè", ch) && isIn("ao", prev)) // a-é-ro-port, po-é-sie
        || (prev === "o" && ch === "a") || (prev === "a" && ch === "o") // ko-a-la, ca-ca-o
        || (prev === "y" && isIn(FR_V, word[k - 2])) // cray-on, voy-age
        || (prev === "i" && /[rl]/.test(word[k - 2] || "") && k >= 3 && !isIn(FR_V, word[k - 3])); // cri-er, cli-ent
      if (split) count++;
    }
    open = true; prev = ch;
  }
  // French puts its stress on the last beat that is said.
  return { count, stress: count || null, sure: count > 0 };
}

const RU_V = "аеёиоуыэюя";
function russian(word) {
  let count = 0, stress = null;
  for (let k = 0; k < word.length; k++) {
    const ch = word[k];
    if (!isIn(RU_V, ch)) continue;
    count++;
    if (ch === "ё" || word[k + 1] === "\u0301") stress = count; // ё is always stressed; U+0301 marks the stressed vowel
  }
  if (stress == null && count === 1) stress = 1;
  return { count, stress, sure: stress != null };
}

// Hebrew, from the romanised "tr" field: "tzfardea" is tzfar-de-a, "chatul" is cha-tul. An apostrophe splits beats.
function hebrewRoman(word) {
  let count = 0, open = false, prev = "", stress = null;
  for (const raw of word.normalize("NFD")) {
    if (raw === "\u0301") { stress = count || null; continue; } // an accent mark, when the romanisation has one
    const ch = raw;
    if (!isIn("aeiou", ch)) { open = false; prev = ""; continue; }
    const joins = open && ((ch === "i" && isIn("aeou", prev)) || ch === prev || (prev === "i" && ch === "e"));
    if (!joins) count++;
    open = true; prev = ch;
  }
  const marked = stress != null;
  // Hebrew stress is most often on the last beat, but many everyday words (ke-lev, ne-sher) stress the first: a guess.
  if (!marked) stress = count || null;
  return { count, stress, sure: count > 0 && (marked || count === 1) };
}

// Hebrew, from the vowel points (nikud) when the word is written with them.
function hebrewPoints(word) {
  let count = 0, seen = false;
  const chars = [...word];
  for (let k = 0; k < chars.length; k++) {
    const c = chars[k].codePointAt(0);
    if ((c >= 0x05B1 && c <= 0x05BB) || c === 0x05C7) { count++; seen = true; continue; } // sheva (U+05B0) is left out: mostly silent
    if (c === 0x05D5) { // vav with a dot inside and no vowel of its own is the vowel "u" (shuruk)
      let dot = false, vowel = false;
      for (let j = k + 1; j < chars.length; j++) {
        const m = chars[j].codePointAt(0);
        if (m < 0x0591 || m > 0x05C7) break;
        if (m === 0x05BC) dot = true;
        if ((m >= 0x05B0 && m <= 0x05BB) || m === 0x05C7) vowel = true;
      }
      if (dot && !vowel) { count++; seen = true; }
    }
  }
  return seen ? { count, stress: count || null, sure: count === 1 } : { count: null, stress: null, sure: false };
}

// Belize Kriol, and any other language written with Latin letters that has no rules above: one beat per group of
// vowels, with two small English-like corrections (a silent final e, and a final "tl"/"bl" that makes its own beat).
// Inside a group of vowels a new beat starts at "ia", "io", "iu" (gi-ant, Vic-to-ri-a, Man-du-ri-a-cu), at an "ii"
// that ends the word (Ha-wai-i) and, in English only, at an "oa" that ends the word (bo-a). Other doubled and paired
// vowels are one beat: Kriol "aa", "oo", "ee", "ay", "ai", "ow", "oa" (glaas, snoa, heloa), English "ea", "ou", "oa" (boat).
// A few words do not show their beats in their spelling at all:
const ODD_BEATS = { koala: 3, koalas: 3, joey: 2, joeys: 2, dulce: 2 };
function vowelGroups(word, english = false) {
  if (ODD_BEATS[word] != null) return { count: ODD_BEATS[word], stress: null, sure: false };
  let count = 0, open = false;
  for (let k = 0; k < word.length; k++) {
    const ch = word[k], prev = word[k - 1], last = k === word.length - 1;
    let v = isIn("aeiouáéíóúàèìòùâêîôû", ch);
    if (ch === "y" && k > 0 && !open && !isIn("aeiou", word[k + 1])) v = true; // "y" as a vowel: sky, monky
    if (v && !open) count++;
    else if (v && prev === "i" && isIn("aou", ch) && !(english && /[tscgx]io(n|us)/.test(word.slice(k - 2, k + 3)))) count++; // gi-ant, but not na-tion
    else if (v && last && ((prev === "i" && ch === "i") || (english && prev === "o" && ch === "a"))) count++; // Hawai-i, and English bo-a
    open = v;
  }
  if (english) {
    // English endings that are written but not said: man(e)d, cloth(e)s, ey(e)s; and fly-ing, where the y is a beat.
    if (count > 1 && /[^aeioutd]ed$/.test(word) && !/[^aeioulr]led$/.test(word)) count--;
    else if (count > 1 && /[^aeiou]es$/.test(word) && !/(s|z|x|c|g|ch|sh)es$/.test(word) && !/[^aeioulr]les$/.test(word)) count--;
    else if (count > 1 && /[aeiou]ye$/.test(word)) count--;
    if (/[^aeiou]ying$/.test(word)) count++;
  } else if (count >= 1 && /[bdptkgvz][mn]$/.test(word)) count++; // Kriol "sebm" (seven): the last m is a beat of its own
  if (count > 1 && /[^aeiouy]e$/.test(word) && !/[^aeiou]le$/.test(word)) count--; // snake, kite
  if (count >= 1 && /[^aeiouylr]l$/.test(word)) count++; // taatl
  return { count, stress: count === 1 ? 1 : null, sure: count === 1 };
}
const english = (word) => vowelGroups(word, true);

// German, Indonesian, Turkish, Hausa and Nigerian Pidgin: one beat per group of vowels, with no silent letters
// (German "Katze" and Indonesian "sore" have two beats). Tone and accent marks are ignored for counting.
function plainGroups(word) {
  const w = word.normalize("NFD").replace(/\p{M}/gu, "");
  // A y beside a vowel is a consonant (Hausa "wuya", Indonesian "saya"); alone between consonants it is a vowel.
  const groups = w.toLowerCase().replace(/y(?=[aeiouəı])|(?<=[aeiouəı])y/gu, "j").match(/[aeiouyäöüıə]+/gu) || [];
  // Turkish has no vowel pairs: every vowel is a beat.
  return { count: groups.length, stress: groups.length === 1 ? 1 : null, sure: groups.length === 1 };
}
// German: vowels side by side are one beat only when they are a real pair (ei, ai, au, eu, äu, ie, or a doubled
// vowel); otherwise each is its own beat (Ko-a-la, Vic-to-ri-a).
function german(word) {
  const w = word.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "");
  let count = 0;
  for (const g of w.match(/[aeiouy]+/gu) || []) count += (g.match(/ei|ai|au|eu|ie|aa|ee|oo|[aeiouy]/g) || []).length;
  return { count, stress: count === 1 ? 1 : null, sure: count === 1 };
}
function turkish(word) {
  const n = (word.normalize("NFC").match(/[aeıioöuü]/gu) || []).length;
  return { count: n, stress: n === 1 ? 1 : null, sure: n === 1 };
}
// Vietnamese is written one beat at a time: every word between spaces is one beat.
const vietnamese = (word) => ({ count: /\p{L}/u.test(word) ? 1 : 0, stress: 1, sure: true });
// Chinese: one beat per character. Japanese kana: one beat per kana; small ゃゅょ and small vowels glide into the
// kana before. Kanji cannot be counted from the letters (null, and the beat check is left out).
function cjk(word, language) {
  const chars = Array.from(word.normalize("NFC")).filter((c) => /\p{L}/u.test(c));
  if (!chars.length) return { count: null, stress: null, sure: false };
  if (language === "zh" && chars.every((c) => /\p{Script=Han}/u.test(c))) return { count: chars.length, stress: null, sure: false };
  if (language === "ja" && chars.every((c) => /[\p{Script=Hiragana}\p{Script=Katakana}ー]/u.test(c))) {
    const n = chars.filter((c) => !/[ゃゅょぁぃぅぇぉャュョァィゥェォ]/u.test(c)).length;
    return { count: n, stress: null, sure: false };
  }
  return { count: null, stress: null, sure: false };
}
// Scripts whose beats cannot be told from the letters here (Arabic, Urdu, Devanagari, Bengali, Telugu): no count,
// so the rhythm check only compares length and never shows a made-up number of beats.
const unknown = () => ({ count: null, stress: null, sure: false });

const RULES = { es: spanish, pt: portuguese, fr: french, it: italian, ru: russian, en: english,
  de: german, id: plainGroups, ha: plainGroups, pcm: plainGroups, tr: turkish, vi: vietnamese,
  zh: (w) => cjk(w, "zh"), ja: (w) => cjk(w, "ja"),
  ar: unknown, arz: unknown, ur: unknown, hi: unknown, mr: unknown, bn: unknown, te: unknown };

// The app's word lists carry a hand-written "say it like this" guide: beats split by hyphens and spaces, the strong
// beat in capitals ("la RA-na", "tsfar-DE-a"). When there is one it is the best source: somebody wrote the beats down.
// A guide may also carry notes in brackets, which are not beats: a hint for the reader ("dee SOWT (rhymes with 'out')")
// and, in Belize Kriol, "(n)" straight after a vowel for a vowel said through the nose ("fah(n)" is one beat).
function fromGuide(guide) {
  const parts = String(guide || "").normalize("NFC").replace(/\([^()]*\)|\[[^[\]]*\]/g, "").split(/[^\p{L}\p{M}'’ʼ]+/u).filter(Boolean);
  if (!parts.length) return null;
  const stresses = [];
  parts.forEach((part, k) => { if (part === part.toUpperCase() && part !== part.toLowerCase()) stresses.push(k + 1); });
  return { count: parts.length, stresses };
}

/**
 * What the written word should sound like, as far as spelling can tell.
 * expected(text, languageCode, tr?) -> {
 *   language,            // "es", "pt", "fr", "it", "ru", "he", "bzj", ...
 *   syllables,           // number of beats in the whole text, or null when it cannot be told (Hebrew with no vowels and no "tr")
 *   perWord,             // beats in each word
 *   stress,              // 1-based number of the strongest beat (of the last word with two or more beats), or null
 *   stresses,            // every strong beat that is known (a phrase has several when a "say" guide marks them)
 *   stressSure,          // false when the stress is only the usual pattern for the language, not known for this word
 *   minSeconds, maxSeconds, // a generous range for how long saying it takes
 *   source               // "guide" | "spelling" | "romanised" | "nikud" | "none"
 * }
 * The third argument is the romanised form (used for Hebrew), or { tr, say } where say is the word list's
 * "say it like this" guide ("la RA-na"); a guide, when given, is used instead of the spelling rules.
 */
export function expected(text, languageCode, tr) {
  const language = primary(languageCode);
  const roman = typeof tr === "string" ? tr : (tr && typeof tr.tr === "string" ? tr.tr : "");
  const guide = tr && typeof tr === "object" && typeof tr.say === "string" ? fromGuide(tr.say) : null;
  // Vietnamese writes one beat per word, so its spelling is exact; an English-style guide ("cher-ee") would overcount.
  if (guide && language !== "vi") {
    const n = guide.count, stress = guide.stresses.length ? guide.stresses[guide.stresses.length - 1] : null;
    return { language, text: String(text == null ? "" : text), syllables: n, perWord: [n], stress, stresses: guide.stresses, stressSure: stress != null,
      source: "guide", minSeconds: Math.max(0.15, 0.1 * n), maxSeconds: Math.min(8, 0.9 * n + 0.8) };
  }
  let source = "spelling", rule = RULES[language] || vowelGroups, raw = String(text == null ? "" : text);
  if (language === "he") {
    if (roman.trim()) { source = "romanised"; rule = hebrewRoman; raw = roman; }
    else { source = "nikud"; rule = hebrewPoints; }
  }
  let s = raw.toLowerCase().normalize("NFC");
  // An apostrophe joins in French and Italian (l'ours, l'orso); in a Hebrew romanisation it separates two beats.
  if (!(language === "he" && source === "romanised")) s = s.replace(/['’ʼ]/g, "");
  const words = s.split(/[^\p{L}\p{M}'’ʼ]+/u).filter(Boolean);
  const perWord = [];
  let total = 0, known = words.length > 0, stress = null, stressSure = false;
  for (const w of words) {
    const r = rule(w);
    if (r.count == null) { known = false; perWord.push(null); continue; }
    perWord.push(r.count);
    // A phrase keeps the stress of its last word with two or more beats; a one-word text keeps its own.
    if (r.stress != null && (r.count > 1 || words.length === 1)) { stress = total + r.stress; stressSure = !!r.sure; }
    total += r.count;
  }
  if (known && total === 0) known = false;
  const syllables = known ? total : null;
  if (!known) { stress = null; stressSure = false; source = (language === "he" && source === "nikud") || rule === unknown || ((language === "zh" || language === "ja") && source === "spelling") ? "none" : source; }
  const n = syllables || 0;
  return {
    language, text: String(text == null ? "" : text), syllables, perWord, stress, stresses: stress == null ? [] : [stress], stressSure, source,
    minSeconds: known ? Math.max(0.15, 0.1 * n) : 0.15,
    maxSeconds: known ? Math.min(8, 0.9 * n + 0.8) : 4,
  };
}

// ---------------------------------------------------------------- looking at a recording

const round = (v, p) => Math.round(v * p) / p;

function smoothed(a, width) {
  const half = Math.floor(width / 2), out = new Array(a.length);
  for (let i = 0; i < a.length; i++) {
    let s = 0, c = 0;
    for (let j = Math.max(0, i - half); j <= Math.min(a.length - 1, i + half); j++) { s += a[j]; c++; }
    out[i] = s / c;
  }
  return out;
}

// The pitch of one short stretch of sound, by comparing it with itself slid along (autocorrelation), 60 to 500 Hz.
// Returns 0 when the stretch does not repeat clearly (a hiss, a click, silence).
function pitchAt(y, start, win, rate) {
  const lo = Math.max(2, Math.floor(rate / PITCH_MAX_HZ)), hi = Math.min(win - 8, Math.ceil(rate / PITCH_MIN_HZ));
  if (start < 0 || start + win > y.length || hi <= lo + 2) return 0;
  const r = new Array(hi + 2).fill(0);
  let best = 0;
  for (let lag = lo - 1; lag <= hi + 1; lag++) {
    let xy = 0, xx = 0, yy = 0;
    for (let j = 0, m = win - lag; j < m; j++) { const a = y[start + j], b = y[start + j + lag]; xy += a * b; xx += a * a; yy += b * b; }
    r[lag] = xx > 0 && yy > 0 ? xy / Math.sqrt(xx * yy) : 0;
    if (lag >= lo && lag <= hi && r[lag] > best) best = r[lag];
  }
  if (best < 0.5) return 0;
  // The shortest repeat that is nearly as good as the best one: this avoids answering an octave too low.
  for (let lag = lo; lag <= hi; lag++) {
    if (r[lag] >= 0.85 * best && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1]) {
      const d = r[lag - 1] - 2 * r[lag] + r[lag + 1];
      const shift = d < 0 ? 0.5 * (r[lag - 1] - r[lag + 1]) / d : 0;
      const hz = rate / (lag + Math.max(-0.5, Math.min(0.5, shift)));
      return hz >= PITCH_MIN_HZ && hz <= PITCH_MAX_HZ ? hz : 0;
    }
  }
  return 0;
}

/**
 * analyseSamples(samples, sampleRate) -> {
 *   frameSeconds,        // 0.01
 *   duration,            // length of the recording in seconds
 *   envelope,            // loudness (RMS, 0..1) for every 10 ms
 *   smooth,              // the same, smoothed: what the beats are found in
 *   threshold,           // loudness above which a moment counts as sound
 *   segments,            // [{ start, end }] stretches of sound, in seconds
 *   peaks,               // [{ t, level }] the beats: bumps of loudness
 *   syllables,           // how many beats (0 when nobody spoke)
 *   spoke,               // true when there was voiced sound, loud and long enough to be somebody speaking
 *   speakingDuration,    // from the start of the first sound to the end of the last, in seconds
 *   voicedSeconds,       // how much of it had a clear pitch
 *   pitch,               // Hz for every 10 ms, 0 where there is no clear pitch
 *   pitchMedian,         // Hz, or 0
 *   loudness             // the loudest 10 ms (RMS)
 * }
 * samples: Float32Array or array of numbers from -1 to 1, one channel.
 */
export function analyseSamples(samples, sampleRate) {
  const rate = sampleRate > 0 ? sampleRate : 0, total = samples && samples.length ? samples.length : 0;
  const hop = Math.max(1, Math.round(rate * FRAME_SECONDS)), frames = rate ? Math.floor(total / hop) : 0;
  const empty = { frameSeconds: FRAME_SECONDS, duration: rate ? round(total / rate, 1000) : 0, envelope: [], smooth: [], threshold: 0, segments: [], peaks: [],
    syllables: 0, spoke: false, speakingDuration: 0, voicedSeconds: 0, pitch: [], pitchMedian: 0, loudness: 0 };
  if (frames < 5) return empty;

  let mean = 0;
  for (let i = 0; i < total; i++) mean += samples[i];
  mean /= total;
  const env = new Array(frames);
  let loudest = 0;
  for (let f = 0; f < frames; f++) {
    let s = 0;
    for (let i = f * hop, e = i + hop; i < e; i++) { const v = samples[i] - mean; s += v * v; }
    env[f] = Math.sqrt(s / hop);
    if (env[f] > loudest) loudest = env[f];
  }
  const sm = smoothed(smoothed(env, 5), 3);
  const top = Math.max(...sm);
  // The quiet tenth of the recording is taken as the room's own noise.
  const floor = [...sm].sort((a, b) => a - b)[Math.floor(frames * 0.1)];
  const thr = Math.max(0.006, Math.min(floor * 3, top * 0.35), top * 0.1);

  // Stretches of sound: above the threshold for at least 30 ms.
  const on = sm.map((v) => v > thr);
  for (let i = 0; i < frames;) {
    if (!on[i]) { i++; continue; }
    let j = i; while (j < frames && on[j]) j++;
    if (j - i < 3) for (let k = i; k < j; k++) on[k] = false;
    i = j;
  }
  const segments = [];
  let activeFrames = 0;
  for (let i = 0; i < frames;) {
    if (!on[i]) { i++; continue; }
    let j = i; while (j < frames && on[j]) j++;
    segments.push({ start: round(i * FRAME_SECONDS, 1000), end: round(j * FRAME_SECONDS, 1000) });
    activeFrames += j - i; i = j;
  }

  // Beats: the tops of the bumps. Two tops count as two beats only when they are at least 110 ms apart and the
  // loudness dips clearly (by 30 % of the smaller one) between them; tiny bumps next to big ones are dropped.
  const kept = [];
  for (let i = 0; i < frames; i++) {
    if (!on[i]) continue;
    const before = i > 0 ? sm[i - 1] : -1, after = i < frames - 1 ? sm[i + 1] : -1;
    if (!(sm[i] >= before && sm[i] > after)) continue;
    const last = kept[kept.length - 1];
    if (last) {
      let valley = Infinity;
      for (let k = last.i; k <= i; k++) if (sm[k] < valley) valley = sm[k];
      if ((i - last.i) * FRAME_SECONDS < 0.11 || valley > 0.7 * Math.min(last.v, sm[i])) { if (sm[i] > last.v) { last.i = i; last.v = sm[i]; } continue; }
    }
    kept.push({ i, v: sm[i] });
  }
  const peaks = kept.filter((p) => p.v >= 0.15 * top).map((p) => ({ t: round((p.i + 0.5) * FRAME_SECONDS, 1000), level: round(p.v, 10000) }));

  // Pitch, on a slower copy of the sound (about 11 kHz is plenty for 60 to 500 Hz) so a phone does it quickly.
  const step = Math.max(1, Math.floor(rate / 11000)), slow = rate / step, len = Math.floor(total / step);
  const y = new Float32Array(len);
  for (let i = 0; i < len; i++) { let s = 0; for (let k = 0; k < step; k++) s += samples[i * step + k]; y[i] = s / step - mean; }
  const win = Math.round(slow * 0.04);
  const pitch = new Array(frames).fill(0), voiced = [];
  for (let f = 0; f < frames; f++) {
    if (!on[f]) continue;
    const centre = Math.round(((f + 0.5) * hop) / step);
    const hz = pitchAt(y, Math.min(Math.max(0, centre - (win >> 1)), Math.max(0, len - win)), win, slow);
    if (hz) { pitch[f] = round(hz, 10); voiced.push(hz); }
  }
  voiced.sort((a, b) => a - b);

  // "Somebody spoke": loud enough, at least 80 ms of sound, and at least 50 ms of it with a clear pitch (a voice,
  // not a knock or a hiss). A whisper does not count, and the child is asked to try once more.
  const spoke = loudest >= 0.012 && activeFrames >= 8 && voiced.length >= 5;
  const first = segments.length ? segments[0].start : 0, lastEnd = segments.length ? segments[segments.length - 1].end : 0;
  return {
    frameSeconds: FRAME_SECONDS, duration: round(total / rate, 1000),
    envelope: env.map((v) => round(v, 10000)), smooth: sm.map((v) => round(v, 10000)), threshold: round(thr, 10000),
    segments, peaks, syllables: spoke ? peaks.length : 0, spoke,
    speakingDuration: round(lastEnd - first, 1000), voicedSeconds: round(voiced.length * FRAME_SECONDS, 1000),
    pitch, pitchMedian: voiced.length ? round(voiced[voiced.length >> 1], 10) : 0, loudness: round(loudest, 10000),
  };
}

// ---------------------------------------------------------------- the rhythm check

const beatsWord = (n) => (n === 1 ? "1 beat" : `${n} beats`);
// How far the count may be from the word's and still be "close": the beat finder is rough, more so on long words.
export const closeEnough = (n) => Math.max(1, Math.round(n / 4));

/**
 * compare(expected, analysis) -> {
 *   kind: "rhythm-check",   // not a check of whether the sounds were right
 *   stars,                  // 1, 2 or 3. Never 0.
 *   rhythm,                 // 0..1, how well beats and length match. For choosing words and pictures, never shown as a number.
 *   notes,                  // kind sentences for the child; the first is the main one
 *   spoke, said, wanted,    // did they speak; beats heard; beats the word has (null when unknown)
 *   beatsMatch, beatsClose, lengthOk
 * }
 * Stars reflect ONLY three things: did they speak, is the beat count close to the word's, is the length plausible.
 *   1 star: always (also for silence, with a "try once more" note)
 *   +1: they spoke and the beats are close (or the word's beats are not known)
 *   +1: they spoke and it took a plausible time for the word
 */
export function compare(exp, analysis) {
  const a = analysis || {}, e = exp || {};
  const wanted = typeof e.syllables === "number" && e.syllables > 0 ? e.syllables : null;
  const base = { kind: "rhythm-check", spoke: !!a.spoke, said: a.spoke ? a.syllables || 0 : 0, wanted, beatsMatch: false, beatsClose: false, lengthOk: false };
  if (!a.spoke) return { ...base, stars: 1, rhythm: 0, notes: ["I could not hear you that time. Try once more, a little louder."] };

  const said = base.said, len = a.speakingDuration || 0;
  const min = e.minSeconds || 0.15, max = e.maxSeconds || 4;
  const lengthOk = len >= min && len <= max;
  const diff = wanted == null ? 0 : Math.abs(said - wanted);
  const beatsMatch = wanted != null && diff === 0;
  const beatsClose = wanted == null || diff <= closeEnough(wanted);
  const stars = 1 + (beatsClose ? 1 : 0) + (lengthOk ? 1 : 0);
  const lengthScore = lengthOk ? 1 : len < min ? Math.max(0, len / min) : Math.max(0, 1 - (len - max) / max);
  const beatScore = wanted == null ? lengthScore : Math.max(0, 1 - diff / Math.max(wanted, 1));
  const rhythm = round(Math.min(1, Math.max(0, 0.6 * beatScore + 0.4 * lengthScore)), 100);

  const notes = [];
  const heard = wanted == null ? "" : `I heard ${beatsWord(said)}. The word has ${wanted}.`;
  if (stars === 3) {
    if (beatsMatch) notes.push(`You said it with ${beatsWord(said)}, just like the word!`);
    else if (wanted == null) notes.push("I heard you say it. Lovely!");
    else notes.push(`Lovely! ${heard} That is very close.`);
  } else if (beatsClose) {
    notes.push(beatsMatch ? `Nice try! You said ${beatsWord(said)}, just like the word.` : wanted == null ? "Nice try! I heard you." : `Nice try! ${heard}`);
    notes.push(len < min ? "Say it a little slower next time." : "Say it all in one go next time.");
  } else {
    notes.push(`Nice try! ${heard}`);
    notes.push("Listen once more.");
  }
  return { ...base, stars, rhythm, notes, beatsMatch, beatsClose, lengthOk };
}

// ---------------------------------------------------------------- the picture

/**
 * picture(expected, analysis, { points = 120 }) -> numbers for a small drawing, all from 0 to 1 (x: left to right
 * in time, y: 0 at the bottom). Nothing here draws; speak.js puts it on a canvas.
 *   line:   [{ x, y }]            how loud the voice was
 *   pitch:  [[{ x, y }, ...]]     how the voice went up and down, in joined pieces (y is relative, not notes)
 *   beats:  [{ x, stressed }]     where the word's beats would fall if they were spread evenly over the speaking
 *   peaks:  [{ x, y }]            the beats that were heard
 *   label:  words for somebody who cannot see the picture
 *   empty:  true when there is nothing to draw
 */
export function picture(exp, analysis, opts) {
  const a = analysis || {}, e = exp || {}, points = (opts && opts.points) || 120;
  const sm = a.smooth || [], dt = a.frameSeconds || FRAME_SECONDS;
  const none = { empty: true, line: [], pitch: [], beats: [], peaks: [], label: "No sound to show yet." };
  if (!sm.length || !a.spoke || !a.segments || !a.segments.length) return none;
  const start = a.segments[0].start, end = a.segments[a.segments.length - 1].end;
  const t0 = Math.max(0, start - 0.12), t1 = Math.min(a.duration || sm.length * dt, end + 0.12), span = Math.max(0.05, t1 - t0);
  const X = (t) => round(Math.min(1, Math.max(0, (t - t0) / span)), 1000);
  const top = Math.max(...sm) || 1;
  const i0 = Math.floor(t0 / dt), i1 = Math.min(sm.length, Math.ceil(t1 / dt)), stride = Math.max(1, Math.ceil((i1 - i0) / points));
  const line = [];
  for (let i = i0; i < i1; i += stride) {
    let m = 0;
    for (let k = i; k < Math.min(i1, i + stride); k++) if (sm[k] > m) m = sm[k];
    line.push({ x: X((i + stride / 2) * dt), y: round(m / top, 1000) });
  }
  const hz = (a.pitch || []).filter((v) => v > 0);
  const pitch = [];
  if (hz.length) {
    const lo = Math.log(Math.min(...hz) * 0.9), hi = Math.log(Math.max(...hz) * 1.1), range = Math.max(0.2, hi - lo);
    let run = null;
    for (let i = i0; i < i1; i++) {
      const v = a.pitch[i];
      if (v > 0) { if (!run) { run = []; pitch.push(run); } run.push({ x: X((i + 0.5) * dt), y: round((Math.log(v) - lo) / range, 1000) }); }
      else run = null;
    }
  }
  const n = typeof e.syllables === "number" ? e.syllables : 0, beats = [];
  for (let k = 0; k < n; k++) beats.push({ x: X(start + ((k + 0.5) / n) * (end - start)), stressed: !!e.stressSure && (e.stresses || [e.stress]).includes(k + 1) });
  const peaks = (a.peaks || []).map((p) => ({ x: X(p.t), y: round(p.level / top, 1000) }));
  const label = `A picture of your voice: a line that goes up where you were loud. It has ${beatsWord(peaks.length)}.`
    + (n ? ` The word has ${beatsWord(n)}, shown as dots underneath.` : "");
  return { empty: false, line, pitch, beats, peaks, label };
}
