# Geography Animals: the advanced layer (bands b5 to b7)

This adds three bands for older learners on top of the base design in `docs/geography-animals-spec.md`
("the base spec"). It changes no base file's shape. Young children never see it: it appears only when one of
three new buttons on the age card is chosen, and nothing advanced is fetched otherwise.

Written 2026-12. Design only; nothing here has been compiled or run. Every rule in base spec section 0 holds
(no accounts, ads, tracking, scores, streaks, timers; no links out except behind the "Ask a grown-up" gate; our
own words; every fact in data with `src`; disputed things said to be disputed; shared-tree rules).

Contents: 1 bands · 2 who sees it · 3 sections and items · 4 data · 5 tools · 6 web code · 7 iPhone code ·
8 hooks · 9 tests · 10 work orders · 11 open points.

---

## 1. Bands

### 1.1 The three bands

| Band | Who | Card button | Close to | Language Animals band (for one shared meaning) |
|---|---|---|---|---|
| b5 | about 14 to 18 | "14 to 18" | AP Human Geography; IB Diploma Geography (SL/HL); England A level Geography; AP Environmental Science (parts) | s2 (14 to 17) |
| b6 | university | "University" | first and second year undergraduate: physical geography, human geography, GIS and cartography, regional geography of Latin America | ug |
| b7 | graduate | "Graduate" | research level: debates, methods, data sources, key literature by author and year, open questions | gr |

### 1.2 What each band is built against (our summaries, from memory of the published guides; check before
quoting to teachers: section 11)

- **b5.** AP Human Geography course framework (College Board): units on thinking geographically (maps,
  scale, data); population and migration; culture; political patterns (sovereignty, boundaries, devolution);
  agriculture and rural land use; cities and urban land use; industrial and economic development. IB Diploma
  Geography: core on population change, global climate (vulnerability and resilience) and resource security;
  options such as freshwater, oceans and coastal margins, geophysical hazards, urban environments; HL themes
  on power, places and networks, and global risks. England A level subject content (DfE): water and carbon
  cycles, landscape systems, global systems and governance, changing places, fieldwork and quantitative
  skills. What b5 does with Panama: read and make thematic maps, compute density and distance, interpret
  climate graphs, explain plate setting and hazards, the canal as a human-environment system, sovereignty
  and borders (the Canal Zone, comarcas), migration (the Darién).
- **b6.** Typical undergraduate modules: physical geography (plate tectonics and geomorphology, tropical
  climatology, hydrology, biogeography); human geography (population, urban, economic and political
  geography, political ecology); GIS and cartography (projections, scale, classification, remote sensing,
  spatial data quality); regional geography (Central America and the Caribbean). b6 adds formulas,
  named processes and named data sets, and asks the learner to compute and critique.
- **b7.** Research level: each item names the debate, the evidence on each side, the methods and data sources,
  and the literature by author and year (never quoted), and ends with what is still open. "Questions
  researchers still ask" and seminar prompts carry most of b7.

### 1.3 What changes per band

| | b5 | b6 | b7 |
|---|---|---|---|
| Text per item | up to about 90 words; terms explained once | up to about 120 words; named processes and formulas | up to about 140 words; debates, methods, refs by author and year |
| Refs list under an item | hidden | shown (author, year, a few words of what) | shown, with "disputed" or "open" marked |
| Problems | worked steps shown one at a time | steps on request | answer and a discussion line |
| Map start layers | `tools.layers.b5` | `tools.layers.b6` | `tools.layers.b7` |
| Measuring | distance; area | plus bearing, perimeter, projected vs sphere comparison | plus distortion read-out (scale factor at the point) |
| Climate compare | two stations, bars | plus annual total, wettest/driest, seasonality index | plus difference series and the "one year is not a climate" caveat with record length if given |
| Choropleth | category and density | plus class-break choice (equal interval, quantile) | plus a MAUP note and the raw table |
| Water budget | three sliders (rain, transits, lake area) | all sliders | all sliders, plus the list of what the model leaves out |

