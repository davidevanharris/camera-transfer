# Geography Animals: build specification

A sub-app inside Weather Frog that teaches children the geography of every region and country in the world,
starting with Panama. The child says how old they are (or what grade they are in) once, at the start, and every
screen then fits them.

This document is the contract between eight builders (W1 to W8, section 6) who work at the same time and do not
talk to each other. If something here is unclear, follow the nearest rule in this document and say so in your
report. Do not invent a new shared name.

Written 2026-12. Nothing in it has been compiled or run.

Contents: 0 rules for everyone · 1 age and grade bands · 2 structure · 3 activities · 4 data · 5 code layout and
interfaces · 6 work orders W1 to W8 · 7 open points.

---

## 0. Rules for every builder

Product
- A children's app. No accounts, ads, tracking or analytics. Nothing leaves the device except the weather
  requests the app already makes to Open-Meteo (credited on screen where shown).
- No links out. If one is ever needed it goes behind the existing "Ask a grown-up" gate (`web/js/gate.js`
  `openGate`, `WeatherFrog/UI/GrownUpGate.swift` `GrownUpLink`).
- No scores, streaks, timers, lives, "wrong" sounds or failure states. A wrong tap shows where the right answer
  is and the child carries on. The passport is a collection: stamps are never counted against a target and never
  taken away.
- No new picture files. Maps, flags, diagrams, ships and stamps are drawn in code (SVG on the web, `Path` /
  `Canvas` in SwiftUI). The only pictures used are the app's existing animal sprites and landscapes.
- Words are our own, kind and plain. Every fact shown must be in the data files with a `src`. Do not write a
  fact into code. Do not copy sentences from sources.
- Be accurate and respectful about peoples, Indigenous nations, borders and history. Where something is
  disputed, the data says so in a `note`; show the note, do not smooth it over.
- Nothing that identifies the owner, their devices, location or email in any file.

Working tree
- About fifty helpers are editing this tree. Create new files only, in the folders named in your work order.
  Only the builder named for a shared-file hook (section 5.6) touches that shared file, with small edits.
- No git commands that change anything; no xcodebuild, xcodegen, simulator, browser test runs, installs or
  downloads. Allowed checks: `node --check <file>` and small `python3` JSON or syntax checks.
- Do not edit `project.yml`, plists, `.github`, `web/js/mesh3d.js`, `web/js/scene3d.js`, `web/tools`,
  `web/models3d`. (New Swift files under `WeatherFrog/` and new JSON files under `WeatherFrog/Animals/` are
  picked up by `project.yml` as it stands.)
- Swift cannot be compiled here: open the real definition of every existing type and function you call and copy
  its name and labels exactly. iOS 17 or later.

Accessibility (both platforms)
- Everything works with a keyboard / VoiceOver. Every map has a list of the same things beside or under it
  (a map is never the only way to reach something).
- Touch targets at least 44 pt. Colour is never the only signal. Respect reduced motion (web
  `prefers-reduced-motion` and the app's "Still" movement choice; iOS `accessibilityReduceMotion`): swap
  pictures instead of moving them.
- Bands 1 and 2: every fact has a "read it to me" button (web `web/js/read-it-to-me.js` shows the pattern; iOS
  `ReadAloud` / `ReadItButton` in `WeatherFrog/UI/ReadItToMe.swift`).

---

## 1. Age and grade at the start

### 1.1 The card

The first time Geography Animals is opened, one calm card is shown before anything else. Title: "How old are
you?" On its right (below, on a narrow screen): "Or, what grade are you in?"

- Left column, ages: buttons 5, 6, 7, 8, 9, 10, 11, 12, 13, 14.
- Right column, US grades: K, 1, 2, 3, 4, 5, 6, 7, 8.
- Under both: one wide button "Older".
- One line under the buttons: "This helps the app choose the right words and maps for you. You can change it
  any time. It stays on this device."

One tap chooses and goes straight to the World screen. There is no "Next" button and nothing to type. The choice
is kept on the device (section 5.1). A small button "Change my age" is always on the hub's first screen and
reopens the card with the current choice marked. On any country page a quiet pair of buttons "Easier words" /
"More detail" moves one band down or up (kept; it changes the band, not the recorded age).

### 1.2 The four bands

| Band | Ages | US grades | Close to |
|---|---|---|---|
| b1 | 5 to 6 | K, 1 | England Key Stage 1 (lower); C3 band K-2; Geography for Life grade 4 benchmarks, first steps |
| b2 | 7 to 8 | 2, 3 | Key Stage 1 (upper) into Key Stage 2; C3 K-2 into 3-5 |
| b3 | 9 to 11 | 4, 5 | Key Stage 2; C3 3-5; Geography for Life grade 4 benchmarks, secure |
| b4 | 12 to 14, "Older" | 6, 7, 8 | Key Stage 3; C3 6-8; Geography for Life grade 8 benchmarks |

`bandFor`: age 5,6 -> 1; 7,8 -> 2; 9,10,11 -> 3; 12,13,14 -> 4; grade K,1 -> 1; 2,3 -> 2; 4,5 -> 3; 6,7,8 -> 4;
"older" -> 4. (Age 11 is b3 and grade 6 is b4 on purpose: Key Stage 2 ends at 11, and the C3 middle band and
Key Stage 3 begin at grade 6 / age 11 to 12. The "More detail" button covers the child on the edge.)

### 1.3 What children are expected to learn (the basis for the bands)

Sources: *Geography for Life: National Geography Standards*, second edition (National Council for Geographic
Education, 2012), with its six essential elements: (1) The World in Spatial Terms, (2) Places and Regions,
(3) Physical Systems, (4) Human Systems, (5) Environment and Society, (6) The Uses of Geography. *College, Career
and Civic Life (C3) Framework for Social Studies State Standards*, geography strand D2.Geo.1 to D2.Geo.12
(National Council for the Social Studies, 2013), in four groups: Geographic Representations (Geo.1-3),
Human-Environment Interaction: Place, Regions and Culture (Geo.4-6), Human Population: Spatial Patterns and
Movements (Geo.7-9), Global Interconnections (Geo.10-12). *National curriculum in England: geography programmes
of study*, Key Stages 1 to 3 (Department for Education, 2013). The lines below are our own summaries, not
quotations.

- **b1 (5-6).** Name and find the seven continents and five oceans. Know that some places are hot and some cold,
  and that this has to do with the Equator and the poles. Use everyday geography words (beach, coast, forest,
  hill, mountain, sea, ocean, river, season, weather; city, town, village, farm, port). Use a globe and a simple
  map with a key; use up, down, near, far, left, right and the four compass directions. Say what a place is like
  and how weather affects what people do there. (KS1 locational knowledge, place knowledge, human and physical
  geography, skills; C3 Geo.1-4 at K-2; Geography for Life elements 1 and 2.)
- **b2 (7-8).** All of b1, plus: compare a place far away with their own place (same / different); know a
  country has a capital, neighbours, regions and a flag; read a map with symbols; follow a simple route; know
  seasons differ between places; know plants and animals live in habitats that suit them. (KS1 place knowledge
  into KS2; C3 Geo.2, Geo.3, Geo.5, Geo.6 at K-2; Geography for Life elements 2 and 3.)
- **b3 (9-11).** Locate countries, with a focus on the Americas and Europe; use latitude and longitude, the
  Equator, hemispheres and the tropics; use the eight compass points, scale and a key; describe climate zones,
  biomes, rivers, mountains and volcanoes; describe settlement, land use, trade and natural resources; explain
  how people adapt to and change their environment; study one region of North or South America in depth
  (Panama is exactly that). (KS2 programme of study; C3 Geo.1-8 at 3-5; Geography for Life elements 1 to 5.)
- **b4 (12+).** Read climate graphs and thematic maps and reason from data; explain how physical and human
  processes work together (a canal that depends on rainfall and forest); population, cities, trade and how the
  goods people use tie distant places together; how change in one place affects another; ask geographic
  questions and weigh sources, including where sources disagree. (KS3 programme of study; C3 Geo.1-12 at 6-8;
  Geography for Life elements 1 to 6.)

### 1.4 Exactly what changes per band

| | b1 | b2 | b3 | b4 |
|---|---|---|---|---|
| Text per fact | 1 sentence, at most 12 words | at most 2 short sentences, about 25 words | at most 3 sentences, about 50 words | at most 4 sentences, about 80 words; numbers and proper terms |
| Reading help | read aloud button on every fact; big pictures | read aloud button on every fact | read aloud on request (one button per part) | none by default |
| Numbers | none, or "about four million" | rounded, in words or simple figures | rounded figures with units | figures with units, year and "sources differ" where the data says so |
| Vocabulary | everyday words only | a new word is explained in the same sentence | glossary words (`parts.*.words`) are dotted and tap to explain | proper terms used freely; glossary still there |
| World map | 7 continents, 5 oceans, big labels, Equator as "the warm middle line" | plus Equator, poles | plus tropics, hemispheres, lat/lon grid every 30 degrees | plus polar circles, Prime Meridian; coordinates shown on tap |
| Country map | outline, capital, 3 to 5 picture places (`minBand` 1) | plus neighbours, seas, main cities, regions by name | plus rivers, ranges, parks, 8-point compass, scale bar | plus all layers, coordinates, layer switches |
| Units | none | child's units from the app | child's units | child's units, with the other in brackets |
| Facts shown | only facts with `minBand` 1 | `minBand` <= 2 | `minBand` <= 3 | all |
| History | 3 steps at most, no dates | steps with "long ago" style dates | dates | dates and the harder truths the data gives for b4 |
| Quiz | 2 picture choices | 2 to 3 choices | 3 choices, some "find it on the map" | 3 to 4 choices, some from the climate graph |

Rule for text: every fact carries `text` with `b1` required and `b2`, `b3`, `b4` optional. The band's text is
used if present, else the nearest lower band (`bandText`). A fact with `minBand` above the child's band is not
shown at all. Writers: the b1 line must be true by itself, not a teaser.

### 1.5 Which parts and activities appear, and what each teaches

| Part or activity | b1 | b2 | b3 | b4 | Teaches (GfL element; C3; England) |
|---|---|---|---|---|---|
| World screen | yes | yes | yes | yes | 1; Geo.1-2; continents and oceans (KS1) |
| Where is it | yes | yes | yes | yes | 1, 2; Geo.2-3; locational knowledge |
| Map explorer | yes | yes | yes | yes | 1, 2; Geo.1-3; maps, symbols and keys |
| Find it | yes (2 big targets) | yes | yes | yes | 1; Geo.2; locational knowledge |
| Compass and directions | 4 points | 4 points | 8 points | 8 points and bearings in degrees | 1; Geo.1; compass directions (KS1 four, KS2 eight) |
| Land and water | yes | yes | yes | yes | 3; Geo.2, Geo.10; physical geography |
| Weather and climate (live weather) | yes | yes | yes | yes | 3, 5; Geo.4; weather patterns, hot and cold places |
| Climate graph reader | no | no | yes (read one bar) | yes (compare, explain) | 3, 6; Geo.2, Geo.10; climate zones, interpreting data (KS2-KS3) |
| Animals and habitat matcher | yes | yes | yes | yes | 3; Geo.2, Geo.6; habitats, biomes |
| People and places | yes | yes | yes | yes | 2, 4; Geo.3, Geo.6; human geography, place knowledge |
| How people use the land | short | yes | yes | yes | 4, 5; Geo.4, Geo.7-8, Geo.11; land use, trade, resources |
| Journey (canal) | yes (watch and tap) | yes | yes (water levels) | yes (profile, why it needs rain) | 4, 5; Geo.7, Geo.11-12; trade links, human-environment interaction |
| Bigger or smaller | pictures only | yes | yes (figures) | yes (figures, density) | 1, 6; Geo.3; comparing places, scale |
| History | 3 steps | yes | yes | yes | 6; Geo.5; how places change |
| Flag and flag painter | paint | paint, meaning | paint, meaning | meaning, history | 2, 4; Geo.3; identity of a place |
| Words | yes | yes | yes | yes | 4; Geo.3; language and culture |
| Gentle quiz | yes | yes | yes | yes | recall, by part |
| Passport stamp | yes | yes | yes | yes | none: a keepsake |

---

## 2. Structure

```
Forecast (web) / Learn tab (iPhone)
  -> Geography Animals
       age card (first time only)
       World           flat map of 7 continents and 5 oceans; list of the same; passport button
         -> Continent  its UN subregions, each with its countries (flags of ready countries; names for all)
              -> Country page (only for countries in world.json "ready"; others show a fact card from world.json)
                   parts, in this order:  where, map, land, climate, animals, people, landuse, history, flag, words
                   activities hang off parts (2.2)
                   a gentle quiz at the end of each part that has quiz items
                   passport stamp when stamp.need parts have been opened
       Passport        every stamp collected, newest first
```

### 2.1 Screens

- **World.** The map is drawn from `world-shapes.json` (plate carree, section 4.3). Continents are tappable and
  each is also a big button in a list under the map, in order of size, with its name. Oceans are labelled and
  tappable (a one-line fact card: name and "about N million km2" from `world.json`, b3 and up). A marker shows
  the child's own saved place if there is one ("You are here", from the place already saved in the app; it is
  only drawn, never sent). A "Start here: Panama" card sits above the map while Panama is the only ready country.
