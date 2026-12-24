# Language Animals: levels 3 to 6 for older learners

Design for the advanced levels of Language Animals. The shared data plan is
`web/data/lang/advanced-framework.json` (called "the framework" below). This
document says what to build; the framework says what to teach.

Status: design only. No app code, level file or shared file was written or
edited for this document. Nothing in the framework has been checked against
its sources yet (section 12).

## 1. What exists and what is added

| Level | File | Size | Roughly | Who sees it |
|---|---|---|---|---|
| 1 | `<code>.json` | 84 words, 5 phrases | pre-A1 | everyone |
| 2 | `<code>.level2.json` (master `level2-template.json`) | 245 words, 34 patterns, 12 units | A1 | everyone |
| 3 | `<code>.level3.json` | 500 new words, 14 grammar points, 10 units | A2 | age band 11 and up |
| 4 | `<code>.level4.json` | 700 new words, 14 grammar points, 10 units | B1 | age band 11 and up |
| 5 | `<code>.level5.json` | 900 new words, 13 grammar points, 10 units | B2 | age band 14 and up |
| 6 | `<code>.level6.json` | 1,000 new words, 13 grammar points, 10 units | C1 | university and graduate |

Languages: en, es, fr, pt, ru, it, he get levels 3 to 6 (28 files). Belize
Kriol (bzj) gets levels 3 and 4 only (2 files), with smaller word targets
(350 and 400). App copies are `WeatherFrog/Animals/lang-<code>-level<N>.json`.

Levels 1 and 2 are a children's game: pictures, sound, a garden. Levels 3 to
6 are a study tool: units, a grammar reference, a reader, drills and a
writing desk. They share the progress store, the device voice, the grown-up
gate and the honesty rules, and nothing else on screen.

### What the level names mean, said honestly

- The CEFR letters describe the kind of task. The app never says "you are B2".
  On screen the levels are "Level 3" to "Level 6" with a plain subtitle
  (Everyday language; Telling, explaining, giving reasons; Articles and
  argument; Graduate reading and writing).
- All six levels together teach about 3,430 words. Published estimates of the
  vocabulary behind B2 and C1 vary a great deal and several are far higher.
  Levels 5 and 6 mean "B2 and C1 tasks inside the app's own subjects"
  (ecology, climate, conservation, geography), not general proficiency. The
  "About these levels" page says this in one sentence.
- English is the app's own language. Its track is literacy: reading,
  spelling, vocabulary and academic writing. For a fluent reader the four
  levels are stages (lower secondary, upper secondary, undergraduate,
  graduate). A learner of English as another language can use the same files;
  the grammar notes are written for both.
- Belize Kriol stops at level 4. Published Kriol we can build on is a
  dictionary, one descriptive grammar, a New Testament and a small amount of
  other writing. School and university study in Belize are in English, and we
  know of no published Kriol academic register or agreed Kriol terms for
  ecology and climate. Levels 5 and 6 would be our invention, so they are not
  offered. After level 4 the app says: "For reading and writing about
  science, carry on in English" and opens the English track. Kriol levels 3
  and 4 take only attested words (a theme that cannot be filled is made
  smaller, never padded), every line carries `sure`, and there are no
  listening, dictation or sound-pair drills because there is no device voice.

## 2. Who sees the advanced levels

Young children never see them. The default is "under 11": `advanced.js` is
not loaded, no level file above 2 is fetched, and nothing mentions more
levels.

### The level card (existing `openLevelCard` in `web/js/langplus/level.js`, and its iPhone twin)

One line is added under the three plant choices, as plain text with no
picture and no speaker, so a child who cannot read has nothing to tap:

> I am 11 or older

It opens the older-learner card:

1. "How old are you, or where do you study?" Four choices: 11 to 13;
   14 to 17; University; Graduate. Plus "Go back".
2. "How much <language> do you know?" Five plain lines, one per starting
   point, taken from the can-do lists: Just starting (levels 1 and 2 in the
   fast form, below); I can manage everyday things (3); I can tell a story
   and give reasons (4); I can read articles and argue a case (5); I read
   and write for study (6). Only the levels the band and the language allow
   are listed.