Text rule: every item has `text` `{b5, b6?, b7?}`. Use the band's text, else the nearest lower one (`advText`).
`b5` is required and must be true on its own. Items may carry `minBand` (5 to 7; default 5).

---

## 2. Who sees it, and how it is chosen

### 2.1 The age card gains three buttons

The base age card (base 1.1) has ages 5 to 14, grades K to 8, and one wide "Older" button. Under "Older" a
second row of three equal buttons is added, in plain text with no picture (so a child who cannot read has
nothing to aim at): **"14 to 18"**, **"University"**, **"Graduate"**. One line under them: "For secondary
school, university and graduate study."

A tap on one of them does two things, in this order: (1) the base `setPick({ kind: "older", value: null })`
(base band 4; the base store shape is unchanged), (2) `advChoose(5 | 6 | 7)`. Then it goes to the World screen
as the base card does.

### 2.2 Kept on the device: a separate record

Web `localStorage["wf-geo-adv:v1"]`, iPhone `UserDefaults` key `"geo.adv.v1"` (a JSON string):

```
{ "v": 1, "chosen": 5 | 6 | 7, "band": 4 | 5 | 6 | 7 }
```

- **Active** only when both: the record exists with `chosen`, and the base pick's kind is `"older"` (web
  `getPick()?.kind === "older"`; iPhone `store.pick == .older`). If the child later picks an age or grade on
  the card, the base pick changes and the advanced layer goes quiet by itself; `advChosen()` then clears the
  record on next read. No other hook is needed for that.
- `band` 4 means "advanced chosen but shown at base level" (reached with "Easier words" from b5). Base
  "Easier words / More detail" keep working on the base band 1..4 as before; the advanced panel has its own
  band chips (2.3).
- The base "Start again" clears `wf-geo:v1`; advanced.js also listens to `onChange` and clears its record when
  the base pick becomes null. The privacy line already says "the age or grade chosen"; that covers it.
- Nothing else is stored. No answers, no progress, no counts. Problem steps opened are not remembered.

### 2.3 On the country page

When active and the band is 5 to 7, the country page shows, after the ten base parts, a heading "Going
further" and a strip of band chips "14 to 18 · University · Graduate" (pressed state on the current one;
`advSetBand`). Then the advanced sections as collapsible cards (closed by default, one open at a time on a
narrow screen), then the tools. When the country has no advanced file and the template's iso2 does not
match, the heading says "Going further for <country> is coming." and nothing else.

Base parts are still shown with base band 4. The advanced layer never changes base text.

---

## 3. Sections and items

### 3.1 Sections, in order

| Key | Title | Content |
|---|---|---|
| `tectonics` | Tectonics and landforms | plate setting, landforms, volcanoes, the closure debate |
| `climate` | Climate and water | climate dynamics (ITCZ, trade winds, ENSO), hydrology, the canal's water |
| `biogeo` | Life and conservation science | biogeography (interchanges, endemism), protected areas, forest plots |
| `population` | People, settlement and cities | census, density, urban systems, migration |
| `economy` | Economy, trade and political economy | sectors, trade routes, finance, resources and disputes |
| `political` | Borders, sovereignty and Indigenous territories | boundaries, enclaves, Indigenous territorial governance |
| `envhistory` | Environmental history and how it has been written | change over time and the historiography |
| `methods` | Methods: maps, images and data | projections, remote sensing, data sources, GIS exercises with the in-app tools |
| `glossary` | Words | terms with band text |
| `open` | Questions researchers still ask | open questions with b5 to b7 phrasings |
| `seminar` | Talk about it | discussion prompts |
| `problems` | Work it out | problem sets with worked steps and answers (no score) |

The first eight live under `sections.<key>.items`; the last four are top-level arrays (4.1).

### 3.2 Item display

- Item card: band text, then (b6, b7) "Read more in" with refs as `Author (year): what`. No titles are quoted
  at length; `what` is our own few-word description. No links (sources are named, not linked).