- **Continent.** Title, a one-line count ("23 countries" = `un-member` entries; territories and others listed
  under their own small headings "Territories" and "Other places", each with its `note`). Countries are grouped
  by UN subregion (`world.json` `subregions`). A ready country is a big tile with its flag drawn in code and
  "Explore". A country that is not ready yet is a plain row; tapping it opens a small fact card built only from
  `world.json`: name, capital (with `capitalNote`), continent, languages (with `languageNote`), currency, area,
  population with its year, `note`, and "More about this country is coming." Never hide a country because it has
  no page.
- **Country page.** Header: flag, name (and `nameLocal` marked with its language), "Easier words / More detail".
  Then the ten parts as cards down the page (b1 and b2: one part open at a time, big "Next" card; b3 and b4: a
  contents strip at the top). Each part is the same for every country:

| Part id | Title | What it shows (all from the country file) |
|---|---|---|
| `where` | Where is it? | locator: the world with the continent lit, then the continent with the country lit (`parts.where.locator`); `parts.where.facts`; distance and direction from the child's place ("about 5,000 km south-east of you") from b2; link to compass and to bigger-or-smaller |
| `map` | Map | the map explorer (3.1) with `map.regions`, `map.places`, `map.lines`, `map.areas`, `map.seas`, `map.neighbours`; link to Find it |
| `land` | Land and water | `parts.land.facts`, glossary words, the map with only physical layers lit |
| `climate` | Weather and climate | live weather now at `parts.climate.liveAt` beside the child's own place (3.9); `parts.climate.facts`; seasons strip; the climate through the year (12 small bars for rain, a line for temperature; from b3 it opens the climate graph reader) |
| `animals` | Animals | `parts.animals.list`: each of the app's animals that lives there, drawn with its sprite, its habitat (`map.habitats`, with the app's landscape picture), one band line, and a button that opens the animal's existing card; link to the habitat matcher |
| `people` | People and places | `parts.people.facts`: capital, languages, peoples, daily life, food, music |
| `landuse` | How people use the land | `parts.landuse.facts`: farming, cities, trade; link to the Journey |
| `history` | A little history | `parts.history.steps` as a stepping-stone path, one step on screen at a time |
| `flag` | Flag | the flag drawn from `parts.flag.shapes`, `parts.flag.facts`; link to the flag painter |
| `words` | Words | `parts.words.languages[].items`: hello and thank you, with the sound guide and a speak button when the device has a voice for that language; if `inLanguageAnimals` is true, a button "Learn more Spanish in Language Animals" |

- **Passport.** A page of round stamps drawn in code (country name around the rim, the country's `stamp.pic`
  in the middle, the day it was collected). No empty slots, no "0 of 195".

### 2.2 Where activities hang

`where` -> compass, compare. `map` -> findit. `climate` -> climategraph (b3 and up). `animals` -> habitat.
`landuse` -> journey (one button per entry in `journeys`). `flag` -> flagpaint. Every part -> quiz, when
`quiz[partId]` has an item for the band.

### 2.3 The passport stamp

A part counts as explored when it has been opened and scrolled or stepped to its end, or when one of its
activities has been finished. When `stamp.need` different parts (5 for Panama) are explored, the stamp is
collected: one soft animation (an animal presses the stamp), the line `stamp.line`, and the stamp is in the
passport for good. Exploring more parts changes nothing about the stamp. No part is "required".

---

## 3. Activities (work orders in detail)

Common to all: an activity is opened from its part and has a "Back to <part title>" button; it can be left at
any moment and nothing is lost; finishing it marks its part explored. Text comes from the data through
`bandText`. On the web each is a module with the default export described in 5.2; on iPhone each is the view
named in 5.5.

### 3.1 Map explorer (W2 web `parts/map.js`; W6 iPhone `GeoMapExplorerView`)
The country map fills the width; pinch or buttons (+, -, "Whole country") zoom between 1x and 6x; drag pans;
the map cannot be dragged off screen. Tap a region: it lights, its name is read to screen readers, and a card
under the map shows its name, kind ("Province", "Comarca: a region an Indigenous people governs"), capital and
band text. Tap a place marker or a line (river, canal): same card. When a region has no `poly` (Panama today),
a tap inside the outline picks the nearest `labelAt` (`nearestRegion`) and the region is shown as a soft circle
around its label, not as a made-up border. Under the map: the same things as a list, grouped "Regions",
"Places", "Rivers and mountains", each row doing what the tap does. Layers shown follow `minBand` (1.4). b4:
switches for layers; tap anywhere shows latitude and longitude to one decimal.

### 3.2 Find it (W2 web `act/findit.js`; W6 `GeoFindItView`)
"Can you find Volcán Barú?" with the map below and the name read aloud. A tap within the target's reach
(`max(24 px, 6% of map width)`, or inside its polygon) makes the place glow and an animal hops to it, with the
place's band line. Any other tap: the tapped spot shows its own name if it has one ("That is David."), then the
right place pulses gently with "Here it is." and waits for a tap. Nothing is counted. Five places a sitting,
chosen from `map.places` and `map.regions` with `minBand` <= band (b1: two, the capital and one picture place).
"Show me" is always there. Ends with "You found them all." and the choice "More places" or "Back".

### 3.3 Compass and directions (W2 web `act/compass.js`; W6 `GeoCompassView`)
A compass rose drawn in code beside the map. Two modes. "Which way?": "The ship is at Colón. Which way is
Panama City?" with 4 buttons (b1, b2: N, E, S, W with arrows) or 8 (b3, b4). The right arrow is the compass
point nearest the true bearing (`bearingDeg`, `compass4` / `compass8`); a neighbour point in the 8-point game is
answered "Close! It is south-east." "Go that way": an animal stands on a place; the child taps a direction and
the animal walks to the nearest place in that 90 (or 45) degree sector, naming it. b4 also shows the bearing in
degrees and the distance in km. Pairs come from `map.places` (never two places closer than 0.3 degrees).