3. The level check (section 2.2), which can be skipped.

What is kept, in the existing settings record (`wf-lang-settings:v1`,
`langSettings.v1`):

```json
"learner": { "band": "s2", "by": "card" },
"adv": { "es": { "level": 4, "said": 4, "placed": true } }
```

`learner` is one value for the device, not per language. A grown-up can
change or clear it, and can turn off the "I am 11 or older" line, in the
grown-up area (after the existing multiplication check).

Unverified: whether Geography Animals already keeps an age or grade choice.
If it does, both sub-apps should read one shared value; the builder of
`advanced.js` must look before adding `learner`.

### 2.1 Bands (the framework's `learner.bands`)

| Band | Levels offered | Notes |
|---|---|---|
| u11 Under 11 | 1, 2 | default; nothing advanced is loaded |
| s1 11 to 13 | 1 to 4 | |
| s2 14 to 17 | 1 to 5 | |
| ug University | 1 to 6 | |
| gr Graduate | 1 to 6 | same content; level 6 listed first |

A level is offered only if the band and the language both list it. Inside
the band nothing is locked: any unit of any offered level opens at once.

Older beginners get levels 1 and 2 in a fast form: the existing games with
the "lots" plan (reading, building and spelling from the first meeting), and
a "Foundations" list in the advanced screen that shows the 329 words of
levels 1 and 2 as a searchable word list with the same drills as section 6.

### 2.2 The level check for older learners

- Each level file carries `placement`: 8 short items (gap with choices, or
  word order) that stand for the level.
- Start at the level the learner chose. Two right in a row: move up a level.
  Two misses in a row: move down. Stop after 12 to 20 items or when the level
  has held for 4 items. "I don't know" is always there and counts as a miss.
- Result: one line, "Level 4 looks like a good place to start", with
  "Start here" and "Choose another level". No score, no count, no letter.
- Kept as `adv.<code>.level`; never lowered by later mistakes.

## 3. The framework file

`web/data/lang/advanced-framework.json` (109 KB, valid JSON). Top-level keys:

| Key | Holds |
|---|---|
| `honesty` | the five statements in section 1, for the About page |
| `learner` | bands, the settings shape and the offer rules |
| `languages` | per language: levels offered, regional standard, track, script notes; for bzj the reason it stops at 4 |
| `levels[]` | per level: `cefr`, `cando[]`, `grammar[]`, `vocab`, `texts`, `drills`, `writing`, `units[]` |
| `textKinds` | the nine text kinds |
| `exerciseTypes` | the 14 drill types with exact shapes, how each is checked, whether it needs a voice and what replaces it |
| `answerRules` | normalising, accents, the three results, what is never shown |
| `pos`, `formKeys` | parts of speech and the keys allowed in `words[].forms` per language |
| `fileShape` | a worked example of a level file with field notes |
| `checks` | what the content checker enforces |
| `src`, `unverified` | sources (not re-read) and what still needs checking |

Per level:

- `cando`: 8 or 9 statements in our own words, each `{id, skill, en}` with
  skill read, listen, write, speak, grammar or words. Units point to them.
- `grammar`: the ordered syllabus. Each point is `{id, en, notes: {<code>:
  text}, bzjSure?}`. Ids are language-neutral (`g3.past.completed`,
  `g4.core-system`, `g5.mood.full`, `g6.hedging`); the note says what the
  point is in each language. Examples: `g3.past.completed` is the pretérito
  in Spanish, the passé composé in French, the past in -л with a first
  perfective in Russian, the past of pa'al in Hebrew, the marker "mi" in
  Kriol. `g4.core-system` is ser and estar in Spanish, verbs of motion in
  Russian, the first three binyanim in Hebrew. `g4.mood.intro` is the present
  subjunctive in the Romance languages, чтобы in Russian, ש־ + future in
  Hebrew, and plain infinitive patterns in English.
- `vocab`: `target`, `perUnit`, `targetByLanguage` (bzj), and `themes[]`
  with counts that add up to the target.