- `disputed: true` adds a visible tag "Scientists disagree" and the card's first line says what about.
- `check: true` adds a quiet line "Still being checked." (same idea as base `months.check`).
- `src` is kept in `data-src` / accessibility hint, as in the base.
- Problems: question; button "Show the first step" reveals steps one by one (b5) or all at once (b6); "Show
  the answer" at any time. There is no input box to be marked, no right or wrong, no count.
- Seminar prompts: the prompt and a "Think about" line; nothing typed is stored or sent.

---

## 4. Data

### 4.1 Files

| Web | iPhone copy | Status |
|---|---|---|
| `web/data/geo/country-advanced-template.json` | `WeatherFrog/Animals/geo-country-advanced-template.json` | written (byte-identical) |
| `web/data/geo/countries/<iso2>.advanced.json` | `WeatherFrog/Animals/geo-<iso2>-advanced.json` | content authors; `pa` first |

Fallback: while `countries/pa.advanced.json` is missing, `loadAdvanced("pa")` / `GeoAdvancedLibrary.country("pa")`
use the template (its `iso2` is `pa`, `template: true`). Readers ignore `_` keys and unknown keys and never
crash on a missing key.

### 4.2 Shape (the template is the reference)

`A` = `{ b5, b6?, b7? }`. `Ref` = `{ who, year, what }`.

```
{
  "format": 1, "template": true?, "iso2": "pa", "name": "Panama", "year": 2026, "src": "...", "check": ["..."],
  "sections": {
    "<key>": { "title": "...", "items": [ Item ] }        // keys of 3.1 rows 1-8
  },
  "glossary": [ { id, term, text: A, src, refs?, check? } ],
  "open":     [ { id, text: A, src, refs?, check? } ],
  "seminar":  [ { id, text: A, src } ],
  "problems": [ { id, q: A, steps: [A], answer: A, src, uses?: ["places:<id>" | "parts.climate.months" | "tools.waterBudget"], check? } ],
  "tools": {
    "layers": { "b5": [layer], "b6": [layer], "b7": [layer] },   // base layer names: regions places lines areas seas neighbours grid habitats
    "measure": { "units": "auto" },
    "climateCompare": { "stations": [ { id, name, from: "base" } | { id, name, lat, lon, tempC: [12]|null, rainMm: [12]|null, src, check? } ] },
    "choropleth": { "datasets": [ { id, title, kind: "category"|"count"|"rate", from?: "map.regions.kind", unit?, values?: { "<region id>": number }, derive?: ["<num id>", "<den id>"], src, check? } ] },
    "waterBudget": { title, defaults: { "<param>": { v, min, max, is: "fact"|"assumption", src, check? } } }
  }
}
Item = { id, text: A, src, minBand?: 5..7, refs?: [Ref], disputed?: true, check?: true }
```

Region ids in `choropleth.values` are the base country file's `map.regions[].id`. The template leaves
per-province figures empty on purpose (not checked yet); the tool says "Figures for this map are still to
come." for an empty dataset.

### 4.3 What the Panama template holds

17 section items (tectonics 3, climate 2, biogeo 2, population 1, economy 2, political 2, envhistory 2,
methods 3), 6 glossary terms, 3 open questions, 2 seminar prompts, 4 problems with worked answers, and tool
data. Items about fast-changing matters (Cobre Panamá, Darién crossings) carry `check: true` and say they may
be out of date. The closure date of the isthmus is marked `disputed`.

---

## 5. Tools (all arithmetic on the device; nothing is sent)

All tools are reached from the "Going further" area under a heading "Tools". Each has a "Back" button, needs no
network, and is usable by keyboard / VoiceOver with a table or list equal to its picture.

### 5.1 Layer switches
Uses the base map engine (`ctx.use("map")` → `createMap`, `setLayers`). Starts with `tools.layers.b<band>`;
one toggle chip per base layer name. No map module: the tool is not offered.