### 3.4 Flag painter (W3 web `act/flagpaint.js`, drawing in `flag.js`; W7 `GeoFlagPainterView`, `GeoFlagView`)
The flag's outline with every `paint: true` shape empty, and a paint pot for each colour in `flag.colors` (each
pot has a name and a pattern so colour is not the only signal). Tap a pot, tap a shape. A shape with the true
colour gets a tiny sparkle; any other colour simply stays (it is the child's painting). "Show me the real flag"
places the real one beside the painting at any time. When all shapes match, the flag waves once and
`flag.facts` are offered. b4 skips painting by default and opens on the meaning, with "Paint it" as an option.

### 3.5 Journey (W4 web `act/journey.js`; W8 `GeoJourneyView`)
For each entry in `journeys`: the route drawn on the country map (zoomed to the path's bounds plus 20%), a
vehicle drawn in code (`vehicle: "ship"`), and the list of `stops`. The child taps "Go" and the ship moves along
`path` to the next stop, where its card opens (name, band text). For a stop of `kind: "lock"` a side-view
diagram drawn in code plays: gates close, water rises or falls by `steps` chambers to `level`, gates open; the
child can tap "Fill" / "Empty" to do each chamber (b1 just watches and taps "Next"). b3 and b4 see a level
profile along the bottom (height in metres at each stop, from `level`). Reduced motion: the ship jumps from stop
to stop and the lock shows before and after pictures. The last stop ends with a small celebration from the
reward stage and marks `landuse` explored. For Panama the stops and their facts are in the data; the code knows
nothing about Panama.

### 3.6 Bigger or smaller (W3 web `act/compare.js`; W7 `GeoCompareView`)
Three cards. **Area:** two outlines drawn to the same scale (the country's `map.outline` beside a square whose
area equals the other country's `area` from `world.json`; b1 sees only "Panama is smaller than Colombia" with
the two shapes). **People:** two rows of people-dots, one dot for a rounded number, scaled so the larger row has
at most 40 dots; b3 and b4 see the figures and the year; b4 also people per km2. **How far:** great-circle
distance (`haversineKm`) from the child's saved place to the capital, with a line on the small world map and
"about 5,200 km" (rounded to 2 significant figures; miles if the app's units are imperial), plus the compass
direction. The other country is the child's own if it can be told from the saved place (`homeCountry`), else
the first in `compare.with`; a row of chips offers the rest of `compare.with`. With no saved place the "How
far" card says "Add your place on the Forecast screen to see how far Panama is from you." Nothing about the
child's place is ever sent anywhere: it is arithmetic on the device.

### 3.7 Climate graph reader (W3 web `act/climategraph.js`; W7 `GeoClimateGraphView`), b3 and b4 only
The twelve months of `parts.climate.months`: bars for rain (mm), a line with dots for temperature, both axes
labelled, drawn in code, each month reachable by keyboard / VoiceOver ("October: 330 millimetres of rain, 27
degrees"). Tap a month to read it. Prompts with no score: b3 "Tap the wettest month.", "Tap a dry-season
month."; b4 also "How much more rain falls in October than in February?" (answer shown by tapping both) and one
"Why?" line from `parts.climate.facts`. If the child's own place has a forecast loaded, today's temperature
there is marked on the temperature axis as "You, today" (one day is not a climate: the label says so). When
`months.check` is true the graph carries the line "These numbers are still being checked."

### 3.8 Animal-habitat matcher (W4 web `act/habitat.js`; W8 `GeoHabitatView`)
The habitats in `map.habitats` across the top, each with its name and the app's landscape picture
(`land-<landscape>.webp`), and the animals of `parts.animals.list` below as sprites. Tap an animal, then a
habitat (or drag). The right home: the animal walks in and does its special pose (sprite cell 4), with its band
line. Another home: the animal peeks in, comes back, and its real home glows: "The pygmy sloth lives in the
mangroves." Each animal's name opens its existing card. On the map above, a marker shows where that habitat is
(`habitats[].at`). When all are home: a group cheer on the reward stage.

### 3.9 Live weather (W3 web `weather.js`, shown in `parts/climate.js`; W7 `GeoLiveWeatherCard`)
One small Open-Meteo request for the point `parts.climate.liveAt`, through the app's existing code only: web
`getJSON(homeWeatherURL(lat, lon, S.units))` from `web/js/data.js` and `normaliseHome` from
`web/js/animal-home-weather.js`; iPhone `WeatherService.currentData(latitude:longitude:units:)` and
`AnimalHomeWeather.reading(from:)`. The answer is kept for one hour (web `wf-geo-wx:<iso2>-<units>` in
localStorage; iPhone a file `geo-wx-<iso2>-<units>.json` in the caches folder) and one from the future is not
used. The card says: "Right now in Panama City it is 31° and raining. It is day there." and, if the child's
place has a forecast already loaded (web `currentWeather()`; iPhone `model.selectedWeather` through
`AnimalHomeWeather.here(_:)`), "Where you are it is 4° and cloudy." No new request is made for the child's own
place. Use the existing word helpers (`homeDeg`, `skyWord` / `AnimalHomeWeather.degrees`, `.skyWord`). If no
answer comes the card is simply not shown; the rest of the part works offline. Credit line under it: "Weather:
Open-Meteo." No claim is made about what today's weather means.

### 3.10 Gentle quiz and the reward stage (W4 web `quiz.js`, `reward.js`; W8 `GeoQuizView`, `GeoRewardStage`)
The language section's round runner (`web/js/langplus/runner.js` `runRounds`, iPhone `LangRoundRunner`) is tied
to a language context and a spaced-repetition store, and no reward "stage" module exists in the tree at the
time of writing, so Geography Animals has a small one of its own, with the same manners.

- Items come from `quiz[partId]`, filtered by band, at most 4 a sitting. Kinds: `choice` (2 to 4 buttons, text
  and/or picture), `find` (tap a place on the map; uses the map engine), `month` (tap a month on the climate
  graph; b3 and up).
- Right answer: the choice glows, the `why` line shows, and an animal on the stage does a trick. Any other
  answer: that button dims quietly, the right one glows with "Here it is." and its `why`, and the child taps it
  to go on. No counting, no "wrong".
- **Stage:** a strip along the bottom with up to three of the country's animals (`parts.animals.list`, sprites
  from the existing atlases: cell 0 resting, 1 and 2 moving, 3 eating, 4 its special thing). `cheer(n)` plays
  trick `n mod 4`: `hop` (cells 1 and 2 alternate with a small jump), `special` (cell 4 held for 1.5 s), `spin`
  (one turn), `together` (all three hop in a wave). Reduced motion: show cell 4 with no movement. The stage also
  announces the trick in words for screen readers ("The golden frog waves.").
- End card: "You finished. The animals loved it." with the facts met listed, and "Back to <part>". If
  `web/js/langplus/stage.js` (web) or a `LangRewardStage` type (iPhone) appears later, `reward.js` /
  `GeoRewardStage` may wrap it, keeping the interface in 5.2 / 5.5 unchanged.

---

## 4. Data

All data is JSON, UTF-8, in `web/data/geo/`, with a byte-identical copy for the iPhone app under a flat name in
`WeatherFrog/Animals/` (the app bundle is flat):

| Web | iPhone copy | Written by |
|---|---|---|
| `web/data/geo/world.json` | `WeatherFrog/Animals/geo-world.json` | architect (done) |
| `web/data/geo/world-shapes.json` | `WeatherFrog/Animals/geo-world-shapes.json` | architect (done) |
| `web/data/geo/country-template.json` | `WeatherFrog/Animals/geo-country-template.json` | architect (done) |
| `web/data/geo/countries/<iso2>.json` | `WeatherFrog/Animals/geo-<iso2>.json` | content author (not one of W1 to W8); `pa` first |

Fallback while `countries/pa.json` does not exist: `loadCountry("pa")` (web) and `GeoLibrary.country("pa")`
(iPhone) use the template file, which is a small, true Panama. A country file with `template: true` is shown
with no special marking. Builders: develop and test against the template; never depend on a fact being present
(every part must cope with an empty list).

Rules for every data file: keys that start with `_` are notes for people and are ignored; every fact carries
`src` ("source name (year)"); points are `[lon, lat]` in degrees, east and north positive; a top-level `check`
array lists what still needs checking; unknown keys are ignored by readers; readers never crash on a missing
key (web: guard; Swift: every property optional or defaulted).

### 4.1 `world.json`

```
{
  "version": 1,
  "src": "...", "year": 2026, "srcNote": "...",
  "notes": { "continent": "...", "status": "...", "point": "...", "projection": "..." },
  "continents": [ { "id": "asia", "name": "Asia", "area": 44600000, "labelAt": [lon, lat] }, ... 7 ],
  "continentsSrc": "...",
  "oceans": [ { "id": "pacific", "name": "Pacific Ocean", "area": 165000000, "labelAt": [lon, lat] }, ... 5 ],
  "oceansSrc": "...",
  "subregions": [ { "id": "central-america", "name": "Central America", "continent": "north-america" }, ... 22 ],
  "ready": ["pa"],                       // lower-case iso2 of countries that have a page
  "check": [ { "a2": "PA", "why": "..." }, ... ],
  "countries": [ {
      "a2": "PA", "a3": "PAN", "name": "Panama",
      "capital": "Panama City" | null,
      "lat": 8.98, "lon": -79.52,        // the capital, 2 decimals; or the place itself when pointIs is "centre"
      "pointIs": "capital" | "centre",
      "continent": "north-america",      // africa | antarctica | asia | europe | north-america | oceania | south-america
      "subregion": "central-america" | null,
      "area": 75417,                     // km2, may be a decimal for the smallest
      "pop": 4520000, "popYear": 2024,
      "languages": ["Spanish"],
      "currency": { "code": "PAB", "name": "Panamanian balboa" } | null,
      "status": "un-member" | "un-observer" | "other" | "territory",
      "of": "GB",                        // territories only: a2 of the country it belongs with
      "spans": ["europe", "asia"],       // optional: lies on two continents
      "capitalNote": "...", "languageNote": "...", "note": "..."   // optional, child-readable, neutral
  }, ... 250 ]
}
```

Contents as written: 193 `un-member`, 2 `un-observer` (Holy See, State of Palestine), 6 `other` (Antarctica,
Cook Islands, Kosovo, Niue, Taiwan, Western Sahara), 49 `territory`. That is all 249 ISO 3166-1 entries plus
Kosovo (`XK` / `XKX`, a temporary code). By continent, members: Africa 54, Asia 47, Europe 43, North America 23,
Oceania 14, South America 12. Order in the file: by status, then by name; screens sort as they need.

Display rules: "country" means `un-member` or `un-observer`. The count on a continent screen is those. `other`
and `territory` entries are shown under their own headings with their `note` and, for territories, "Part of /
belongs with <name of `of`>" in neutral words. `capitalNote`, `languageNote` and `note` are always shown where
the field they explain is shown (b1: read aloud on tap, not printed in full). Population is shown as "about
4.5 million (2024)", never to the last person.

### 4.2 `country-template.json` = the shape of `countries/<iso2>.json`

Open the file: it is the reference. Summary of the shape (`T` means a band-text object `{b1, b2?, b3?, b4?}`;
`minBand` and `maxBand` are optional on any item and default to 1 and 4):

```
{
  "format": 1, "template": true?,                 // template only in the template file
  "iso2": "pa", "iso3": "PAN", "name": "Panama", "nameLocal": "Panamá", "nameLocalLang": "es",
  "continent": "north-america", "subregion": "central-america",
  "src": "...", "year": 2026, "check": ["..."],
  "stats": { "area": {km2, src}, "pop": {n, year, src}, "capital": {name, lat, lon, src},
             "highest": {name, m, src}, "coastKm": number|null, "currency": {text, src}, "languages": [..] },
  "map": {
    "projection": { "kind": "equirect", "lon0": -80.1, "lat0": 8.4, "k": 0.9893 },
    "bounds": [west, south, east, north],
    "outline":   [ [ [lon,lat], ... ] ],          // one ring per piece of mainland
    "islands":   [ { id, name, poly: [[lon,lat],...] } ],
    "neighbours":[ { a2, name, labelAt: [lon,lat] } ],
    "seas":      [ { id, name, labelAt, minBand? } ],
    "regions":   [ { id, name, kind: "province"|"comarca"|"state"|"region"|..., capital|null, labelAt, poly: [[lon,lat],...]|null, text: T, src } ],
    "places":    [ { id, name, kind: "capital"|"city"|"town"|"port"|"mountain"|"volcano"|"lake"|"island"|"park"|"site", lat, lon, minBand, text: T, animal?: "<animal id>", src } ],
    "lines":     [ { id, name, kind: "river"|"canal"|"range"|"road"|"border", points: [[lon,lat],...], minBand, text: T, src } ],
    "areas":     [ { id, name, kind: "lake"|"gulf"|"forest"|"park", poly, minBand, src } ],
    "habitats":  [ { id, name, at: [lon,lat], text: T, landscape: "<landscape id in landscapes.json>", src } ]
  },
  "parts": {
    "where":   { title, facts: [Fact], locator: { lon, lat, zoom: "<continent id>" } },
    "land":    { title, facts: [Fact], words: [ { word, minBand, means, src } ] },
    "climate": { title, liveAt: { name, lat, lon }, facts: [Fact],
                 seasons: [ { id, name, months: [1..12], text: T, src } ],
                 months: { place, tempC: [12 numbers], rainMm: [12 numbers], check?: true, src } },
    "animals": { title, intro: T, list: [ { animal: "<animal id>", habitat: "<habitat id>", place?: "<place id>", text: T, src } ] },
    "people":  { title, facts: [Fact] },
    "landuse": { title, facts: [Fact] },
    "history": { title, steps: [ { id, when: "1903", year: 1903|null, text: T, src } ] },
    "flag":    { title, ratio: [3,2], colors: { name: "#rrggbb" },
                 shapes: [ { id, t: "rect"|"star"|"circle"|"poly", ..., fill: "<colour name>", paint: true?, label } ],
                 facts: [Fact] },
    "words":   { title, languages: [ { code, name, inLanguageAnimals: bool,
                 items: [ { id, t, en, say, tr?, src } ] } ] }
  },
  "journeys": [ { id, title, vehicle: "ship", minBand, intro: T, path: [[lon,lat],...],
                  stops: [ { id, at: <index into path>, name, kind: "sea"|"lock"|"lake"|"cut"|"bridge"|"port"|"town", steps?, level?, text: T, src } ] } ],
  "compare": { "with": ["CR","CO","US","GB","JM"] },
  "quiz": { "<part id>": [ { id, kind: "choice", minBand, q: T, choices: [ { id, text: T, pic?, minBand? } ], answer: "<choice id>", why: T, src }
                         | { id, kind: "find", minBand, q: T, target: { layer: "places"|"regions", id }, why: T, src }
                         | { id, kind: "month", minBand, q: T, answer: <1..12>, why: T, src } ] },
  "stamp": { title, pic, need: 5, line: T }
}
Fact = { id, text: T, minBand?, maxBand?, place?: "<place id>", pic?: "<pic>", src }
<pic> = "animal:<animal id>:<cell 0-9>" | "land:<landscape id>" | "emoji:<one emoji>"   // the same idea as the language files' icons
```

Flag shapes: units are flag units, `ratio[0]` wide and `ratio[1]` tall, x to the right, y down, drawn in list
order. `rect` has `x, y, w, h`; `star` has `cx, cy, r, points` (one point straight up, inner radius 0.382 r for
five points); `circle` has `cx, cy, r`; `poly` has `pts: [[x,y],...]`. A flag that cannot be drawn well with
these (a coat of arms) gets its simple parts drawn and a `facts` line that says the real flag has a detailed
emblem in the middle.

### 4.3 Projection (one, simple, stated in every file that has shapes)

Equirectangular, per file: `x = (lon - lon0) * k`, `y = -(lat - lat0)`, with `k = cos(lat0)` (so shapes are not
stretched at the country's latitude; `k = 1`, `lon0 = lat0 = 0` for the world). Units are degrees; the map
engine scales and centres `bounds` into the view with equal scale on both axes. `[west, south, east, north]`
bounds never cross the antimeridian in a country file (a country that does, such as Fiji, shifts its longitudes
into 0..360 and says so in `projection.shift360: true`). Distances and directions are never read off the map:
they are computed on the sphere (`haversineKm`, `bearingDeg`, Earth radius 6371 km).

### 4.4 `world-shapes.json`

`{ version, what, accuracy: "stylised", src, check, projection, bounds: [-180,-90,180,90], lines: [ { id, name,
lat | lon } ], linesSrc, continents: [ { id, polys: [ [[lon,lat],...], ... ] } ] }`. Seven continents as coarse
hand-drawn polygons with whole-degree corners. They are drawings, not coastlines; the World screen says nothing
that depends on their exact edges. Oceans are not shapes: they are the background, with labels at
`world.json` `oceans[].labelAt`.

### 4.5 Saved on the device

Web `localStorage["wf-geo:v1"]`, iPhone `UserDefaults` key `"geo.v1"` (a JSON string). Same shape:

```
{ "v": 1,
  "pick": { "kind": "age" | "grade" | "older", "value": 5..14 | "K" | 1..8 | null } | null,
  "band": 1..4 | null,                    // set from pick; then moved by Easier / More detail
  "seen": { "pa": ["where", "map", ...] },
  "stamps": { "pa": "2026-12-24" } }      // the day it was collected, local date
```

Nothing else is stored. Live weather copies are separate (3.9). "Start again" (two taps, in the hub's footer
under "For grown-ups") clears `wf-geo:v1` / `geo.v1` only.

---

## 5. Code layout and interfaces

### 5.1 Web files

```
web/js/geo/store.js        W1   age band, seen parts, stamps
web/js/geo/loader.js       W1   world, shapes and country files; home country
web/js/geo/geomath.js      W1   projection and sphere arithmetic (pure, no DOM)
web/js/geo/ui.js           W1   h(), band text, pictures, fact cards, read-aloud button
web/js/geo/registry.js     W1   loads parts and activities by file; use() for shared modules
web/js/geo/hub.js          W1   age card, World, Continent, fact card, Passport, routing, ctx
web/js/geo/map.js          W2   map engine (SVG): draw, pan, zoom, hit-test, markers, locator
web/js/geo/parts/map.js    W2   Map part = map explorer
web/js/geo/act/findit.js   W2
web/js/geo/act/compass.js  W2
web/js/geo/country.js      W3   the country page shell (header, parts in order, activity buttons, stamp)
web/js/geo/parts/where.js land.js climate.js animals.js people.js landuse.js history.js flag.js words.js   W3
web/js/geo/flag.js         W3   flag drawing
web/js/geo/weather.js      W3   live weather at one point
web/js/geo/act/flagpaint.js compare.js climategraph.js   W3
web/js/geo/act/journey.js  W4
web/js/geo/act/habitat.js  W4
web/js/geo/quiz.js         W4
web/js/geo/reward.js       W4
web/css/geo.css            W1   hub, cards, shared classes (prefix .geo-)
web/css/geo-map.css        W2   (prefix .gm-)
web/css/geo-country.css    W3   (prefix .gc-)
web/css/geo-play.css       W4   (prefix .gp-)
web/tests/test_geo_data.py test_geo_hub.py   W1
web/tests/test_geo_map.py                    W2
web/tests/test_geo_country.py                W3
web/tests/test_geo_play.py                   W4
```

Import rule. Any builder may import statically from the existing app modules and from W1's five library files
(`store.js`, `loader.js`, `geomath.js`, `ui.js`, `registry.js`). A module owned by W2, W3 or W4 is reached by
another builder only through `ctx.use(name)`, which resolves to the module or `null`; every caller copes with
`null` by leaving that feature out (no map engine: show the list only; no quiz: no quiz button). This is what
lets the four web builders finish in any order.

### 5.2 Web interfaces (exact names)

**`store.js` (W1)**
```js
export const GEO_KEY = "wf-geo:v1";
export const BANDS = [1, 2, 3, 4];
export const AGES = [5, 6, 7, 8, 9, 10, 11, 12, 13, 14];
export const GRADES = ["K", 1, 2, 3, 4, 5, 6, 7, 8];
export function bandFor(pick)            // {kind:"age"|"grade"|"older", value} -> 1..4 (null for nonsense)
export function getPick()                // -> pick | null
export function setPick(pick)            // saves pick and band; -> band
export function getBand()                // -> 1..4 | null (null: show the age card)
export function nudgeBand(by)            // by = +1 | -1, clamped; -> band
export function bandText(text, band)     // T | string -> string ("" if none); nearest lower band, then b1
export function shows(item, band)        // (item.minBand||1) <= band <= (item.maxBand||4)
export function markSeen(iso2, partId)   // -> true when this made the stamp newly collected
export function seenParts(iso2)          // -> string[]
export function hasStamp(iso2)           // -> boolean
export function stamps()                 // -> [{ iso2, day }] newest first
export function collectIfReady(iso2, need) // called by markSeen; -> boolean (newly collected)
export function resetGeo()
export function onChange(fn)             // -> function that removes the listener
export function _forget()                // tests: drop the in-memory copy
```
`markSeen` needs `need`: it reads it from the last country passed to `setStampNeed(iso2, need)` (also exported),
which `hub.js` calls when a country opens; default 5.

**`loader.js` (W1)**
```js
export const GEO_DATA = "data/geo/";
export function loadWorld()              // -> Promise<world | null>, asked once
export function loadShapes()             // -> Promise<shapes | null>, asked once
export function loadCountry(iso2)        // -> Promise<country | null>; countries/<iso2>.json, else the template when its iso2 matches
export function validWorld(doc)          // -> boolean
export function validCountry(doc, iso2)  // -> boolean (format 1, iso2, map.outline, parts object)
export function countryByA2(world, a2)   // -> entry | null (any case)
export function countriesIn(world, continentId)  // -> { subregions: [{ id, name, countries: [entry] }], territories: [entry], others: [entry] } sorted by name
export function isReady(world, a2)       // -> boolean
export function isCountry(entry)         // un-member or un-observer
export function homeCountry(world, place)// place from state.js currentPlace(); uses place.cc, else the last part of place.region; -> entry | null
export function aboutNumber(n)           // 4520000 -> "about 4.5 million"; 75417 -> "about 75,000"
```

**`geomath.js` (W1)** pure functions, also used by tests through `node`:
```js
export const EARTH_KM = 6371;
export function makeProjection(proj)     // {lon0, lat0, k, shift360?} -> { to([lon,lat]) -> [x,y], from([x,y]) -> [lon,lat] }
export function fit(bounds, proj, width, height, pad = 12) // -> { scale, dx, dy, toScreen([lon,lat]) -> [px,py], toLonLat([px,py]) -> [lon,lat] }
export function pointInPoly(pt, poly)    // [lon,lat], [[lon,lat],...] -> boolean (even-odd)
export function inOutline(pt, country)   // inside any outline ring or island
export function nearestRegion(country, pt) // region whose poly holds pt, else nearest labelAt; -> region | null
export function nearestPlace(country, pt, band) // -> { place, km } | null
export function haversineKm(a, b)        // [lon,lat] x2 -> km
export function bearingDeg(a, b)         // initial bearing 0..360, 0 = north, 90 = east
export function compass4(deg)            // -> "N" | "E" | "S" | "W"
export function compass8(deg)            // -> "N" | "NE" | "E" | "SE" | "S" | "SW" | "W" | "NW"
export const COMPASS_WORDS = { N: "north", NE: "north-east", E: "east", SE: "south-east", S: "south", SW: "south-west", W: "west", NW: "north-west" };
export function boundsOf(points, grow = 0) // -> [w, s, e, n]
export function alongPath(points, t)     // t 0..1 by length -> [lon,lat]
export function roundKm(km, imperial)    // -> { n, unit: "km" | "miles", text: "about 5,200 km" } (2 significant figures)
```

**`ui.js` (W1)**
```js
export function h(tag, attrs, ...children)   // same manners as langplus/runner.js h(); geo has its own copy
export function svg(tag, attrs, ...children) // SVG-namespace elements
export function pic(spec, size = 64)         // "animal:golden:0" | "land:panama" | "emoji:🚢" -> element (aria-hidden); unknown -> empty span
export function animalButton(animalId)       // sprite + common name; a <button data-learn="<id>">, which app.js already turns into the animal's card
export function factCard(ctx, fact)          // band text, picture, read-aloud (b1, b2), "src" kept in data-src (not shown)
export function readButton(text)             // null when the browser cannot speak English (see read-it-to-me.js canSpeak)
export function sectionTitle(text, level = 2)
export function chips(items, { pressed, onPick, label }) // a row of toggle buttons
export function announce(text)               // polite live region inside #geoRoot
export function reducedMotion()              // prefers-reduced-motion, or the app's Still movement choice
```

**`registry.js` (W1)**
```js
export const PART_FILES = ["where", "map", "land", "climate", "animals", "people", "landuse", "history", "flag", "words"];
export const ACT_FILES = ["findit", "compass", "compare", "flagpaint", "climategraph", "journey", "habitat"];
export const ACTS_OF = { where: ["compass", "compare"], map: ["findit"], climate: ["climategraph"], animals: ["habitat"], landuse: ["journey"], flag: ["flagpaint"] };
export const LIBS = { map: "./map.js", country: "./country.js", flag: "./flag.js", weather: "./weather.js", quiz: "./quiz.js", reward: "./reward.js" };
export function use(name)                // -> Promise<module | null>; never rejects; asked once per name
export function loadParts()              // -> Promise<part[]> in PART_FILES order (missing or broken files left out)
export function loadActs()               // -> Promise<act[]>
export function part(id), act(id)        // -> loaded module's default export | null
export function register(kind, feature)  // tests: add by hand; -> remove function
```
Tests may set `window.__wfGeoOnly = { parts: [...], acts: [...], libs: [...] }` so files not written yet are not
asked for.

**Part and activity modules** (`parts/<id>.js`, `act/<id>.js`) default-export:
```js
export default {
  id: "where",                    // = the file name
  kind: "part" | "act",
  title: "Where is it?",          // a part uses country.parts[id].title when present
  icon: "emoji:🧭",               // a <pic>
  minBand: 1,
  available(ctx) -> boolean,      // false when the country has no data for it, or the band is too low
  mount(el, ctx) -> unmount       // draws into el; returns a function that stops timers and listeners
};
```
An activity calls `ctx.done()` when finished (marks its part explored and offers the way back).

**`ctx`, built by `hub.js` `makeCtx(country)` (W1)** and passed to every `mount`:
```js
{
  world, shapes, country,          // data (country is null on World and Continent screens)
  band,                            // 1..4
  t(text) -> string,               // bandText(text, band)
  shows(item) -> boolean,
  units,                           // "metric" | "imperial" (S.units)
  home,                            // { name, lat, lon, entry: world entry | null } | null   (from currentPlace(); never sent anywhere)
  hereWeather(),                   // -> the forecast already loaded for the child's place, or null (currentWeather())
  use(name) -> Promise<module|null>,
  go(route), back(),               // route: { screen: "world"|"continent"|"country"|"part"|"act"|"passport"|"age", continent?, iso2?, part?, act?, arg? }
  openPart(id), openAct(id, arg),  // inside the open country
  seen(partId),                    // store.markSeen + the stamp moment when newly collected
  done(),                          // for activities
  quizFor(partId) -> items[],      // country.quiz[partId] filtered by band
  announce(text), reducedMotion,
  openLanguage(code)               // leaves to Language Animals (showTab("language") via #openLanguage) with wf-lang set
}
```

**`hub.js` (W1)**
```js
export function initGeo()                // called once by app.js at boot: wires #geoRoot clicks; sets window.__wfGeo
export function showGeo()                // called by app.js showTab("geo"): loads data on first use, draws the current route
export function makeCtx(country)
export function geoBackTarget()          // -> true if Escape / the back button should go one geo screen back (false: leave to Forecast)
export function geoBack()
```
`window.__wfGeo()` (for tests) returns `{ ready, band, route, parts: [ids], acts: [ids], stamps: [iso2], seen: {iso2: [ids]} }`.
The hub always draws a plain list (continents; countries) so the sub-app works when `map.js` is missing; when
`use("map")` resolves it adds the map above the list. The country screen is `use("country")`'s
`mountCountry(el, ctx)`; if that is missing the hub lists the loaded parts as buttons and mounts a part itself.

**`map.js` (W2)**
```js
export function createMap(el, { kind: "country" | "world" | "continent", ctx, country, continent, layers, interactive = true, label }) -> {
  el,                               // the wrapper (svg + zoom buttons)
  setLayers(layers),                // { regions, places, lines, areas, seas, neighbours, grid, habitats }: booleans; default from band
  highlight(kind, id | null),       // "region" | "place" | "line" | "continent" | "country"
  addMarker({ id, lon, lat, label, pic?, kind? }), removeMarker(id), moveMarker(id, [lon,lat], { ms }),
  addPath(id, points, { dashed }), removePath(id),
  zoomTo(bounds, { ms }), reset(),
  hit(clientX, clientY) -> { lonlat: [lon,lat], region, place, line, continent } ,
  toScreen([lon,lat]) -> [px,py],
  onTap(fn),                        // fn(hit); also fired by keyboard on focusable regions and markers
  destroy()
}
export function locator(el, ctx, { lon, lat, zoom })   // the two-step "Where is it?" picture; -> destroy function
export function outlinePath(country, width, height)    // -> an SVG path "d" string of the outline scaled to fit (for compare.js and stamps)
export function compassRose(size, points = 8)          // -> SVG element
```
Drawn as one inline SVG with `viewBox` in projected units, layers as `<g>` groups, labels as `<text>` sized in
screen pixels (re-laid out on zoom), pan and zoom by changing the `viewBox` (pointer events; pinch with two
pointers; wheel with ctrl; keyboard + and - and arrow keys when the map has focus). Regions and markers are
focusable buttons (`role="button"`, `aria-label`).

**`country.js` (W3)** `export function mountCountry(el, ctx) -> unmount` (header, parts, activity buttons from
`ACTS_OF`, quiz buttons, stamp moment, "Easier words / More detail"), `export function stampSVG(country, day,
size)`.

**`flag.js` (W3)** `export function flagSVG(flag, { width = 120, paint = null, outlineOnly = false } = {}) -> SVG
element` (`paint`: `{ shapeId: colourName | null }`), `export function starPoints(cx, cy, r, points)`.

**`weather.js` (W3)** `export async function liveAt(iso2, point, units, { ask = true, now = Date.now() } = {}) ->
{ temp, code, isDay, precip } | null`, `export function liveSentence(name, there, here) -> string`,
`export const GEO_WX_TTL = 3600e3`, `export const GEO_WX_SOURCE = "Weather: Open-Meteo."`.

**`quiz.js` (W4)** `export function runQuiz(el, ctx, items, { title, onDone } = {}) -> stop function`,
`export function pickItems(items, band, max = 4)`. **`reward.js` (W4)** `export const TRICKS = ["hop", "special",
"spin", "together"]`, `export function makeStage(el, ctx, animalIds) -> { cheer(n = 0) -> trick name, rest(),
destroy() }`.

### 5.3 How the web sub-app is reached (W1 only)

`web/index.html` (five small edits): (a) after the `langplus.css` link, four links: `css/geo.css`,
`css/geo-map.css`, `css/geo-country.css`, `css/geo-play.css` (a missing stylesheet is harmless); (b) directly
after the `#openLanguage` button, a second button of the same pattern:
`<button type="button" class="la-open geo-open" id="openGeo">` with picture 🌍, **Geography Animals**, small
text "Explore the world, one country at a time"; (c) after the `#tab-language` section, a new section
`<section class="screen plain" id="tab-geo" role="region" aria-labelledby="h-geo" hidden>` holding
`<button type="button" class="back" id="geoBack">‹ Forecast</button>`, `<h1 class="title" id="h-geo"
tabindex="-1">Geography Animals</h1>` and `<div id="geoRoot" data-ready="0"></div>`; (d) one `<li>` in the
privacy list beside the Language Animals line: "In Geography Animals: the age or grade chosen, and the stamps
collected."; (e) nothing else.

`web/js/app.js` (seven one-line edits, re-reading each line first): import `{ initGeo, showGeo, geoBackTarget,
geoBack }` from `./geo/hub.js`; add `"geo"` to `SCREENS`; in `showTab` treat `"geo"` like `"language"` for
`tabName`; add `if (name === "geo") showGeo();`; in the click handler add `openGeo` (showTab("geo"), focus
`#h-geo`) and `geoBack` (`if (geoBackTarget()) geoBack(); else { showTab("forecast"); $("openGeo").focus(); }`);
in the Escape handler add the same for `S.tab === "geo"`; call `initGeo()` after `initLanguage()`.
Because `hub.js` is imported statically by `app.js`, `hub.js` and what it imports statically (W1's own files
only) must never throw at load.

`web/sw.js`: add W1's own files and the three data files that exist to `SHELL`, and raise `VERSION` by one.
Do **not** list other builders' files: `cache.addAll` fails the whole install if one is missing. They are kept
by the worker's normal "answer from the cache, refresh behind" rule the first time they are used. (A later
pass adds them once every file exists: section 7.)

`web/tests/run_all.py`: one block after the `test_langplus_*` loop that does the same for `test_geo_*.py`.
`web/tests/test_data_copies.py` is not edited: `test_geo_data.py` checks the geo copies itself.

### 5.4 iPhone files

```
WeatherFrog/Geography/GeoStore.swift          W5   GeoBand, GeoPick, GeoStore
WeatherFrog/Geography/GeoModels.swift         W5   every Decodable type for the three kinds of file
WeatherFrog/Geography/GeoLibrary.swift        W5   loading from the bundle, home country, number words
WeatherFrog/Geography/GeoMath.swift           W5   projection and sphere arithmetic (pure)
WeatherFrog/Geography/GeoUI.swift             W5   shared small views
WeatherFrog/Geography/LearnView.swift         W5   the Learn tab
WeatherFrog/Geography/GeographyAnimalsView.swift  W5   root, age card, World, Continent, fact card, Passport
WeatherFrog/Geography/GeoMapView.swift        W6   map engine
WeatherFrog/Geography/GeoMapExplorerView.swift GeoFindItView.swift GeoCompassView.swift   W6
WeatherFrog/Geography/GeoCountryView.swift    W7   country page and the nine simple parts
WeatherFrog/Geography/GeoFlagView.swift       W7   flag drawing and painter
WeatherFrog/Geography/GeoCompareView.swift GeoClimateGraphView.swift GeoLiveWeather.swift   W7
WeatherFrog/Geography/GeoJourneyView.swift GeoHabitatView.swift GeoQuizView.swift GeoRewardStage.swift   W8
WeatherFrogTests/GeoStoreTests.swift GeoDataTests.swift   W5
WeatherFrogTests/GeoMapTests.swift                        W6
WeatherFrogTests/GeoCountryTests.swift                    W7
WeatherFrogTests/GeoPlayTests.swift                       W8
```
Swift has no "missing module" fallback: every builder writes against the names below exactly, and W5's types
are the only ones more than one builder uses. A builder never defines a type outside its own files' prefixes
(W5 `Geo…` in its files and `LearnView`; W6 `GeoMap…`, `GeoFindIt…`, `GeoCompass…`; W7 `GeoCountry…`,
`GeoPart…`, `GeoFlag…`, `GeoCompare…`, `GeoClimate…`, `GeoLive…`; W8 `GeoJourney…`, `GeoHabitat…`, `GeoQuiz…`,
`GeoReward…`, `GeoLock…`). Private helpers are `private` / `fileprivate`.

### 5.5 iPhone interfaces (exact names)

**`GeoStore.swift` (W5)**
```swift
enum GeoBand: Int, CaseIterable, Codable, Comparable { case b1 = 1, b2, b3, b4 }   // < by rawValue
enum GeoPick: Equatable, Codable { case age(Int), grade(Int), older }               // grade 0 = Kindergarten
    var band: GeoBand { get }
@MainActor final class GeoStore: ObservableObject {
    static let key = "geo.v1"
    init(defaults: UserDefaults = .standard, today: @escaping () -> Date = Date.init)
    @Published private(set) var pick: GeoPick?
    @Published private(set) var band: GeoBand?            // nil: show the age card
    @Published private(set) var seen: [String: [String]]  // iso2 -> part ids
    @Published private(set) var stamps: [String: String]  // iso2 -> "2026-12-24"
    func choose(_ pick: GeoPick)
    func nudge(_ by: Int)
    @discardableResult func markSeen(_ part: String, in iso2: String, need: Int = 5) -> Bool   // true: stamp newly collected
    func hasStamp(_ iso2: String) -> Bool
    var stampList: [(iso2: String, day: String)] { get }   // newest first
    func reset()
}
```

**`GeoModels.swift` (W5)** all `Decodable, Equatable`, every property optional or defaulted, unknown keys ignored,
`_` keys ignored. Property names are the JSON keys.
```swift
struct GeoText: Decodable, Equatable { var b1: String; var b2: String?; var b3: String?; var b4: String?
    func text(_ band: GeoBand) -> String }          // nearest lower band; also decodes from a bare string
struct GeoLonLat: Decodable, Equatable { var lon: Double; var lat: Double }   // decodes from [lon, lat]
struct GeoBounds: Decodable, Equatable { var west, south, east, north: Double } // decodes from [w, s, e, n]
struct GeoProjection: Decodable, Equatable { var kind: String; var lon0: Double; var lat0: Double; var k: Double; var shift360: Bool }
protocol GeoBanded { var minBand: Int? { get }; var maxBand: Int? { get } }
extension GeoBanded { func shows(_ band: GeoBand) -> Bool }

struct GeoWorld      { version, src, year, srcNote; continents: [GeoContinent]; oceans: [GeoOcean]; subregions: [GeoSubregion]; ready: [String]; countries: [GeoWorldEntry] }
struct GeoContinent  { id, name: String; area: Double; labelAt: GeoLonLat }
struct GeoOcean      { id, name: String; area: Double; labelAt: GeoLonLat }
struct GeoSubregion  { id, name, continent: String }
struct GeoWorldEntry: Identifiable { a2, a3, name: String; capital: String?; lat, lon: Double; pointIs, continent: String; subregion: String?;
                       area: Double; pop: Int; popYear: Int; languages: [String]; currency: GeoCurrency?; status: String; of: String?;
                       spans: [String]?; capitalNote, languageNote, note: String?; var id: String { a2 }; var isCountry: Bool }
struct GeoCurrency   { code, name: String }
struct GeoShapes     { projection: GeoProjection; bounds: GeoBounds; lines: [GeoShapeLine]; continents: [GeoContinentShape] }
struct GeoShapeLine  { id, name: String; lat: Double?; lon: Double? }
struct GeoContinentShape { id: String; polys: [[GeoLonLat]] }

struct GeoCountry: Identifiable { format: Int; template: Bool; iso2, iso3, name: String; nameLocal, nameLocalLang: String?; continent, subregion: String?;
                       stats: GeoStats?; map: GeoCountryMap; parts: GeoParts; journeys: [GeoJourney]; compare: GeoCompare?; quiz: [String: [GeoQuizItem]]; stamp: GeoStamp?; var id: String { iso2 } }
struct GeoCountryMap { projection: GeoProjection; bounds: GeoBounds; outline: [[GeoLonLat]]; islands: [GeoIsland]; neighbours: [GeoNeighbour]; seas: [GeoSea];
                       regions: [GeoRegion]; places: [GeoPlace]; lines: [GeoLine]; areas: [GeoArea]; habitats: [GeoHabitat] }
struct GeoIsland { id, name; poly: [GeoLonLat] }      struct GeoNeighbour { a2, name; labelAt: GeoLonLat }      struct GeoSea: GeoBanded { id, name; labelAt; minBand, maxBand }
struct GeoRegion: Identifiable { id, name, kind: String; capital: String?; labelAt: GeoLonLat; poly: [GeoLonLat]?; text: GeoText?; src: String? }
struct GeoPlace: Identifiable, GeoBanded { id, name, kind: String; lat, lon: Double; minBand, maxBand: Int?; text: GeoText?; animal: String?; src: String?; var at: GeoLonLat }
struct GeoLine: Identifiable, GeoBanded { id, name, kind: String; points: [GeoLonLat]; minBand, maxBand; text: GeoText?; src: String? }
struct GeoArea: Identifiable, GeoBanded { id, name, kind: String; poly: [GeoLonLat]; minBand, maxBand; src: String? }
struct GeoHabitat: Identifiable { id, name: String; at: GeoLonLat; text: GeoText?; landscape: String?; src: String? }
struct GeoFact: Identifiable, GeoBanded { id: String; text: GeoText; minBand, maxBand: Int?; place, pic, src: String? }
struct GeoParts { where_: GeoWherePart? (key "where"); land: GeoLandPart?; climate: GeoClimatePart?; animals: GeoAnimalsPart?; people: GeoFactsPart?;
                  landuse: GeoFactsPart?; history: GeoHistoryPart?; flag: GeoFlag?; words: GeoWordsPart? }
struct GeoFactsPart { title: String?; facts: [GeoFact] }
struct GeoWherePart { title; facts; locator: GeoLocator? }      struct GeoLocator { lon, lat: Double; zoom: String }
struct GeoLandPart { title; facts; words: [GeoGlossWord] }       struct GeoGlossWord: GeoBanded { word, means: String; minBand, maxBand; src }
struct GeoClimatePart { title; liveAt: GeoLivePoint?; facts; seasons: [GeoSeason]; months: GeoMonths? }
struct GeoLivePoint { name: String; lat, lon: Double }           struct GeoSeason { id, name: String; months: [Int]; text: GeoText?; src }
struct GeoMonths { place: String?; tempC: [Double]; rainMm: [Double]; check: Bool; src: String? }
struct GeoAnimalsPart { title; intro: GeoText?; list: [GeoAnimalEntry] }   struct GeoAnimalEntry { animal: String; habitat, place: String?; text: GeoText?; src }
struct GeoHistoryPart { title; steps: [GeoHistoryStep] }         struct GeoHistoryStep: Identifiable { id: String; when: String?; year: Int?; text: GeoText; src }
struct GeoFlag { title: String?; ratio: [Double]; colors: [String: String]; shapes: [GeoFlagShape]; facts: [GeoFact] }
struct GeoFlagShape: Identifiable { id, t, fill: String; paint: Bool; label: String?; x, y, w, h, cx, cy, r: Double?; points: Int?; pts: [[Double]]? }
struct GeoWordsPart { title; languages: [GeoWordLanguage] }      struct GeoWordLanguage { code, name: String; inLanguageAnimals: Bool; items: [GeoWordItem] }
struct GeoWordItem: Identifiable { id, t, en: String; say, tr, src: String? }
struct GeoJourney: Identifiable, GeoBanded { id, title, vehicle: String; minBand, maxBand; intro: GeoText?; path: [GeoLonLat]; stops: [GeoStop] }
struct GeoStop: Identifiable { id, name, kind: String; at: Int; steps: Int?; level: Double?; text: GeoText?; src }
struct GeoCompare { with: [String] }
struct GeoQuizItem: Identifiable, GeoBanded { id, kind: String; minBand, maxBand; q: GeoText; choices: [GeoQuizChoice]; answer: GeoQuizAnswer?; target: GeoQuizTarget?; why: GeoText?; src }
struct GeoQuizChoice: Identifiable, GeoBanded { id: String; text: GeoText?; pic: String?; minBand, maxBand }
enum GeoQuizAnswer: Decodable, Equatable { case choice(String), month(Int) }     struct GeoQuizTarget { layer, id: String }
struct GeoStamp { title: String?; pic: String?; need: Int; line: GeoText? }
struct GeoStats { area: GeoStatArea?; pop: GeoStatPop?; capital: GeoStatCapital?; highest: GeoStatHighest?; languages: [String] }
```
(Write each as a full struct with a lenient `init(from:)`; follow the pattern of `LanguagePack.swift` and
`LangProgressStore.swift` `LangLossy`.)

**`GeoLibrary.swift` (W5)**
```swift
enum GeoLibrary {
    static let world: GeoWorld?                       // geo-world.json
    static let shapes: GeoShapes?                     // geo-world-shapes.json
    static func country(_ iso2: String) -> GeoCountry? // geo-<iso2>.json, else geo-country-template.json when its iso2 matches; kept in memory
    static func decodeWorld(_ data: Data) -> GeoWorld?
    static func decodeShapes(_ data: Data) -> GeoShapes?
    static func decodeCountry(_ data: Data) -> GeoCountry?
    static func entry(_ a2: String, in world: GeoWorld) -> GeoWorldEntry?
    static func grouped(_ continent: String, in world: GeoWorld) -> (subregions: [(GeoSubregion, [GeoWorldEntry])], territories: [GeoWorldEntry], others: [GeoWorldEntry])
    static func isReady(_ a2: String, in world: GeoWorld) -> Bool
    static func homeEntry(for place: Place?, in world: GeoWorld) -> GeoWorldEntry?   // by the last part of place.region
    static func about(_ n: Double) -> String          // "about 4.5 million"
}
```

**`GeoMath.swift` (W5)** `enum GeoMath` with static functions mirroring `geomath.js`: `earthKm`, `project(_:
GeoLonLat, _: GeoProjection) -> CGPoint`, `unproject(_: CGPoint, _: GeoProjection) -> GeoLonLat`, `struct
GeoFit { init(bounds: GeoBounds, projection: GeoProjection, size: CGSize, pad: CGFloat = 12); func
toScreen(_: GeoLonLat) -> CGPoint; func toLonLat(_: CGPoint) -> GeoLonLat; var scale: CGFloat }`,
`pointInPolygon(_:_:)`, `inOutline(_:_: GeoCountry)`, `nearestRegion(_: GeoCountry, _: GeoLonLat) -> GeoRegion?`,
`nearestPlace(_: GeoCountry, _: GeoLonLat, band: GeoBand) -> (place: GeoPlace, km: Double)?`,
`haversineKm(_:_:)`, `bearingDegrees(_:_:)`, `compass4(_:) -> String`, `compass8(_:) -> String`,
`compassWords: [String: String]`, `bounds(of: [GeoLonLat], grow: Double = 0) -> GeoBounds`, `along(_:
[GeoLonLat], _ t: Double) -> GeoLonLat`, `roundedDistance(km: Double, units: Units) -> String`.

**`GeoUI.swift` (W5)** `struct GeoFactCard: View { init(fact: GeoFact, band: GeoBand) }`, `struct GeoPic: View {
init(_ spec: String?, size: CGFloat = 64) }` (animal sprite through `SpriteStore.image(id:cell:)`, landscape
picture, or emoji), `struct GeoAnimalButton: View { init(animalID: String) }` (opens the existing
`LearnMoreView(animal:)` in a sheet), `struct GeoBandButtons: View` ("Easier words" / "More detail"), `struct
GeoPanel<Content: View>: View { init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) }`
(the look of the app's `Card`), `struct GeoReadButton: View { init(id: String, text: String) }` (uses
`ReadAloud`; open `ReadItToMe.swift` first).

**`GeographyAnimalsView.swift` (W5)** `struct GeographyAnimalsView: View { init() }` owns `@StateObject private
var store = GeoStore()` and passes it down with `.environmentObject(store)`; it reads `@Environment(AppModel.self)`.
Inside: `GeoAgeCard`, `GeoWorldScreen`, `GeoContinentScreen(continent:)`, `GeoEntryCard(entry:)`,
`GeoPassportView`. Navigation is a `NavigationStack` that W5's `LearnView` owns; the hub pushes
`GeoCountryView(country:)` (W7).

**`LearnView.swift` (W5)** `struct LearnView: View { init() }`: a `NavigationStack` with the title "Learn" and two
big cards, each a `NavigationLink`: "Language Animals" (to the existing `LanguageAnimalsView()`, unchanged) and
"Geography Animals" (to `GeographyAnimalsView()`).

**W6** `struct GeoMapView: View { init(country: GeoCountry, band: GeoBand, layers: GeoMapLayers = .forBand,
highlight: GeoMapTarget? = nil, markers: [GeoMapMarker] = [], paths: [GeoMapPath] = [], focus: GeoBounds? = nil,
interactive: Bool = true, onTap: ((GeoMapHit) -> Void)? = nil) }`; `struct GeoWorldMapView: View { init(world:
GeoWorld, shapes: GeoShapes, band: GeoBand, lit: String? = nil, home: GeoLonLat? = nil, onTap: ((String) ->
Void)? = nil) }` (continent id); `struct GeoLocatorView: View { init(locator: GeoLocator, continent: String) }`;
`struct GeoMapLayers: OptionSet` (`.regions, .places, .lines, .areas, .seas, .neighbours, .grid, .habitats`,
`static func forBand(_:) `); `enum GeoMapTarget: Equatable { case region(String), place(String), line(String) }`;
`struct GeoMapMarker: Identifiable, Equatable { id: String; at: GeoLonLat; label: String; pic: String? }`;
`struct GeoMapPath: Identifiable, Equatable { id: String; points: [GeoLonLat]; dashed: Bool }`; `struct GeoMapHit
{ lonlat: GeoLonLat; region: GeoRegion?; place: GeoPlace?; line: GeoLine? }`; `struct GeoOutlineShape: Shape {
init(country: GeoCountry) }` (the outline scaled to fit its rect, for stamps and comparisons); `struct
GeoCompassRose: View { init(points: Int = 8) }`; screens `GeoMapExplorerView(country:)`,
`GeoFindItView(country:)`, `GeoCompassView(country:)`. Drawn with `Canvas` plus an overlay of accessibility
elements (one per region and marker); `MagnifyGesture` and `DragGesture` for zoom and pan, with + and - buttons.

**W7** `struct GeoCountryView: View { init(country: GeoCountry) }`; `struct GeoPartView: View { init(country:
GeoCountry, part: String) }`; `struct GeoFlagView: View { init(flag: GeoFlag, paint: [String: String]? = nil,
outlineOnly: Bool = false) }`; `struct GeoFlagPainterView: View { init(country: GeoCountry) }`; `struct
GeoCompareView: View { init(country: GeoCountry) }`; `struct GeoClimateGraphView: View { init(country:
GeoCountry) }`; `struct GeoLiveWeatherCard: View { init(country: GeoCountry) }`; `enum GeoLiveWeather { static
func reading(iso2: String, point: GeoLivePoint, units: Units, ask: Bool = true, now: Date = Date()) async ->
AnimalHomeWeather.Reading?; static func sentence(name: String, there: AnimalHomeWeather.Reading, here:
AnimalHomeWeather.Reading?) -> String; static let source = "Weather: Open-Meteo." }`; `struct GeoStampView: View
{ init(country: GeoCountry, day: String, size: CGFloat = 120) }`. `GeoCountryView` links to W6 and W8 screens by
the names in this section.

**W8** `struct GeoJourneyView: View { init(country: GeoCountry, journey: GeoJourney) }`; `struct GeoHabitatView:
View { init(country: GeoCountry) }`; `struct GeoQuizView: View { init(country: GeoCountry, part: String, onDone:
(() -> Void)? = nil) }`; `enum GeoQuiz { static func items(_ country: GeoCountry, part: String, band: GeoBand,
max: Int = 4) -> [GeoQuizItem] }`; `struct GeoRewardStage: View { init(animalIDs: [String], cheer: Int) }` (a
change of `cheer` plays trick `cheer % 4`); `enum GeoTrick: String, CaseIterable { case hop, special, spin,
together }`; `struct GeoLockDiagram: View { init(steps: Int, from: Double, to: Double, progress: Double) }`.

Every screen marks its part explored with `store.markSeen(part, in: country.iso2, need: country.stamp?.need ?? 5)`
and shows the stamp moment when that returns true (W7 provides `GeoStampView`; W6 and W8 just call `markSeen`
and let `GeoCountryView` show the moment when the child returns to it: `GeoCountryView` compares
`store.hasStamp` before and after).

### 5.6 Shared-file hooks: one owner each

| Shared file | Owner | The whole of the change |
|---|---|---|
| `web/index.html` | W1 | the five edits in 5.3 |
| `web/js/app.js` | W1 | the seven one-line edits in 5.3 |
| `web/sw.js` | W1 | W1's files and the data files added to `SHELL`; `VERSION` + 1 |
| `web/tests/run_all.py` | W1 | the `test_geo_*.py` loop |
| `WeatherFrog/WeatherFrogApp.swift` | W5 | in the fifth tab: `LanguageAnimalsView()` -> `LearnView()`, the comment line above it, and `Label("Languages", systemImage: "character.bubble.fill")` -> `Label("Learn", systemImage: "graduationcap.fill")`. The tag stays 4, so "-startTab 4" still opens it |
| `WeatherFrog/Core/PrivacyPage.swift` | W5 | one sentence beside the Language Animals one: the age or grade chosen and the stamps collected stay on the device (open the file; match its pattern; if it has a test that fixes the text, add the sentence to that test's expectation in a new `GeoDataTests` case instead of editing the old test) |

Nobody else edits any existing file. W2, W3, W4, W6, W7 and W8 create files only.

### 5.7 Tests (write them; do not run the browser ones)

Web tests use `from harness import test, ROOT` and register with `@test`, like `web/tests/test_language.py` and
`test_langplus_store.py`. Pure-arithmetic tests run `node` on `geomath.js` / `store.js` in the way
`test_langplus_store.py` does, if it does; otherwise through the page. iPhone tests are `XCTestCase` classes
with `@testable import WeatherFrog`, each with its own `UserDefaults` suite (see `LangProgressStoreTests.swift`).

- W1 `test_geo_data.py`: the three (later four) pairs of copies are byte-identical; `world.json` has 250 entries,
  193 / 2 / 6 / 49 by status, no duplicate `a2`, `a3` or name, every `lat`/`lon` in range, every `subregion`
  belongs to the entry's continent, every `of` exists, every `ready` code has a country file or the template;
  the template passes `validCountry`; every fact-like object (anything with `text.b1`) has `src`; every
  `animal` id is in `animals.json` and every `landscape` id in `landscapes.json`. `test_geo_hub.py`: `bandFor`
  table; first open shows the age card; one tap goes to World; the choice survives a reload; "Change my age"
  works; the continent list is there with no map module (`__wfGeoOnly`); a not-ready country opens the fact
  card with its `note`; no request leaves for any host but the page's own.
- W2 `test_geo_map.py`: projection round trip; `pointInPoly`; `nearestRegion` for a point near David is
  Chiriquí; `bearingDeg` Colón to Panama City is south-east; tap and keyboard both open a region card; Find it
  never shows a score.
- W3 `test_geo_country.py`: ten parts in order; band text changes with the band; `flagSVG` draws six shapes for
  Panama; live weather uses the fixture, is kept one hour, and the card is absent when the request fails;
  compare shows no distance without a saved place and makes no request.
- W4 `test_geo_play.py`: the journey visits every stop in order and ends; a lock with `steps: 3` shows three
  chambers; the habitat matcher never marks an animal wrong; the quiz has no count anywhere in its text;
  reduced motion swaps pictures.
- W5 `GeoStoreTests`, `GeoDataTests` (decode the three bundled files; counts as above; lenient decoding of a
  file with missing keys); W6 `GeoMapTests`; W7 `GeoCountryTests`; W8 `GeoPlayTests`: the same ideas as the web.

---

## 6. Work orders

Each builder: read section 0, then your order, then the sections it names. Report at the end: files created,
files edited (which hook), tests added, and everything unfinished, uncertain or unverified. Do not say it
compiles or passes.

**W1. Web framework and hub.** Files: `web/js/geo/store.js`, `loader.js`, `geomath.js`, `ui.js`, `registry.js`,
`hub.js`, `web/css/geo.css`, `web/tests/test_geo_data.py`, `test_geo_hub.py`. Implements: 5.2 `store.js`,
`loader.js`, `geomath.js`, `ui.js`, `registry.js`, `hub.js`, `ctx`; the age card (1.1), World, Continent, fact
card, Passport (2.1); stamp moment fallback (a plain line) when `country.js` is missing. Hooks: all of 5.3
(index.html, app.js, sw.js, run_all.py). May call: existing app modules (`state.js` `S`, `currentPlace`,
`currentWeather`; `util.js` `$`, `esc`, `store`; `animals.js` `animalById`, `spriteStyle`, `landImage`,
`landscapeById`; `read-it-to-me.js` `canSpeak`), and through `use()`: `map.createMap`, `map.locator`,
`country.mountCountry`, `flag.flagSVG` (country tiles; a coloured dot when missing).

**W2. Web map engine, map explorer, Find it, compass.** Files: `web/js/geo/map.js`, `parts/map.js`,
`act/findit.js`, `act/compass.js`, `web/css/geo-map.css`, `web/tests/test_geo_map.py`. Implements: 5.2
`map.js`; activities 3.1, 3.2, 3.3; band rules for map detail (1.4). May call: W1's library files statically
(`geomath.js` for all arithmetic: do not write a second projection), `ctx`, and `ctx.use("reward")` for the
hop in Find it (leave out when `null`).

**W3. Web country page parts, flag painter, comparisons, climate graph, live weather.** Files:
`web/js/geo/country.js`, `flag.js`, `weather.js`, `parts/where.js`, `land.js`, `climate.js`, `animals.js`,
`people.js`, `landuse.js`, `history.js`, `flag.js` (in `parts/`), `words.js`, `act/flagpaint.js`, `compare.js`,
`climategraph.js`, `web/css/geo-country.css`, `web/tests/test_geo_country.py`. Implements: 5.2 `country.js`,
`flag.js`, `weather.js`; parts table 2.1; activities 3.4, 3.6, 3.7, 3.9; stamp moment and `stampSVG`. May call:
W1's library files; `data.js` `getJSON`, `homeWeatherURL`; `animal-home-weather.js` `normaliseHome`, `homeDeg`,
`skyWord`; `ui.animalButton`; through `use()`: `map` (`locator`, `createMap`, `outlinePath`), `quiz.runQuiz`,
`reward.makeStage`.

**W4. Web Journey, habitat matcher, quiz and rewards.** Files: `web/js/geo/act/journey.js`, `act/habitat.js`,
`quiz.js`, `reward.js`, `web/css/geo-play.css`, `web/tests/test_geo_play.py`. Implements: 5.2 `quiz.js`,
`reward.js`; activities 3.5, 3.8, 3.10. May call: W1's library files; `animals.js` `animalById`, `spriteStyle`,
`CELL`, `landImage`; through `use()`: `map.createMap` (`addPath`, `addMarker`, `moveMarker`, `zoomTo`); with no
map the journey plays as the list of stops with the lock diagrams.

**W5. iPhone framework, hub, Learn tab, age card, store, loader.** Files: `GeoStore.swift`, `GeoModels.swift`,
`GeoLibrary.swift`, `GeoMath.swift`, `GeoUI.swift`, `LearnView.swift`, `GeographyAnimalsView.swift`,
`WeatherFrogTests/GeoStoreTests.swift`, `GeoDataTests.swift`. Implements: everything under W5 in 5.5; 1.1; 2.1
World, Continent, fact card, Passport. Hooks: `WeatherFrogApp.swift`, `PrivacyPage.swift` (5.6). May call:
`AppModel` (`selectedPlace`, `selectedWeather`, `units`), `Place`, `Units`, `SpriteStore`, `AnimalLibrary`,
`LearnMoreView`, `Card`, `MoodPalette` and `\.palette`, `ReadAloud`, `LanguageAnimalsView`; W6
`GeoWorldMapView`; W7 `GeoCountryView`, `GeoFlagView`, `GeoStampView`.

**W6. iPhone map engine, map explorer, Find it, compass.** Files: `GeoMapView.swift`,
`GeoMapExplorerView.swift`, `GeoFindItView.swift`, `GeoCompassView.swift`, `WeatherFrogTests/GeoMapTests.swift`.
Implements: W6 in 5.5; 3.1, 3.2, 3.3. May call: W5's types (`GeoMath` for all arithmetic), `GeoStore`, W8
`GeoRewardStage`.

**W7. iPhone country page parts, flag, comparisons, climate graph, live weather.** Files: `GeoCountryView.swift`,
`GeoFlagView.swift`, `GeoCompareView.swift`, `GeoClimateGraphView.swift`, `GeoLiveWeather.swift`,
`WeatherFrogTests/GeoCountryTests.swift`. Implements: W7 in 5.5; 2.1 country page; 3.4, 3.6, 3.7, 3.9. May
call: W5's types; `WeatherService.currentData(latitude:longitude:units:)`; `AnimalHomeWeather.reading(from:)`,
`.here(_:)`, `.degrees(_:)`, `.skyWord(code:isDay:)`, `.isFresh`-style freshness (write your own for your own
saved type); W6 `GeoMapView`, `GeoLocatorView`, `GeoOutlineShape`, `GeoMapExplorerView`, `GeoFindItView`,
`GeoCompassView`; W8 `GeoJourneyView`, `GeoHabitatView`, `GeoQuizView`, `GeoQuiz.items`, `GeoRewardStage`.

**W8. iPhone Journey, habitat matcher, quiz and rewards.** Files: `GeoJourneyView.swift`,
`GeoHabitatView.swift`, `GeoQuizView.swift`, `GeoRewardStage.swift`, `WeatherFrogTests/GeoPlayTests.swift`.
Implements: W8 in 5.5; 3.5, 3.8, 3.10. May call: W5's types; `SpriteStore.image(id:cell:)`, `AnimalLibrary`,
`AnimalPicture`; W6 `GeoMapView` (markers, paths, focus).

---

## 7. Open points (for whoever integrates)

1. `countries/pa.json` (and `geo-pa.json`) is not written. The template stands in. The Panama content needs: real
   province and comarca shapes, more places, the full people / food / music facts, checked monthly climate
   values, more quiz items for every part and band, and words in Indigenous languages only from sources their
   speakers publish.
2. Every figure in `world.json` was written from memory and is not yet checked against the sources named in its
   `src`. The `check` array lists the entries most in need. Do this before release.
3. `world-shapes.json` and the Panama outline are coarse hand drawings. Replace with better points (still as
   numbers in the JSON; no picture files).
4. `web/sw.js` lists only W1's files. When every geo file exists, add the rest to `SHELL`.
5. The Xcode project is generated from `project.yml`; new files need `xcodegen` to be run by a person. Nothing
   in this sub-app has been compiled or run.
6. The standards summaries in 1.3 are our own words from memory of the three documents; check the indicator
   numbers against the published texts before quoting them to parents or teachers.
7. If a language-section reward stage appears, decide whether `reward.js` / `GeoRewardStage` should wrap it.