| Level | Themes (count) |
|---|---|
| 3 (500) | weather 55, animals 55, habitats 50, plants and food 45, daily life 60, travel 55, people and work 40, study 40, health and feelings 30, time and measures 35, caring for nature 35 |
| 4 (700) | climate 70, behaviour 75, ecosystems 75, threats 70, land and water 70, field trips 60, community 60, science methods 70, opinions 60, media and technology 40, abstract words 50 |
| 5 (900) | climate system 100, ecology 110, conservation practice 100, physical geography 90, human geography 100, research and data 100, argument 90, culture and travel 70, health and environment 60, formal vocabulary 80 |
| 6 (1,000) | general academic 200, methods and statistics 130, ecology and evolution 130, climate science 120, conservation biology 120, earth systems 110, discourse and stance 110, governance 80 |

- `texts`, `drills`, `writing`: how many of each a unit holds and how long.

| Level | Texts per unit | Length (words) | Drills per unit | Writing per unit |
|---|---|---|---|---|
| 3 | 4: dialogues, short readings, messages, field notes | 60 to 150 | 30 | 1 (50 to 100 words) |
| 4 | 4: dialogue, readings, article, field notes | 150 to 300 | 36 | 1 (120 to 200) |
| 5 | 4: articles, opinion, data note, field notes | 300 to 600 | 40 | 2 (180 to 300) |
| 6 | 4: article, abstract, essay, data note | 150 to 900 | 40 | 2 (120 to 600) |

- `units[]`: the ten units in order, each `{id, title, themes, grammar,
  animal, habitat, texts, writing, topic}`. Every grammar point of a level
  belongs to exactly one unit; every unit has a guide animal and a landscape
  from the app's own lists. The framework's unit list is the single plan for
  all languages, so unit 5 of level 4 is the same subject in every language.

## 4. The level file: exact shape

`web/data/lang/<code>.level<N>.json`, byte-identical copy
`WeatherFrog/Animals/lang-<code>-level<N>.json`.

```json
{
  "version": 1, "level": 3, "code": "es", "cefr": "A2", "framework": 1, "reviewed": false,
  "about": "regional standard, who wrote it, what is unsure",
  "src": [ { "id": "s1", "what": "source name", "year": 2020 } ],
  "placement": [ /* 8 drills: cloze with options, or reorder */ ],
  "units": [ {
    "id": "l3u05",
    "title": { "en": "Yesterday on the trail", "t": "Ayer en el sendero" },
    "animal": "harlequin", "habitat": "costarica", "can": ["c3.write.past"],
    "grammar": [ {
      "id": "g3.past.completed",
      "title": { "en": "The past for finished events", "t": "El pretérito" },
      "explain": { "en": "...", "t": "..." },
      "table": { "caption": { "en": "", "t": "" }, "cols": ["caminar", "comer"],
                 "rows": [ { "h": "yo", "cells": ["caminé", "comí"] } ] },
      "examples": [ { "t": "Ayer caminamos por el sendero.", "en": "Yesterday we walked along the trail.", "hl": ["caminamos"] } ],
      "src": "s1"
    } ],
    "words": [ { "id": "sendero", "t": "el sendero", "en": "the trail", "pos": "n", "theme": "travel",
                 "forms": { "g": "m", "pl": "los senderos" }, "say": "el sen-DE-ro",
                 "ex": { "t": "El sendero es largo.", "en": "The trail is long." } } ],
    "texts": [ {
      "id": "l3u05-t1", "kind": "reading", "title": { "en": "A walk", "t": "Una caminata" },
      "body": ["Ayer caminamos por el sendero.", "Vimos una rana cerca del río."],
      "gloss": [ { "a": "caminamos", "en": "we walked", "w": "caminar" },
                 { "a": "cerca del", "en": "near the" },
                 { "a": "vimos", "en": "we saw", "n": { "en": "past of 'ver'" } } ],
      "questions": [ { "id": "q1", "type": "choice", "q": { "t": "¿Qué vieron?", "en": "What did they see?" },
                       "options": ["una rana", "un pájaro", "una serpiente"], "answer": 0, "where": 1 } ],
      "facts": [ /* { "claim": "", "src": "s1", "year": 2020 } */ ], "invented": false
    } ],
    "drills": [ { "type": "cloze", "id": "l3u05-d1", "t": "Ayer nosotros ___ por el sendero.",
                  "en": "Yesterday we walked along the trail.", "answers": [["caminamos"]], "g": "g3.past.completed" } ],
    "writing": [ {
      "id": "l3u05-w1", "kind": "diary",
      "prompt": { "en": "Write a short diary entry about a walk you took.", "t": "Escribe una entrada de diario sobre una caminata." },
      "words": [50, 80],
      "checklist": [ { "en": "I said when and where.", "t": "Dije cuándo y dónde." } ],
      "useful": [ { "t": "Ayer por la mañana ...", "en": "Yesterday morning ..." } ],
      "look": { "words": ["ayer", "después"], "g": ["g3.past.completed"] },
      "model": { "t": "Ayer por la mañana caminé por el sendero con mi hermana. ...", "en": "..." }
    } ]
  } ]
}
```