### 5.2 Measure distance and area
On the same map: mode chips "Distance" / "Area". Taps add points (also: choose places from a list, for keyboard
users). Distance: sum of `haversineKm` along the points, with each leg's bearing (b6+). Area: spherical polygon
area (`polyAreaKm2`) and perimeter. b6+ also shows the area computed on the flat projected map
(`projectedAreaKm2`) and the percent difference; b7 shows the projection's east-west scale factor at the last
point (`scaleFactorEW`). Units follow the app (km / miles; km2 / square miles). "Clear" and "Undo last point".

### 5.3 Climate graph comparison
Two station pickers from `tools.climateCompare.stations` (a station with `from: "base"` reads the base
`parts.climate.months`). Twelve paired bars for rain, two temperature lines, axes labelled; a table of the same.
Read-outs (b6+): annual total, wettest and driest month, `seasonalityIndex` with its class label from
`seasonalityClass`. A station with null figures is listed with "figures still to come" and cannot be picked.
`check: true` on either station shows "These numbers are still being checked."

### 5.4 Choropleth of provinces
Dataset chips from `tools.choropleth.datasets`. Because base regions have no polygons yet (base 3.1), each
region is drawn as a soft circle at its `labelAt` (shaded by class), never as an invented border; when `poly`
exists, the polygon is shaded. Categorical datasets use pattern plus colour (colour is never the only signal).
Numeric: 5 classes; b6+ choose "Equal steps" or "Same number in each" (`classBreaks(values, 5, "equal" |
"quantile")`). A `derive` dataset is computed (`deriveRate`). Legend with ranges; a table of region, value,
class. A note under every numeric map: "Shading totals for areas of different size can mislead; use rates."
b7: a MAUP line (from `sections.methods`).

### 5.5 Canal water-budget calculator (Panama; any country whose file has `tools.waterBudget`)
Sliders for each `defaults` parameter (b5 sees only `basinRainMm`, `transitsPerDay`, `lakeKm2`). Each slider
shows whether its starting value is a **fact** (with source) or an **assumption** (yours to change). Output
per year in cubic kilometres and, beside it, the lake-level change it would mean in centimetres per day
(`waterBudget(params)`). The tool's first line: "A simplified teaching model, not the canal's real accounts."
b7 lists what the model leaves out (upstream reservoir storage, groundwater, seasonal timing, spills, hydropower).
"Reset to start values" always present. No goal, no win state.

---

## 6. Web code

### 6.1 Files (all new)

```
web/js/geo/advmath.js        pure arithmetic, no DOM, importable by node
web/js/geo/advanced.js       store, loader, panel, sections, tools (reaches map.js only through ctx.use)
web/css/geo-advanced.css     prefix .ga-
web/tests/test_geo_advanced.py
```
advanced.js may import statically from W1's library files (`store.js`, `loader.js`, `geomath.js`, `ui.js`,
`registry.js`) and from `advmath.js`. It injects its own stylesheet once (`<link rel="stylesheet"
href="css/geo-advanced.css" data-ga>`), so `index.html` is not edited. It must not throw at load.

### 6.2 `advmath.js` (exact names)

```js
export const ADV_BANDS = [5, 6, 7];
export function advText(text, band)            // A | string -> string; band 5..7; nearest lower, then b5; "" if none
export function advShows(item, band)           // (item.minBand||5) <= band <= (item.maxBand||7)
export function polyAreaKm2(points)            // [[lon,lat],...] ring -> km2 on the sphere (R 6371): |sum (l2-l1)(2+sin p1+sin p2)| * R^2 / 2, radians
export function perimeterKm(points, closed = true)
export function pathKm(points)                 // sum of haversine legs (uses geomath.haversineKm)
export function projectedAreaKm2(points, proj) // shoelace on geomath.makeProjection(proj).to(), degrees^2 x (pi R / 180)^2
export function scaleFactorEW(lat, proj)       // cos(lat) / proj.k  (east-west scale of the app's projection at lat)
export function annualTotal(months)            // 12 numbers -> sum (null if not 12 finite)
export function wettestDriest(months)          // -> { wet: 1..12, dry: 1..12 }
export function seasonalityIndex(rainMm)       // Walsh-Lawler: sum |x - R/12| / R ; null if R <= 0
export function seasonalityClass(si)           // -> "very equable" | "equable but with a definite wetter season" | "rather seasonal with a short drier season" | "seasonal" | "markedly seasonal with a long drier season" | "most rain in 3 months or less" | "extreme, almost all rain in 1-2 months"; breaks 0.20 0.40 0.60 0.80 1.00 1.20
export function classBreaks(values, n = 5, method = "equal") // finite numbers -> n+1 ascending edges ("equal" | "quantile")
export function classOf(value, breaks)         // -> 0..n-1, or -1 for missing
export function deriveRate(num, den)           // {id: n}, {id: d} -> {id: n/d} for ids with both finite and d > 0
export function waterBudget(p)                 // -> { inflowKm3, evapKm3, locksKm3, townKm3, balanceKm3, lakeCmPerDay }
export function toImperialArea(km2)            // -> square miles
```

`waterBudget` (all per year; `p` uses the keys of `tools.waterBudget.defaults`, plain numbers):
- inflow = basinKm2 × 1e6 × basinRainMm / 1000 × runoffFrac (m3)
- evap = lakeKm2 × 1e6 × evapMm / 1000
- per transit: Panamax `m3PerPanamax`; Neopanamax `m3PerPanamax × neoVolumeRatio × (1 − neoSaving)`
- locks = transitsPerDay × 365 × ((1 − neoShare) × Panamax + neoShare × Neopanamax)
- town = townM3PerDay × 365
- balance = inflow − evap − locks − town; all ÷ 1e9 for km3
- lakeCmPerDay = balance / 365 / (lakeKm2 × 1e6) × 100 (negative = falling)

### 6.3 `advanced.js` (exact names)

```js
export const ADV_KEY = "wf-geo-adv:v1";
export const ADV_SECTIONS = ["tectonics", "climate", "biogeo", "population", "economy", "political", "envhistory", "methods"];
export const ADV_LISTS = ["glossary", "open", "seminar", "problems"];
export const ADV_TOOLS = ["layers", "measure", "climate", "choropleth", "water"];
export const ADV_CHOICES = [ { band: 5, label: "14 to 18" }, { band: 6, label: "University" }, { band: 7, label: "Graduate" } ];

// store
export function advChoose(band)        // 5..7: saves { v:1, chosen: band, band }; -> band
export function advChosen()            // -> 5..7 | null (null and clears the record when base pick kind is not "older")
export function advBand()              // -> 4..7 | null  (null: not active)
export function advSetBand(band)       // 4..7 clamped; only when advChosen(); -> band | null
export function advReset()
export function _advForget()           // tests

// data
export function loadAdvanced(iso2)     // -> Promise<doc | null>; countries/<iso2>.advanced.json, else country-advanced-template.json when iso2 matches
export function validAdvanced(doc, iso2) // format 1, iso2 matches, sections object

// hooks used by base files (section 8)
export function ageCardExtras(cardEl, after)   // appends the three buttons; each: setPick older, advChoose, then after()
export function mountAdvanced(el, ctx)         // -> unmount; draws "Going further" when advBand() >= 5, else nothing

// pieces (exported for tests)
export function sectionCard(ctx, key, section, band)
export function itemCard(item, band)
export function problemCard(p, band)
export function openTool(id, el, ctx, doc, band) // -> close function; id in ADV_TOOLS; "water" only when doc.tools.waterBudget
```
`window.__wfGeoAdv()` (tests) returns `{ active, band, chosen, iso2, sections: [keys shown], tools: [ids offered] }`.