Field rules:

- Exactly 10 units, ids `l<N>u01` to `l<N>u10`, in the framework's order.
- `t` is the text. `tr` is the romanised text (Russian and Hebrew; required
  at levels 3 and 4, optional after). `st` is a stress-marked copy (Russian).
  `nq` is a pointed copy (Hebrew). `say` is a sound guide; it is required for
  bzj (no voice) and optional elsewhere.
- `sure` (bzj only) is on every word, example, text and drill.
- `words[].id` is unique inside the file. The progress key is `v<N>:<id>`.
  `pos` is one of the framework's `pos`. `forms` is a flat object whose keys
  come from `formKeys.<code>`.
- `grammar[].explain` is in English and in the language. `table` is null
  when a point has none. Cells may be `{t, tr}` objects.
- `body` is a list of paragraphs (for a dialogue, one line each, starting
  with the speaker and a colon). `gloss` is a list; `a` is text exactly as
  it stands in the body. On a tap the reader takes the longest gloss entry
  that covers the tapped word, then the file's words (their `t` and every
  form), then levels 1 and 2. The checker fails a file in which any word of
  a body cannot be found one of those ways.
- `questions[].type`: `choice` (answer is an option index), `truefalse`,
  `order` (list of indexes), `short` (list of accepted texts). `where` is
  the paragraph that holds the answer, for "Show me where".
- `facts`: every statement about the real world in a text is listed with a
  source and year. Abstracts and data notes that describe a made-up study
  are marked `"invented": true`, never carry real authors or a real journal,
  and the reader shows "A practice text written for this app" under them.
- `drills[]`: each object has one of the shapes in the framework's
  `exerciseTypes`.
- `writing[].look` lists words and grammar ids the desk looks for in the
  learner's text so it can say "You used: ...". It mirrors; it does not mark.

## 5. Exercise types the app can check without a network

All checks are string or index comparisons done on the device.

| Type | What the learner does | Check | Needs voice |
|---|---|---|---|
| `cloze` | fills one or more gaps, typed or chosen | accepted list per gap | no |
| `reorder` | puts word tiles in order | any accepted order | no |
| `match` | pairs words with meanings, definitions, collocates | the pairs | no |
| `table` | fills hidden cells of a grammar table | the table itself | no |
| `forms` | gives a named form of a word | `words[].forms` | no |
| `translate` | translates a sentence | accepted list, near-miss notes, then self-judged | no |
| `rephrase` | English track: says it another way | as translate | no |
| `transform` | changes a sentence as told (make it passive, join the two) | as translate | no |
| `fix` | mends the one slip in a sentence (levels 5 and 6) | accepted list | no |
| `dictation` | hears a sentence and writes it | text match, first difference shown | yes; else `lookcover` |
| `lookcover` | sees a sentence, hides it, writes it | text match | no |
| `minpair` | hears one of two near-alike words and picks | which was spoken | yes; else left out |
| `listen` | hears a sentence and answers a question | option index | yes; else shown as text |
| `spell` | English track: hears a word and spells it | exact match | yes; else `lookcover` |

`table` and `forms` drills are generated: any grammar entry with a table and
any word with forms yields drills without extra content, so a level file
needs to author only the sentence drills.

Answer rules (framework `answerRules`):

- Normalise before comparing: Unicode NFC, trim, collapse spaces, lower-case,
  one form for apostrophes and quotation marks, drop final `. ! ?` and the
  Spanish opening marks. Russian: ё equals е, stress marks removed. Hebrew:
  vowel points removed, maqaf equals hyphen.
- A typed answer that is right except for accents is "helped", shown with the
  accented form and "Check the accents". The letter bank under every typing
  box offers each special letter of the language; Russian and Hebrew get a
  full letter bank as well as the system keyboard.
- `translate`, `rephrase`, `transform`: a match with `accept` is right. A
  match with a `near` entry shows its note and counts as helped. Anything
  else shows the accepted answers beside the learner's, and the learner
  picks "Mine means the same" (helped) or "I missed it" (wrong). The app
  never claims that an answer it does not know is wrong.
- Results go to the existing store as right, helped or wrong. Wrong items
  come back once later in the same set.
- Never shown: a score, a percentage, a grade, a timer, a streak, a count of
  mistakes. A finished set says "Set finished" and lists the items to see
  again.
- `minpair` caution: device voices do not always keep a contrast apart.
  Every pair is listened to on a real device before it ships.

### The writing desk

Guided writing with a checklist and a model answer. Never a grade.

1. The prompt in English and in the language, the length wanted, useful
   phrases, and the unit's word list one tap away.