### 6.4 CSS
`web/css/geo-advanced.css`, prefix `.ga-`: `.ga-root`, `.ga-chips`, `.ga-card`, `.ga-item`, `.ga-refs`,
`.ga-tag-disputed`, `.ga-check`, `.ga-problem`, `.ga-step`, `.ga-tool`, `.ga-slider`, `.ga-fact`, `.ga-assume`,
`.ga-legend`, `.ga-table`. Touch targets 44 px; respects `prefers-reduced-motion`; leaves room at the bottom
for the app's bottom navigation (`padding-bottom: calc(env(safe-area-inset-bottom) + 88px)` on `.ga-root`)
so nothing sits under it on tall iPhones.

---

## 7. iPhone code

### 7.1 Files (all new)

```
WeatherFrog/Geography/GeoAdvanced.swift          store, models, library, math, views
WeatherFrogTests/GeoAdvancedTests.swift
```
One Swift file keeps the surface small; types are prefixed `GeoAdv…` (no base builder uses that prefix).

### 7.2 Names

```swift
enum GeoAdvBand: Int, CaseIterable, Codable, Comparable { case b5 = 5, b6, b7; var label: String }   // "14 to 18", "University", "Graduate"
@MainActor final class GeoAdvStore: ObservableObject {
    static let key = "geo.adv.v1"
    init(defaults: UserDefaults = .standard)
    @Published private(set) var chosen: GeoAdvBand?
    @Published private(set) var band: Int?               // 4...7
    func choose(_ band: GeoAdvBand)
    func setBand(_ band: Int)
    func isActive(pick: GeoPick?) -> Bool                // pick == .older && chosen != nil; clears when pick is another case
    func reset()
}
struct GeoAdvText: Decodable, Equatable { var b5: String; var b6: String?; var b7: String?; func text(_ band: Int) -> String }  // also decodes from a bare string
struct GeoAdvRef: Decodable, Equatable { var who: String; var year: Int?; var what: String? }
struct GeoAdvItem: Decodable, Equatable, Identifiable { id; text: GeoAdvText; src: String?; minBand: Int?; refs: [GeoAdvRef]; disputed: Bool; check: Bool }
struct GeoAdvSection: Decodable, Equatable { title: String?; items: [GeoAdvItem] }
struct GeoAdvGloss: Decodable, Equatable, Identifiable { id; term: String; text: GeoAdvText; src: String?; refs: [GeoAdvRef]; check: Bool }
struct GeoAdvProblem: Decodable, Equatable, Identifiable { id; q: GeoAdvText; steps: [GeoAdvText]; answer: GeoAdvText; src: String?; uses: [String]; check: Bool }
struct GeoAdvStation: Decodable, Equatable, Identifiable { id, name: String; from: String?; lat, lon: Double?; tempC, rainMm: [Double]?; src: String?; check: Bool }
struct GeoAdvDataset: Decodable, Equatable, Identifiable { id, title, kind: String; from, unit: String?; values: [String: Double]; derive: [String]?; src: String?; check: Bool }
struct GeoAdvParam: Decodable, Equatable { v, min, max: Double; is_: String (key "is"); src: String?; check: Bool }
struct GeoAdvTools: Decodable, Equatable { layers: [String: [String]]; stations: [GeoAdvStation]; datasets: [GeoAdvDataset]; water: [String: GeoAdvParam]? }
    // decodes from tools.layers, tools.climateCompare.stations, tools.choropleth.datasets, tools.waterBudget.defaults
struct GeoAdvCountry: Decodable, Equatable { format: Int; template: Bool; iso2, name: String; check: [String]; sections: [String: GeoAdvSection];
    glossary: [GeoAdvGloss]; open: [GeoAdvItem]; seminar: [GeoAdvItem]; problems: [GeoAdvProblem]; tools: GeoAdvTools? }
enum GeoAdvLibrary {
    static let sectionOrder: [String]                    // = ADV_SECTIONS
    static func country(_ iso2: String) -> GeoAdvCountry?  // geo-<iso2>-advanced.json, else geo-country-advanced-template.json when iso2 matches; cached
    static func decode(_ data: Data) -> GeoAdvCountry?
}
enum GeoAdvMath {   // mirrors advmath.js, same formulas and names
    static func polyAreaKm2(_ ring: [GeoLonLat]) -> Double
    static func perimeterKm(_ pts: [GeoLonLat], closed: Bool = true) -> Double
    static func pathKm(_ pts: [GeoLonLat]) -> Double
    static func projectedAreaKm2(_ ring: [GeoLonLat], _ proj: GeoProjection) -> Double
    static func scaleFactorEW(lat: Double, _ proj: GeoProjection) -> Double
    static func annualTotal(_ m: [Double]) -> Double?
    static func wettestDriest(_ m: [Double]) -> (wet: Int, dry: Int)?
    static func seasonalityIndex(_ rain: [Double]) -> Double?
    static func seasonalityClass(_ si: Double) -> String
    static func classBreaks(_ v: [Double], n: Int = 5, quantile: Bool = false) -> [Double]
    static func classOf(_ v: Double?, _ breaks: [Double]) -> Int
    static func deriveRate(_ num: [String: Double], _ den: [String: Double]) -> [String: Double]
    struct Budget: Equatable { var inflowKm3, evapKm3, locksKm3, townKm3, balanceKm3, lakeCmPerDay: Double }
    static func waterBudget(_ p: [String: Double]) -> Budget
}
struct GeoAdvancedAgeChoices: View { init(onChosen: @escaping () -> Void) }   // the three buttons; calls store.choose(.older) then advStore.choose
struct GeoAdvancedSections: View { init(country: GeoCountry) }               // "Going further"; EmptyView when not active
struct GeoAdvItemCard: View { init(item: GeoAdvItem, band: Int) }
struct GeoAdvProblemCard: View { init(problem: GeoAdvProblem, band: Int) }
struct GeoAdvLayerTool: View { init(country: GeoCountry, band: Int) }         // uses W6 GeoMapView(layers:)
struct GeoAdvMeasureTool: View { init(country: GeoCountry, band: Int) }       // GeoMapView(markers:paths:onTap:)
struct GeoAdvClimateCompareTool: View { init(country: GeoCountry, adv: GeoAdvCountry, band: Int) }
struct GeoAdvChoroplethTool: View { init(country: GeoCountry, adv: GeoAdvCountry, band: Int) }
struct GeoAdvWaterBudgetTool: View { init(adv: GeoAdvCountry, band: Int) }
```
`GeoAdvStore` is created once in `GeoAdvancedAgeChoices` / `GeoAdvancedSections` as `@StateObject` reading the
same `UserDefaults` key (two instances agree because both read on init and on `UserDefaults.didChangeNotification`);
they read the base `GeoStore` from `@EnvironmentObject` for the pick. Charts drawn with `Canvas` / `Path`; no
Swift Charts requirement. Every chart has an accessibility list of its values.