2. A plain text box. The draft is saved on the device as it is typed.
3. "Check my draft" shows a mirror: number of words against the range;
   which of the `look` words and connectors appear ("You used: sin embargo,
   por eso"); the three longest sentences; words used four times or more.
   No judgement words, no colours for good or bad.
4. The checklist: the learner ticks each line for themself.
5. "Show a model answer" is always available. It opens beside the draft with
   the line "One way to write it. Yours can be different."
6. "Copy my text" puts the draft on the clipboard. There is no share button
   and nothing leaves the device.

## 6. Code: web

New files only: `web/js/langplus/advanced.js`, `web/css/langplus-advanced.css`,
`web/tests/test_langplus_advanced.py`, and a content checker
`tools/check_lang_level.py` (pure python3, also imported by the test).

`advanced.js` default-exports a registry feature
`{ id: "advanced", title: "Study levels", icon: "land:panama", order: 20,
available(ctx), mount(el, ctx) }`. `available` is true only when
`learner.band` is s1, s2, ug or gr and the language lists a level above 2.

Pure functions (exported for tests; no page needed):

| Function | Does |
|---|---|
| `offeredLevels(band, code, framework)` | the levels to list, per section 2.1 |
| `normalise(text, code)` | section 5 rules |
| `checkAnswer(drill, given, code)` | `{ result: "right" | "helped" | "wrong" | "judge", show, note }` |
| `tableDrills(grammarEntry, count, rng)` | hidden-cell drills from a table |
| `formDrills(word, code, framework)` | drills from `forms` |
| `buildSet(unit, { size, kinds, hasVoice, rng })` | a mixed set; swaps voice types for their fallbacks |
| `glossAt(text, paragraph, offset, index)` | the gloss for a tap: longest entry, then word index |
| `wordIndex(levelFiles)` | lower-cased `t` and forms to word, across levels |
| `searchGrammar(levelFiles, framework, query)` | matches titles, explanations, table cells and examples; accents ignored |
| `mirror(draft, writing, code)` | the writing desk's counts and "You used" list |
| `stepPlacement(state, right)` and `placementResult(state)` | section 2.2 |

Loader: `loadFramework()` and `loadLevel(code, n)` fetch
`data/lang/advanced-framework.json` and `data/lang/<code>.level<n>.json`,
check `version`, `level`, `code` and the ten units, and return null on any
failure (the level then shows "This level is not ready yet"). Level files are
not in the service worker's shell list. When a learner opens a level it is
fetched and put in the cache with a "Saved for offline use" line; the track
screen shows which levels are saved.

Screens (all inside the element the registry gives to `mount`):

1. Track: the offered levels, each with its plain subtitle, can-do lines
   behind "What will I be able to do?", and "Saved for offline use" state.
2. Level: ten unit cards (title, guide animal picture, landscape), a
   "Grammar reference" button and a "Word list" button. A unit card shows
   small ticks for parts opened; no bar, no percentage.
3. Unit: four tabs. Read (texts), Grammar (the unit's points), Practise
   (sets of 10 from `buildSet`), Write (the desk).
4. Grammar reference: every point of the levels the learner may see, grouped
   by level, with a search box. A result opens the point with its
   explanation in English and the language, its table and its examples, and
   "Practise this" (table drills).
5. Reader: the text with the title, a speaker button per paragraph where
   there is a voice, tap any word for a small card (meaning, dictionary
   form, hear it, "Add to my words"), then the questions. "Show me where"
   scrolls to the paragraph that holds an answer.
6. Drill engine: one item at a time, the letter bank, "Check", then
   "Next". "I don't know" shows the answer and counts as wrong.
7. Writing desk: section 5.

Progress: words and grammar points use the existing store
(`store.record(code, "v4:<id>", ...)`, `"g:<point id>"`) so the Leitner
schedule and the review list work unchanged. Unverified: that the store
accepts key prefixes other than `w: a: m: c: s:`; the builder must read
`store.js` and `LangProgressStore.swift` first. Unit state and drafts go in
a separate record, `wf-lang-adv:v1:<code>`:

```json
{ "v": 1, "units": { "l4u03": { "read": ["l4u03-t1"], "sets": 2, "wrote": ["l4u03-w1"] } },
  "drafts": { "l4u03-w1": { "text": "...", "ticks": [true, false], "at": 1798100000000 } },
  "mine": ["v4:cuenca"] }
```

Drafts can be deleted one by one, and "Clear my writing" removes them all.

Accessibility: text-first screens; every control reachable by keyboard; the
language marked on every piece of target text (`lang`, and `dir="rtl"` inside
`<bdi>` for Hebrew, including table cells and letter-bank keys); results
announced in a polite live region; no colour-only meaning; reduced motion
respected; touch targets of 48 px.

Tests (`web/tests/test_langplus_advanced.py`, picked up by `run_all.py`):
band rules (u11 never lists a level above 2; bzj never above 4); normalising
per language; accent slip is helped; unknown translation goes to "judge";
table and form drills from a fixture; voice fallbacks when `hasVoice` is
false; gloss longest-match and Hebrew word lookup; grammar search ignores
accents; placement staircase; mirror counts; a level file that fails any
framework check is refused by the loader; the page makes no request outside
the app's own files; nothing with the words score, grade or per cent is on
any advanced screen.

## 7. Code: iPhone

New files only: `WeatherFrog/LanguagePlus/LangAdvanced.swift` (model, loader,
engine), `WeatherFrog/LanguagePlus/LangAdvancedViews.swift` (SwiftUI
screens), `WeatherFrogTests/LangAdvancedTests.swift`.

- `struct LangAdvFramework: Decodable`, `struct LangLevelFile: Decodable`
  with nested `Unit`, `GrammarEntry`, `Word`, `Text`, `Drill`, `Writing`
  mirroring the JSON names. `Drill` is decoded by its `type` into an enum
  with one case per exercise type; an unknown type is skipped, not fatal.
- `enum LangAdvanced` with the same pure functions as the web table, same
  names in Swift style (`offeredLevels(band:code:framework:)`,
  `normalise(_:code:)`, `checkAnswer(_:given:code:)`, `tableDrills`,
  `formDrills`, `buildSet`, `glossAt`, `wordIndex`, `searchGrammar`,
  `mirror`, `stepPlacement`, `placementResult`).
- Loader reads `lang-advanced-framework.json` and
  `lang-<code>-level<N>.json` from the bundle (the framework needs an app
  copy under that name; it does not exist yet).
- Views: `LangAdvTrackView`, `LangAdvLevelView`, `LangAdvUnitView`,
  `LangAdvGrammarView` (uses `.searchable`), `LangAdvReaderView`,
  `LangAdvDrillView`, `LangAdvWritingView`. Tap-to-gloss: each paragraph is
  laid out as tappable word runs so a tap maps to a paragraph and offset.
  Right-to-left layout on Hebrew text containers only.
- Storage: `langAdvanced.v1.<code>` in UserDefaults, same JSON as the web
  record. Speech through the existing speaking helper; no recognition is
  used in the advanced levels.
- The registry entry is a `LangFeature` with id "advanced", order 20, and
  the same `available` rule.
- Tests: the web cases again, with one shared fixture
  `web/tests/fixtures/langplus-advanced.json` (a two-unit sample level and
  expected results) decoded on both platforms.

## 8. Hooks into shared files (none made yet)

Each is a small edit for whoever owns the file.

| File | Edit |
|---|---|
| `web/js/langplus/registry.js` | add "advanced" to `FEATURE_FILES` once `advanced.js` exists |
| `web/js/langplus/level.js` | the "I am 11 or older" line on the card, the older-learner card, `learner` and `adv` in settings; `levelPlan` returns the "lots" plan when a band above u11 is set |
| `web/index.html` | link `css/langplus-advanced.css` |
| `web/sw.js` | add `js/langplus/advanced.js`, the css and `data/lang/advanced-framework.json` to the shell list; runtime caching for `data/lang/*.level*.json` |
| `web/tests/test_data_copies.py` | compare every `<code>.level<N>.json` and the framework with their app copies |
| `WeatherFrog/LanguagePlus/LangPlusRegistry.swift` | register the advanced feature |
| iPhone level card and grown-up area | the same line, card and settings |
| `WeatherFrog/Animals/` | `lang-advanced-framework.json`, a copy of the framework |

## 9. Rules carried over

- No network use beyond the app's own files. No accounts, ads, tracking,
  scores, streaks or timers. Any link out sits behind the existing "Ask a
  grown-up" gate; the advanced screens contain none.
- The microphone is not used.
- Texts are our own writing. No sentence is copied from a source. Every
  fact has a source and year; disputed or uncertain things are written as
  disputed or uncertain, which is also what level 6 teaches (`g6.hedging`,
  `g6.cause-effect`).
- Every file is `reviewed: false` until a fluent speaker has read it, and
  the existing "not yet checked by speakers" line shows on its screens.
- Nothing identifies a learner. Drafts stay on the device.

## 10. Writing the 30 level files

One writer per file, working from the framework and section 4, in this
order per file: words (with forms), grammar entries, texts with glosses and
questions, drills, writing tasks, placement items. Then
`python3 tools/check_lang_level.py <file>` (the framework's `checks`), then
the app copy. Suggested order of work: level 3 for all eight languages
first, so the code can be tried against real files; then 4; then 5 and 6.

Size guide: a level 3 file is about 150 KB, a level 6 file about 400 KB.

## 11. Decisions for the owner

1. The "older" line on the children's card: this design shows "I am 11
   or older" as plain text. The alternative is to put the choice only in the
   grown-up area. Recommended: the text line, with a grown-up switch to
   hide it.
2. Whether bands should be shared with Geography Animals as one question
   asked once. Recommended: yes.
3. Whether Kriol should have a level 4 at all before a Kriol speaker has
   reviewed level 3. Recommended: write level 3, have it read, then decide.

## 12. Unverified or doubtful

- No source listed in the framework was re-read when it was written. Titles,
  years and uses are from memory.
- All Belize Kriol grammar notes need a Kriol speaker and the grammar book.
  Nineteen of the 28 notes are marked `bzjSure: false`; the rest are also
  unreviewed.
- The match between Hebrew and Russian teaching traditions and the CEFR
  letters is approximate.
- Notes on regional usage describe tendencies, not rules.
- The store's handling of new key prefixes, the names of the iPhone level
  card types, and any age setting in Geography Animals were not checked.
- Device voices for sound-pair drills are untested.
- The file sizes in section 10 are estimates.