---

## 8. The smallest hooks into base files

Apply each only after the base file exists; re-read the lines first; one small Edit each. If a file is missing,
leave the hook for the integrator (section 11).

| Base file (owner) | Edit |
|---|---|
| `web/js/geo/registry.js` (W1) | add `advanced: "./advanced.js"` to `LIBS` |
| `web/js/geo/hub.js` (W1) | in the age card, after the "Older" button is appended: `ctx.use("advanced").then(a => a && a.ageCardExtras(card, () => go({ screen: "world" })));` (use the card element and route call that file already has) |
| `web/js/geo/country.js` (W3) | at the end of `mountCountry`, after the parts: `ctx.use("advanced").then(a => { if (a) stopAdv = a.mountAdvanced(advEl, ctx); });` with `advEl` a new empty `<div>` appended last, and `stopAdv?.()` in its unmount |
| `web/sw.js` | none now (advanced files are cached on first use; base 7.4 adds them later) |
| `web/tests/run_all.py` | none: the base `test_geo_*.py` loop picks up `test_geo_advanced.py` |
| `WeatherFrog/Geography/GeographyAnimalsView.swift` (W5) | in `GeoAgeCard`, directly under the "Older" button: `GeoAdvancedAgeChoices { /* the same action the Older button runs after choosing */ }` |
| `WeatherFrog/Geography/GeoCountryView.swift` (W7) | last child of the parts stack: `GeoAdvancedSections(country: country)` |

No other base file is touched. `index.html`, `app.js`, `project.yml`, plists: no change.

---

## 9. Tests

`web/tests/test_geo_advanced.py` (`from harness import test, ROOT`, like the base tests):
- data: the template and its app copy are byte-identical; `validAdvanced` holds; every item, glossary term,
  open question, seminar prompt and problem has `text`/`q` with `b5` and a `src`; every `refs` entry has `who`
  and `year`; section keys are exactly `ADV_SECTIONS`; every `uses` "places:<id>" exists in the base country
  file (or base template); every `choropleth.values` key is a base region id; every water default has
  `min <= v <= max` and `is` in {fact, assumption}; no string contains "http" (no links).
- arithmetic (node on `advmath.js`): `polyAreaKm2` of a 1-degree square at the Equator ≈ 12,364 km2 (±0.5%);
  `seasonalityIndex` of twelve equal months = 0; of the base Panama City months ≈ 0.598; `classBreaks` quantile
  gives n+1 edges; `waterBudget` with transits 0, town 0, evap 0 gives `locksKm3` 0 and positive balance;
  `scaleFactorEW(9.7, {k: cos 8.4°})` ≈ 0.9964.
- behaviour (browser, written not run): no advanced UI for any age 5-14, any grade, or plain "Older"; the three
  buttons appear on the age card; "University" makes `__wfGeoAdv().band` 6; choosing age 9 later makes
  `active` false; no request is made for `*.advanced.json` unless active; no text anywhere in the panel matches
  `/score|streak|points|correct|wrong|\d+\s*\/\s*\d+/i`.

`WeatherFrogTests/GeoAdvancedTests.swift`: decode the bundled template; `GeoAdvText` nearest-lower rule; store
active only with `.older`; the same arithmetic cases as the web; each test its own `UserDefaults` suite.

---

## 10. Work orders

- **A1 web** (`advmath.js`, `advanced.js`, `geo-advanced.css`, `test_geo_advanced.py`): sections 2, 3, 5, 6;
  hooks in registry.js, hub.js, country.js (section 8) once those files exist.
- **A2 iPhone** (`GeoAdvanced.swift`, `GeoAdvancedTests.swift`): sections 2, 3, 5, 7; hooks in
  `GeographyAnimalsView.swift`, `GeoCountryView.swift`. Open the real definitions of `GeoStore`, `GeoPick`,
  `GeoCountry`, `GeoLonLat`, `GeoProjection`, `GeoMath`, `GeoMapView` first; copy names exactly.
- **A3 content** (`countries/pa.advanced.json` + `geo-pa-advanced.json`): start from the template; fill the
  `check` list (province figures from the INEC 2023 census, station normals, canal figures from the ACP) and
  write more items per section. Keep author-year refs; never quote.

---

## 11. Open points

1. None of the base code files existed when this was written; hook lines in section 8 name the base spec's
   interfaces and must be matched to the real code.
2. Curriculum summaries in 1.2 are from memory of the published AP, IB and A level documents; not checked
   against the current texts in this pass.
3. Template figures with `check: true` (canal basin area and rainfall, Gatun Lake area, Barú's last eruption,
   Panamá Oeste's founding law, Darién and Cobre Panamá matters) are from memory; refs' titles and years are
   from memory too.
4. The water budget is a teaching model with labelled assumptions; it is not the canal authority's accounts.
5. If the Language Animals `learner` value (language-advanced-spec 2) is adopted for the device, geo b5/b6/b7 map
   to s2/ug/gr; this spec keeps a separate record so neither sub-app depends on the other.
