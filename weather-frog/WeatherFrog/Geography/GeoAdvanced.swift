import SwiftUI
import Combine

// Geography Animals: the advanced layer for older learners (docs/geography-advanced-spec.md, work order A2).
// Bands b5 (about 14 to 18), b6 (university) and b7 (graduate). Reached only from the three buttons under
// "Older" on the age card; a child who picks an age, a grade or plain "Older" never sees any of it, and no
// advanced file is read for them.
//
// Kept on the device: UserDefaults "geo.adv.v1", a JSON string {"v":1,"chosen":5|6|7,"band":4..7}. Nothing else
// is stored: no answers, no progress, no counts. All arithmetic happens here; nothing is sent anywhere.
// Every reader is lenient: a missing section, list, value or whole file is treated as empty and never crashes.

// MARK: - Bands

enum GeoAdvBand: Int, CaseIterable, Codable, Comparable {
    case b5 = 5, b6, b7

    static func < (lhs: GeoAdvBand, rhs: GeoAdvBand) -> Bool { lhs.rawValue < rhs.rawValue }

    /// What the age-card button and the band chip say.
    var label: String {
        switch self {
        case .b5: return "14 to 18"
        case .b6: return "University"
        case .b7: return "Graduate"
        }
    }

    /// What VoiceOver says.
    var spoken: String {
        switch self {
        case .b5: return "Ages 14 to 18"
        case .b6: return "University"
        case .b7: return "Graduate study"
        }
    }
}

// MARK: - Store (spec 2.2)

@MainActor
final class GeoAdvStore: ObservableObject {
    static let key = "geo.adv.v1"

    @Published private(set) var chosen: GeoAdvBand?
    /// 4...7. 4 means "advanced chosen but shown at base level".
    @Published private(set) var band: Int?

    private let defaults: UserDefaults
    private var watcher: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let record = GeoAdvStore.read(defaults.string(forKey: GeoAdvStore.key))
        chosen = record.chosen
        band = record.band
        // Two stores (age card and country page) agree: each re-reads when the defaults change.
        watcher = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
    }

    func choose(_ band: GeoAdvBand) {
        chosen = band
        self.band = band.rawValue
        save()
    }

    /// Changes the band shown (4 to 7), only once an advanced band has been chosen.
    func setBand(_ band: Int) {
        guard chosen != nil else { return }
        let next = min(max(band, 4), 7)
        guard next != self.band else { return }
        self.band = next
        save()
    }

    /// Active only when the base pick is "Older" and an advanced band was chosen. Any other pick (an age, a grade,
    /// or none after "Start again") clears the record, so the layer goes quiet by itself.
    func isActive(pick: GeoPick?) -> Bool {
        if pick == .older { return chosen != nil }
        if chosen != nil || band != nil || defaults.object(forKey: GeoAdvStore.key) != nil { reset() }
        return false
    }

    /// The same answer as `isActive` without clearing anything (safe inside a view's body).
    func wouldBeActive(pick: GeoPick?) -> Bool {
        pick == .older && chosen != nil
    }

    func reset() {
        chosen = nil
        band = nil
        defaults.removeObject(forKey: GeoAdvStore.key)
    }

    private func reload() {
        let record = GeoAdvStore.read(defaults.string(forKey: GeoAdvStore.key))
        if record.chosen != chosen { chosen = record.chosen }
        if record.band != band { band = record.band }
    }

    private func save() {
        guard let chosen else { return }
        let record: [String: Int] = ["v": 1, "chosen": chosen.rawValue, "band": band ?? chosen.rawValue]
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        defaults.set(text, forKey: GeoAdvStore.key)
    }

    /// Reads a saved record; a missing or damaged one is empty. `band` falls back to `chosen`.
    nonisolated static func read(_ text: String?) -> (chosen: GeoAdvBand?, band: Int?) {
        guard let text, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (nil, nil) }
        func int(_ name: String) -> Int? {
            if let n = object[name] as? Int { return n }
            if let d = object[name] as? Double, d.isFinite { return Int(d.rounded()) }
            return nil
        }
        guard let chosen = int("chosen").flatMap(GeoAdvBand.init(rawValue:)) else { return (nil, nil) }
        var band = int("band") ?? chosen.rawValue
        if !(4...7).contains(band) { band = chosen.rawValue }
        return (chosen, band)
    }
}

// MARK: - Models (spec 4.2)

/// Text for the three advanced bands. A band with no text uses the nearest lower one. Also decodes from a bare string.
struct GeoAdvText: Decodable, Equatable {
    var b5: String
    var b6: String?
    var b7: String?

    init(b5: String, b6: String? = nil, b7: String? = nil) {
        self.b5 = b5; self.b6 = b6; self.b7 = b7
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            self.init(b5: text)
            return
        }
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(b5: c.geoString("b5") ?? "", b6: c.geoString("b6"), b7: c.geoString("b7"))
    }

    /// The band's own text, else the nearest lower band's; band 4 (and below) reads b5; "" when there is none.
    func text(_ band: Int) -> String {
        let all = [b5, b6 ?? "", b7 ?? ""]
        var index = min(max(band - 5, 0), 2)
        while index >= 0 {
            let value = all[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
            index -= 1
        }
        return ""
    }

    var isEmpty: Bool { text(7).isEmpty }
}

/// A work named by author and year (never quoted, never linked).
struct GeoAdvRef: Decodable, Equatable {
    var who: String
    var year: Int?
    var what: String?

    init(who: String, year: Int? = nil, what: String? = nil) {
        self.who = who; self.year = year; self.what = what
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        guard let who = c.geoString("who")?.trimmingCharacters(in: .whitespacesAndNewlines), !who.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no author"))
        }
        self.init(who: who, year: c.geoInt("year"), what: c.geoString("what"))
    }

    /// "Coates and Obando (1996): geologic evolution of the isthmus".
    var line: String {
        var out = who
        if let year { out += " (\(year))" }
        if let what, !what.isEmpty { out += ": " + what }
        return out
    }
}

struct GeoAdvItem: Decodable, Equatable, Identifiable {
    var id: String
    var text: GeoAdvText
    var src: String?
    var minBand: Int?
    /// Extra (spec 6.2 `advShows`): the last band that shows the item.
    var maxBand: Int?
    var refs: [GeoAdvRef]
    var disputed: Bool
    var check: Bool

    init(id: String, text: GeoAdvText, src: String? = nil, minBand: Int? = nil, maxBand: Int? = nil,
         refs: [GeoAdvRef] = [], disputed: Bool = false, check: Bool = false) {
        self.id = id; self.text = text; self.src = src; self.minBand = minBand; self.maxBand = maxBand
        self.refs = refs; self.disputed = disputed; self.check = check
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let text: GeoAdvText? = c.geoValue("text")
        guard let text, !text.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no text"))
        }
        self.init(id: c.geoString("id") ?? "", text: text, src: c.geoString("src"),
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"), refs: c.geoList("refs"),
                  disputed: c.geoBool("disputed") ?? false, check: c.geoBool("check") ?? false)
    }

    /// (minBand or 5) <= band <= (maxBand or 7).
    func shows(_ band: Int) -> Bool {
        (minBand ?? 5) <= band && band <= (maxBand ?? 7)
    }
}

struct GeoAdvSection: Decodable, Equatable {
    var title: String?
    var items: [GeoAdvItem]

    init(title: String? = nil, items: [GeoAdvItem] = []) {
        self.title = title; self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(title: c.geoString("title"), items: c.geoList("items"))
    }
}

struct GeoAdvGloss: Decodable, Equatable, Identifiable {
    var id: String
    var term: String
    var text: GeoAdvText
    var src: String?
    var refs: [GeoAdvRef]
    var check: Bool

    init(id: String, term: String, text: GeoAdvText, src: String? = nil, refs: [GeoAdvRef] = [], check: Bool = false) {
        self.id = id; self.term = term; self.text = text; self.src = src; self.refs = refs; self.check = check
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let text: GeoAdvText? = c.geoValue("text")
        guard let term = c.geoString("term"), !term.isEmpty, let text, !text.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no term"))
        }
        self.init(id: c.geoString("id") ?? term, term: term, text: text, src: c.geoString("src"),
                  refs: c.geoList("refs"), check: c.geoBool("check") ?? false)
    }
}

struct GeoAdvProblem: Decodable, Equatable, Identifiable {
    var id: String
    var q: GeoAdvText
    var steps: [GeoAdvText]
    var answer: GeoAdvText
    var src: String?
    var uses: [String]
    var check: Bool

    init(id: String, q: GeoAdvText, steps: [GeoAdvText] = [], answer: GeoAdvText, src: String? = nil,
         uses: [String] = [], check: Bool = false) {
        self.id = id; self.q = q; self.steps = steps; self.answer = answer; self.src = src; self.uses = uses; self.check = check
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let q: GeoAdvText? = c.geoValue("q")
        guard let q, !q.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no question"))
        }
        let steps: [GeoAdvText] = c.geoList("steps")
        self.init(id: c.geoString("id") ?? "", q: q, steps: steps.filter { !$0.isEmpty },
                  answer: c.geoValue("answer") ?? GeoAdvText(b5: ""), src: c.geoString("src"),
                  uses: c.geoStrings("uses"), check: c.geoBool("check") ?? false)
    }
}

struct GeoAdvStation: Decodable, Equatable, Identifiable {
    var id: String
    var name: String
    var from: String?
    var lat: Double?
    var lon: Double?
    /// Twelve numbers, January first; nil when not filled yet (or not twelve long).
    var tempC: [Double]?
    var rainMm: [Double]?
    var src: String?
    var check: Bool

    init(id: String, name: String, from: String? = nil, lat: Double? = nil, lon: Double? = nil,
         tempC: [Double]? = nil, rainMm: [Double]? = nil, src: String? = nil, check: Bool = false) {
        self.id = id; self.name = name; self.from = from; self.lat = lat; self.lon = lon
        self.tempC = tempC; self.rainMm = rainMm; self.src = src; self.check = check
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        guard let id = c.geoString("id"), !id.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no id"))
        }
        func twelve(_ name: String) -> [Double]? {
            let list: [Double] = c.geoList(name)
            return list.count == 12 && list.allSatisfy(\.isFinite) ? list : nil
        }
        self.init(id: id, name: c.geoString("name") ?? id, from: c.geoString("from"), lat: c.geoDouble("lat"),
                  lon: c.geoDouble("lon"), tempC: twelve("tempC"), rainMm: twelve("rainMm"), src: c.geoString("src"),
                  check: c.geoBool("check") ?? false)
    }

    /// The station's twelve months: its own figures, or the base country file's climate months when `from` is "base".
    /// nil when either list is missing ("figures still to come").
    func months(in country: GeoCountry?) -> (tempC: [Double], rainMm: [Double], check: Bool)? {
        if from == "base" {
            guard let months = country?.parts.climate?.months, months.tempC.count == 12, months.rainMm.count == 12 else { return nil }
            return (months.tempC, months.rainMm, months.check || check)
        }
        guard let tempC, let rainMm else { return nil }
        return (tempC, rainMm, check)
    }
}

struct GeoAdvDataset: Decodable, Equatable, Identifiable {
    var id: String
    var title: String
    var kind: String
    var from: String?
    var unit: String?
    var values: [String: Double]
    var derive: [String]?
    var src: String?
    var check: Bool

    init(id: String, title: String, kind: String, from: String? = nil, unit: String? = nil, values: [String: Double] = [:],
         derive: [String]? = nil, src: String? = nil, check: Bool = false) {
        self.id = id; self.title = title; self.kind = kind; self.from = from; self.unit = unit; self.values = values
        self.derive = derive; self.src = src; self.check = check
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        guard let id = c.geoString("id"), !id.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no id"))
        }
        var values: [String: Double] = [:]
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("values")) {
            for key in box.allKeys where !key.stringValue.hasPrefix("_") {
                if let v = box.geoDouble(key.stringValue) { values[key.stringValue] = v }
            }
        }
        let derive = c.geoStrings("derive")
        self.init(id: id, title: c.geoString("title") ?? id, kind: c.geoString("kind") ?? "count",
                  from: c.geoString("from"), unit: c.geoString("unit"), values: values,
                  derive: derive.count == 2 ? derive : nil, src: c.geoString("src"), check: c.geoBool("check") ?? false)
    }

    var isCategory: Bool { kind == "category" }
}

struct GeoAdvParam: Decodable, Equatable {
    var v: Double
    var min: Double
    var max: Double
    /// "fact" or "assumption" (JSON key "is").
    var is_: String
    var src: String?
    var check: Bool

    init(v: Double, min: Double, max: Double, is_: String, src: String? = nil, check: Bool = false) {
        self.v = v; self.min = min; self.max = max; self.is_ = is_; self.src = src; self.check = check
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        guard let v = c.geoDouble("v") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no value"))
        }
        let lo = c.geoDouble("min") ?? Swift.min(v, 0), hi = c.geoDouble("max") ?? Swift.max(v, 1)
        self.init(v: v, min: Swift.min(lo, hi), max: Swift.max(lo, hi), is_: c.geoString("is") ?? "assumption",
                  src: c.geoString("src"), check: c.geoBool("check") ?? false)
    }

    var isFact: Bool { is_ == "fact" }
}

/// Decodes from tools.layers, tools.climateCompare.stations, tools.choropleth.datasets and tools.waterBudget.
struct GeoAdvTools: Decodable, Equatable {
    var layers: [String: [String]]
    var stations: [GeoAdvStation]
    var datasets: [GeoAdvDataset]
    var water: [String: GeoAdvParam]?
    /// Extra: tools.waterBudget.title.
    var waterTitle: String?

    init(layers: [String: [String]] = [:], stations: [GeoAdvStation] = [], datasets: [GeoAdvDataset] = [],
         water: [String: GeoAdvParam]? = nil, waterTitle: String? = nil) {
        self.layers = layers; self.stations = stations; self.datasets = datasets; self.water = water; self.waterTitle = waterTitle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        var layers: [String: [String]] = [:]
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("layers")) {
            for key in box.allKeys where !key.stringValue.hasPrefix("_") {
                layers[key.stringValue] = box.geoStrings(key.stringValue)
            }
        }
        var stations: [GeoAdvStation] = []
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("climateCompare")) {
            stations = box.geoList("stations")
        }
        var datasets: [GeoAdvDataset] = []
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("choropleth")) {
            datasets = box.geoList("datasets")
        }
        var water: [String: GeoAdvParam]?
        var waterTitle: String?
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("waterBudget")) {
            waterTitle = box.geoString("title")
            if let defaults = try? box.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("defaults")) {
                var found: [String: GeoAdvParam] = [:]
                for key in defaults.allKeys where !key.stringValue.hasPrefix("_") {
                    if let p: GeoAdvParam = defaults.geoValue(key.stringValue) { found[key.stringValue] = p }
                }
                if !found.isEmpty { water = found }
            }
        }
        self.init(layers: layers, stations: stations, datasets: datasets, water: water, waterTitle: waterTitle)
    }
}

struct GeoAdvCountry: Decodable, Equatable {
    var format: Int
    var template: Bool
    var iso2: String
    var name: String
    var check: [String]
    var sections: [String: GeoAdvSection]
    var glossary: [GeoAdvGloss]
    var open: [GeoAdvItem]
    var seminar: [GeoAdvItem]
    var problems: [GeoAdvProblem]
    var tools: GeoAdvTools?
    /// Extra: true when the file had a `sections` object (spec 6.3 `validAdvanced`).
    var hasSections: Bool

    init(format: Int = 1, template: Bool = false, iso2: String, name: String = "", check: [String] = [],
         sections: [String: GeoAdvSection] = [:], glossary: [GeoAdvGloss] = [], open: [GeoAdvItem] = [],
         seminar: [GeoAdvItem] = [], problems: [GeoAdvProblem] = [], tools: GeoAdvTools? = nil, hasSections: Bool = true) {
        self.format = format; self.template = template; self.iso2 = iso2; self.name = name; self.check = check
        self.sections = sections; self.glossary = glossary; self.open = open; self.seminar = seminar
        self.problems = problems; self.tools = tools; self.hasSections = hasSections
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        var sections: [String: GeoAdvSection] = [:]
        var hasSections = false
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("sections")) {
            hasSections = true
            for key in box.allKeys where !key.stringValue.hasPrefix("_") {
                if let section: GeoAdvSection = box.geoValue(key.stringValue) { sections[key.stringValue] = section }
            }
        }
        self.init(format: c.geoInt("format") ?? 0, template: c.geoBool("template") ?? false,
                  iso2: (c.geoString("iso2") ?? "").lowercased(), name: c.geoString("name") ?? "",
                  check: c.geoStrings("check"), sections: sections, glossary: c.geoList("glossary"),
                  open: c.geoList("open"), seminar: c.geoList("seminar"), problems: c.geoList("problems"),
                  tools: c.geoValue("tools"), hasSections: hasSections)
    }

    /// Format 1, the iso2 matches, and a sections object (spec 6.3).
    func isValid(for iso2: String) -> Bool {
        format == 1 && self.iso2 == iso2.lowercased() && hasSections
    }
}

// MARK: - Library (spec 4.1)

enum GeoAdvLibrary {
    /// = ADV_SECTIONS on the web.
    static let sectionOrder = ["tectonics", "climate", "biogeo", "population", "economy", "political", "envhistory", "methods"]
    /// = ADV_LISTS on the web.
    static let listOrder = ["glossary", "open", "seminar", "problems"]

    static let sectionTitles: [String: String] = [
        "tectonics": "Tectonics and landforms",
        "climate": "Climate and water",
        "biogeo": "Life and conservation science",
        "population": "People, settlement and cities",
        "economy": "Economy, trade and political economy",
        "political": "Borders, sovereignty and Indigenous territories",
        "envhistory": "Environmental history and how it has been written",
        "methods": "Methods: maps, images and data",
        "glossary": "Words",
        "open": "Questions researchers still ask",
        "seminar": "Talk about it",
        "problems": "Work it out",
    ]

    /// geo-country-advanced-template.json (a small, true Panama used while geo-pa-advanced.json is missing).
    static let template: GeoAdvCountry? = bundled("geo-country-advanced-template").flatMap(decode)

    private static let lock = NSLock()
    private static var kept: [String: GeoAdvCountry] = [:]
    private static var missing: Set<String> = []
    /// Held while an advanced file is read, so the file is only ever read once (see GeoLibrary.country).
    private static let reading = NSLock()

    /// What is already known about a code: the file, or that there is none. Nil when it has not been read yet.
    private static func known(_ code: String) -> (country: GeoAdvCountry?, settled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let country = kept[code] { return (country, true) }
        return (nil, missing.contains(code))
    }

    /// geo-<iso2>-advanced.json, else the template when its iso2 matches; kept in memory once read.
    static func country(_ iso2: String) -> GeoAdvCountry? {
        let code = iso2.lowercased().trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return nil }
        let first = known(code)
        if first.settled { return first.country }

        reading.lock()
        defer { reading.unlock() }
        // Another thread may have read it while this one waited.
        let second = known(code)
        if second.settled { return second.country }

        var found: GeoAdvCountry?
        if let data = bundled("geo-\(code)-advanced"), let doc = decode(data), doc.isValid(for: code) {
            found = doc
        } else if let template, template.isValid(for: code) {
            found = template
        }
        lock.lock()
        if let found { kept[code] = found } else { missing.insert(code) }
        lock.unlock()
        return found
    }

    /// An advanced file; nil when it is not JSON or has no iso2.
    static func decode(_ data: Data) -> GeoAdvCountry? {
        guard let doc = try? JSONDecoder().decode(GeoAdvCountry.self, from: data), !doc.iso2.isEmpty else { return nil }
        return doc
    }

    static func title(_ key: String, in doc: GeoAdvCountry?) -> String {
        if let own = doc?.sections[key]?.title, !own.isEmpty { return own }
        return sectionTitles[key] ?? key.capitalized
    }

    private static func bundled(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { return nil }
        return try? Data(contentsOf: url)
    }
}

/// The name spec 4.1 also uses.
typealias GeoAdvancedLibrary = GeoAdvLibrary

// MARK: - Arithmetic (mirrors web/js/geo/advmath.js; spec 6.2)

enum GeoAdvMath {
    static let earthKm = GeoMath.earthKm

    /// Area of a ring on the sphere (km²): |Σ (λ2 − λ1)(2 + sin φ1 + sin φ2)| × R² / 2, angles in radians.
    static func polyAreaKm2(_ ring: [GeoLonLat]) -> Double {
        let pts = openRing(ring)
        guard pts.count >= 3 else { return 0 }
        let rad = Double.pi / 180
        var sum = 0.0
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            var dLon = b.lon - a.lon
            if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
            sum += dLon * rad * (2 + sin(a.lat * rad) + sin(b.lat * rad))
        }
        let area = abs(sum) * earthKm * earthKm / 2
        return area.isFinite ? area : 0
    }

    static func perimeterKm(_ pts: [GeoLonLat], closed: Bool = true) -> Double {
        let ring = closed ? openRing(pts) : pts
        var total = pathKm(ring)
        if closed, ring.count >= 3, let first = ring.first, let last = ring.last {
            total += GeoMath.haversineKm(last, first)
        }
        return total
    }

    /// The sum of the great-circle legs.
    static func pathKm(_ pts: [GeoLonLat]) -> Double {
        guard pts.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<pts.count { total += GeoMath.haversineKm(pts[i - 1], pts[i]) }
        return total
    }

    /// Shoelace on the app's flat map (projected degrees²) × (πR/180)².
    static func projectedAreaKm2(_ ring: [GeoLonLat], _ proj: GeoProjection) -> Double {
        let pts = openRing(ring).map { GeoMath.project($0, proj) }
        guard pts.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            sum += Double(a.x * b.y - b.x * a.y)
        }
        let degree = Double.pi * earthKm / 180
        let area = abs(sum) / 2 * degree * degree
        return area.isFinite ? area : 0
    }

    /// East-west scale of the app's projection at a latitude: cos(lat) / k (1 = true to scale).
    static func scaleFactorEW(lat: Double, _ proj: GeoProjection) -> Double {
        let k = abs(proj.k) < 1e-9 ? 1 : proj.k
        return cos(lat * .pi / 180) / k
    }

    /// The sum of twelve finite numbers; nil otherwise.
    static func annualTotal(_ m: [Double]) -> Double? {
        guard m.count == 12, m.allSatisfy(\.isFinite) else { return nil }
        return m.reduce(0, +)
    }

    /// Month numbers 1 to 12 of the largest and smallest values (the first one on a tie).
    static func wettestDriest(_ m: [Double]) -> (wet: Int, dry: Int)? {
        guard m.count == 12, m.allSatisfy(\.isFinite) else { return nil }
        var wet = 0, dry = 0
        for i in 1..<12 {
            if m[i] > m[wet] { wet = i }
            if m[i] < m[dry] { dry = i }
        }
        return (wet + 1, dry + 1)
    }

    /// Walsh and Lawler's seasonality index: Σ |x − R/12| / R. nil when R <= 0 or not twelve finite months.
    static func seasonalityIndex(_ rain: [Double]) -> Double? {
        guard let total = annualTotal(rain), total > 0 else { return nil }
        let mean = total / 12
        return rain.reduce(0) { $0 + abs($1 - mean) } / total
    }

    /// Walsh and Lawler's classes; breaks 0.20, 0.40, 0.60, 0.80, 1.00, 1.20.
    static func seasonalityClass(_ si: Double) -> String {
        switch si {
        case ..<0.20: return "very equable"
        case ..<0.40: return "equable but with a definite wetter season"
        case ..<0.60: return "rather seasonal with a short drier season"
        case ..<0.80: return "seasonal"
        case ..<1.00: return "markedly seasonal with a long drier season"
        case ..<1.20: return "most rain in 3 months or less"
        default: return "extreme, almost all rain in 1-2 months"
        }
    }

    /// n + 1 ascending edges for the finite values: equal steps, or the same number in each class (quantile).
    static func classBreaks(_ v: [Double], n: Int = 5, quantile: Bool = false) -> [Double] {
        let values = v.filter(\.isFinite).sorted()
        guard let lo = values.first, let hi = values.last else { return [] }
        let classes = max(1, n)
        var edges: [Double] = []
        for i in 0...classes {
            let f = Double(i) / Double(classes)
            if quantile {
                let pos = f * Double(values.count - 1)
                let below = Int(pos.rounded(.down)), above = min(below + 1, values.count - 1)
                edges.append(values[below] + (values[above] - values[below]) * (pos - Double(below)))
            } else {
                edges.append(lo + (hi - lo) * f)
            }
        }
        for i in 1..<edges.count where edges[i] < edges[i - 1] { edges[i] = edges[i - 1] }
        return edges
    }

    /// 0 to n − 1, or −1 for a missing value or no breaks. Values outside the edges go to the end classes.
    static func classOf(_ v: Double?, _ breaks: [Double]) -> Int {
        guard let v, v.isFinite, breaks.count >= 2 else { return -1 }
        let n = breaks.count - 1
        for i in 0..<n where v <= breaks[i + 1] { return i }
        return n - 1
    }

    /// {id: num/den} for the ids with both finite and den > 0.
    static func deriveRate(_ num: [String: Double], _ den: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (id, n) in num {
            guard n.isFinite, let d = den[id], d.isFinite, d > 0 else { continue }
            out[id] = n / d
        }
        return out
    }

    struct Budget: Equatable {
        var inflowKm3: Double
        var evapKm3: Double
        var locksKm3: Double
        var townKm3: Double
        var balanceKm3: Double
        var lakeCmPerDay: Double
    }

    /// The canal water budget per year (spec 6.2). Keys are tools.waterBudget.defaults; a missing key is 0.
    static func waterBudget(_ p: [String: Double]) -> Budget {
        func v(_ key: String) -> Double { let x = p[key] ?? 0; return x.isFinite ? x : 0 }
        let inflow = v("basinKm2") * 1e6 * v("basinRainMm") / 1000 * v("runoffFrac")
        let evap = v("lakeKm2") * 1e6 * v("evapMm") / 1000
        let panamax = v("m3PerPanamax")
        let neopanamax = panamax * v("neoVolumeRatio") * (1 - v("neoSaving"))
        let share = min(max(v("neoShare"), 0), 1)
        let locks = v("transitsPerDay") * 365 * ((1 - share) * panamax + share * neopanamax)
        let town = v("townM3PerDay") * 365
        let balance = inflow - evap - locks - town
        let lakeM2 = v("lakeKm2") * 1e6
        let cmPerDay = lakeM2 > 0 ? balance / 365 / lakeM2 * 100 : 0
        return Budget(inflowKm3: inflow / 1e9, evapKm3: evap / 1e9, locksKm3: locks / 1e9, townKm3: town / 1e9,
                      balanceKm3: balance / 1e9, lakeCmPerDay: cmPerDay)
    }

    static func toImperialArea(_ km2: Double) -> Double { km2 * 0.386102 }

    /// A ring without a repeated closing point.
    private static func openRing(_ ring: [GeoLonLat]) -> [GeoLonLat] {
        guard ring.count >= 2, ring.first == ring.last else { return ring }
        return Array(ring.dropLast())
    }
}

// MARK: - Small helpers for the views

enum GeoAdvFormat {
    static let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let monthLong = ["January", "February", "March", "April", "May", "June", "July", "August",
                            "September", "October", "November", "December"]

    /// 12345.6 -> "12,346"; with digits 2 -> "12,345.60". "–" for a value that is not a number.
    static func number(_ x: Double, digits: Int = 0) -> String {
        guard x.isFinite else { return "–" }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: x)) ?? String(format: "%.\(digits)f", x)
    }

    /// Up to three significant figures for small numbers, whole numbers for large ones.
    static func smart(_ x: Double) -> String {
        let a = abs(x)
        if a >= 100 { return number(x) }
        if a >= 10 { return number(x, digits: 1) }
        if a >= 1 { return number(x, digits: 2) }
        return number(x, digits: 3)
    }

    static func distance(_ km: Double, _ units: Units) -> String {
        units == .imperial ? smart(km * 0.621371) + " miles" : smart(km) + " km"
    }

    static func area(_ km2: Double, _ units: Units) -> String {
        units == .imperial ? smart(GeoAdvMath.toImperialArea(km2)) + " square miles" : smart(km2) + " km²"
    }

    static func month(_ n: Int) -> String { (1...12).contains(n) ? monthLong[n - 1] : "" }
}

/// The tools of spec 5 (= ADV_TOOLS on the web).
enum GeoAdvToolID: String, CaseIterable, Identifiable {
    case layers, measure, climate, choropleth, water
    var id: String { rawValue }

    var title: String {
        switch self {
        case .layers: return "Map layers"
        case .measure: return "Measure distance and area"
        case .climate: return "Compare climate graphs"
        case .choropleth: return "Shade the provinces"
        case .water: return "Canal water budget"
        }
    }

    var symbol: String {
        switch self {
        case .layers: return "square.3.layers.3d"
        case .measure: return "ruler"
        case .climate: return "chart.bar"
        case .choropleth: return "map"
        case .water: return "drop"
        }
    }

    /// The tools this country offers: maps need a map; data tools need their data.
    static func offered(country: GeoCountry, adv: GeoAdvCountry) -> [GeoAdvToolID] {
        let hasMap = !country.map.outline.isEmpty || !country.map.places.isEmpty
        let tools = adv.tools
        var out: [GeoAdvToolID] = []
        if hasMap { out += [.layers, .measure] }
        if let tools, !tools.stations.isEmpty { out.append(.climate) }
        if let tools, !tools.datasets.isEmpty, !country.map.regions.isEmpty { out.append(.choropleth) }
        if let water = tools?.water, !water.isEmpty { out.append(.water) }
        return out
    }
}

/// A small pressed / not-pressed chip, 44 points tall.
private struct GeoAdvChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if on { Image(systemName: "checkmark") }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color.white.opacity(on ? 0.32 : 0.12), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(on ? 0.9 : 0.25), lineWidth: on ? 2 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Chips that wrap onto more lines when they do not fit.
private struct GeoAdvFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

private struct GeoAdvBox<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(.white)
    }
}

// MARK: - Age card buttons (spec 2.1)

/// Three plain-text buttons under "Older": "14 to 18", "University", "Graduate". No picture, so a child who cannot
/// read has nothing to aim at. A tap chooses "Older" in the base store, then the advanced band, then goes on.
struct GeoAdvancedAgeChoices: View {
    var onChosen: () -> Void
    @EnvironmentObject private var store: GeoStore
    @StateObject private var advStore = GeoAdvStore()

    static let line = "For secondary school, university and graduate study."

    init(onChosen: @escaping () -> Void) {
        self.onChosen = onChosen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 10) { buttons }
            }
            Text(GeoAdvancedAgeChoices.line)
                .font(.subheadline)
                .opacity(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var buttons: some View {
        ForEach(GeoAdvBand.allCases, id: \.self) { band in
            button(band)
        }
    }

    private func button(_ band: GeoAdvBand) -> some View {
        let isOn = store.pick == .older && advStore.chosen == band
        return Button {
            store.choose(.older)
            advStore.choose(band)
            onChosen()
        } label: {
            HStack(spacing: 6) {
                if isOn { Image(systemName: "checkmark.circle.fill") }
                Text(band.label).font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.white.opacity(isOn ? 0.30 : 0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(isOn ? 0.9 : 0.25), lineWidth: isOn ? 3 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(band.spoken)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - "Going further" on the country page (spec 2.3, 3)

struct GeoAdvancedSections: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @StateObject private var advStore = GeoAdvStore()
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var openKey: String?
    @State private var tool: GeoAdvToolID?

    init(country: GeoCountry) {
        self.country = country
    }

    private var band: Int { advStore.band ?? advStore.chosen?.rawValue ?? 5 }

    var body: some View {
        Group {
            if advStore.wouldBeActive(pick: store.pick), band >= 5 {
                content
            }
        }
        .onAppear { _ = advStore.isActive(pick: store.pick) }
        .onChange(of: store.pick) { _, pick in _ = advStore.isActive(pick: pick) }
    }

    @ViewBuilder private var content: some View {
        // Read only now: nothing advanced is opened unless the layer is active.
        let adv = GeoAdvLibrary.country(country.iso2)
        VStack(alignment: .leading, spacing: 14) {
            Text("Going further")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            bandChips
            if let adv {
                sections(adv)
                tools(adv)
            } else {
                Text("Going further for \(country.name) is coming.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Room for the app's bottom bar on tall iPhones, so nothing sits under it.
            Color.clear.frame(height: 88).accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $tool) { id in
            if let adv { toolSheet(id, adv) }
        }
    }

    private var bandChips: some View {
        GeoAdvFlow {
            ForEach(GeoAdvBand.allCases, id: \.self) { b in
                GeoAdvChip(title: b.label, on: band == b.rawValue) { advStore.setBand(b.rawValue) }
                    .accessibilityLabel(b.spoken)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Level")
    }

    // MARK: Sections and lists

    @ViewBuilder private func sections(_ adv: GeoAdvCountry) -> some View {
        ForEach(GeoAdvLibrary.sectionOrder, id: \.self) { key in
            let items = (adv.sections[key]?.items ?? []).filter { $0.shows(band) }
            if !items.isEmpty {
                fold(key, GeoAdvLibrary.title(key, in: adv)) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        GeoAdvItemCard(item: item, band: band)
                    }
                }
            }
        }
        if !adv.glossary.isEmpty {
            fold("glossary", GeoAdvLibrary.title("glossary", in: nil)) {
                ForEach(Array(adv.glossary.enumerated()), id: \.offset) { _, term in
                    glossCard(term)
                }
            }
        }
        let open = adv.open.filter { $0.shows(band) }
        if !open.isEmpty {
            fold("open", GeoAdvLibrary.title("open", in: nil)) {
                ForEach(Array(open.enumerated()), id: \.offset) { _, item in
                    GeoAdvItemCard(item: item, band: band)
                }
            }
        }
        let seminar = adv.seminar.filter { $0.shows(band) }
        if !seminar.isEmpty {
            fold("seminar", GeoAdvLibrary.title("seminar", in: nil)) {
                Text("Think about it on your own, or talk it over with someone. Nothing you think or say is kept.")
                    .font(.subheadline).opacity(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(seminar.enumerated()), id: \.offset) { _, item in
                    GeoAdvItemCard(item: item, band: band)
                }
            }
        }
        if !adv.problems.isEmpty {
            fold("problems", GeoAdvLibrary.title("problems", in: nil)) {
                ForEach(Array(adv.problems.enumerated()), id: \.offset) { _, problem in
                    GeoAdvProblemCard(problem: problem, band: band)
                }
            }
        }
    }

    /// A card that opens and closes; one open at a time.
    private func fold<Content: View>(_ key: String, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        let isOpen = openKey == key
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                // The section opens and closes smoothly (at once with Reduce Motion); the chevron turns with it.
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { openKey = isOpen ? nil : key }
            } label: {
                HStack {
                    Text(title).font(.headline).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.footnote.weight(.bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .transition(.opacity)
            }
        }
        .padding(12)
        .background(palette.card.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func glossCard(_ term: GeoAdvGloss) -> some View {
        GeoAdvBox {
            Text(term.term).font(.headline)
            Text(term.text.text(band)).fixedSize(horizontal: false, vertical: true)
            if band >= 6, !term.refs.isEmpty { GeoAdvRefList(refs: term.refs) }
            if term.check { GeoAdvCheckLine() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(term.src.map { "Source: \($0)" } ?? "")
    }

    // MARK: Tools

    @ViewBuilder private func tools(_ adv: GeoAdvCountry) -> some View {
        let offered = GeoAdvToolID.offered(country: country, adv: adv)
        if !offered.isEmpty {
            Text("Tools").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ForEach(offered) { id in
                Button {
                    tool = id
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: id.symbol).frame(width: 28)
                        Text(id.title).font(.headline).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).opacity(0.7)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 50)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toolSheet(_ id: GeoAdvToolID, _ adv: GeoAdvCountry) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch id {
                    case .layers: GeoAdvLayerTool(country: country, band: band)
                    case .measure: GeoAdvMeasureTool(country: country, band: band, units: model.units)
                    case .climate: GeoAdvClimateCompareTool(country: country, adv: adv, band: band, units: model.units)
                    case .choropleth: GeoAdvChoroplethTool(country: country, adv: adv, band: band)
                    case .water: GeoAdvWaterBudgetTool(adv: adv, band: band)
                    }
                    Color.clear.frame(height: 40).accessibilityHidden(true)
                }
                .padding()
                .foregroundStyle(.white)
            }
            .background(palette.sheet.ignoresSafeArea())
            .navigationTitle(id.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { tool = nil }
                }
            }
        }
        .environment(\.palette, palette)
    }
}

// MARK: - Item and problem cards (spec 3.2)

private struct GeoAdvRefList: View {
    let refs: [GeoAdvRef]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Read more in").font(.footnote.weight(.semibold))
            ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                Text(ref.line).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(0.9)
    }
}

private struct GeoAdvCheckLine: View {
    var body: some View {
        Text("Still being checked.").font(.footnote.italic()).opacity(0.75)
    }
}

struct GeoAdvItemCard: View {
    let item: GeoAdvItem
    let band: Int

    init(item: GeoAdvItem, band: Int) {
        self.item = item
        self.band = band
    }

    var body: some View {
        GeoAdvBox {
            if item.disputed {
                Text("Scientists disagree")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.45), in: Capsule())
            }
            Text(item.text.text(band)).fixedSize(horizontal: false, vertical: true)
            if band >= 6, !item.refs.isEmpty { GeoAdvRefList(refs: item.refs) }
            if item.check { GeoAdvCheckLine() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(item.src.map { "Source: \($0)" } ?? "")
    }
}

/// A question with worked steps and an answer. No box to type in, no marking, no count.
struct GeoAdvProblemCard: View {
    let problem: GeoAdvProblem
    let band: Int
    @State private var stepsShown = 0
    @State private var answerShown = false

    init(problem: GeoAdvProblem, band: Int) {
        self.problem = problem
        self.band = band
    }

    var body: some View {
        GeoAdvBox {
            Text(problem.q.text(band)).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            ForEach(0..<min(stepsShown, problem.steps.count), id: \.self) { i in
                HStack(alignment: .top, spacing: 8) {
                    Text("Step \(i + 1)").font(.footnote.weight(.bold))
                    Text(problem.steps[i].text(band)).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if answerShown {
                Text("Answer: " + problem.answer.text(band)).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if problem.check { GeoAdvCheckLine() }
            HStack(spacing: 10) {
                if stepsShown < problem.steps.count {
                    Button(stepTitle) {
                        stepsShown = band >= 6 ? problem.steps.count : stepsShown + 1
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                }
                if !answerShown, !problem.answer.isEmpty {
                    Button("Show the answer") { answerShown = true }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
            }
            .tint(.white)
        }
        .accessibilityHint(problem.src.map { "Source: \($0)" } ?? "")
    }

    private var stepTitle: String {
        if band >= 6 { return "Show the steps" }
        return stepsShown == 0 ? "Show the first step" : "Show the next step"
    }
}

// MARK: - Tools (spec 5)

enum GeoAdvLayers {
    static func layer(_ name: String) -> GeoMapLayers? {
        switch name {
        case "regions": return .regions
        case "places": return .places
        case "lines": return .lines
        case "areas": return .areas
        case "seas": return .seas
        case "neighbours": return .neighbours
        case "grid": return .grid
        case "habitats": return .habitats
        default: return nil
        }
    }

    /// The start layers for a band: tools.layers.b<band>, else the nearest lower band's, else every layer.
    static func start(_ adv: GeoAdvCountry?, band: Int) -> GeoMapLayers {
        let layers = adv?.tools?.layers ?? [:]
        var b = min(max(band, 5), 7)
        while b >= 5 {
            if let names = layers["b\(b)"], !names.isEmpty {
                return GeoMapLayers(names.compactMap(layer))
            }
            b -= 1
        }
        return .all
    }
}

/// 5.1: one switch per base layer, starting from the band's layers.
struct GeoAdvLayerTool: View {
    let country: GeoCountry
    let band: Int
    @State private var layers: GeoMapLayers

    init(country: GeoCountry, band: Int) {
        self.country = country
        self.band = band
        _layers = State(initialValue: GeoAdvLayers.start(GeoAdvLibrary.country(country.iso2), band: band))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeoMapView(country: country, band: .b4, layers: layers)
            GeoAdvFlow {
                ForEach(GeoMapLayers.switches, id: \.name) { item in
                    GeoAdvChip(title: item.name, on: layers.contains(item.layer)) {
                        if layers.contains(item.layer) { layers.remove(item.layer) } else { layers.insert(item.layer) }
                    }
                }
            }
            Text("Each switch shows or hides one kind of thing on the map.")
                .font(.footnote).opacity(0.8)
        }
    }
}

/// 5.2: taps (or places from a list) add points; distance along them, or the area they enclose.
struct GeoAdvMeasureTool: View {
    let country: GeoCountry
    let band: Int
    let units: Units
    @State private var area = false
    @State private var points: [GeoLonLat] = []

    init(country: GeoCountry, band: Int, units: Units = .metric) {
        self.country = country
        self.band = band
        self.units = units
    }

    private var markers: [GeoMapMarker] {
        points.enumerated().map { GeoMapMarker(id: "m\($0.offset)", at: $0.element, label: "Point \($0.offset + 1)", pic: nil) }
    }

    private var paths: [GeoMapPath] {
        guard points.count >= 2 else { return [] }
        let line = area && points.count >= 3 ? points + [points[0]] : points
        return [GeoMapPath(id: "measure", points: line, dashed: false)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                GeoAdvChip(title: "Distance", on: !area) { area = false }
                GeoAdvChip(title: "Area", on: area) { area = true }
            }
            GeoMapView(country: country, band: .b4, layers: [.places, .lines, .areas, .grid],
                       markers: markers, paths: paths) { hit in
                points.append(hit.lonlat)
            }
            Text("Tap the map to add points, or add a place from the list.").font(.footnote).opacity(0.8)
            HStack(spacing: 10) {
                placeMenu
                Button("Undo last point") { if !points.isEmpty { points.removeLast() } }
                    .buttonStyle(.bordered).disabled(points.isEmpty)
                Button("Clear") { points = [] }
                    .buttonStyle(.bordered).disabled(points.isEmpty)
            }
            .tint(.white)
            readout
            pointList
        }
    }

    private var placeMenu: some View {
        Menu {
            ForEach(country.map.places) { place in
                Button(place.name) { points.append(place.at) }
            }
        } label: {
            Label("Add a place", systemImage: "plus").frame(minHeight: 44)
        }
        .disabled(country.map.places.isEmpty)
    }

    @ViewBuilder private var readout: some View {
        GeoAdvBox {
            if area {
                if points.count < 3 {
                    Text("Add at least three points to enclose an area.")
                } else {
                    let sphere = GeoAdvMath.polyAreaKm2(points)
                    Text("Area on the globe: " + GeoAdvFormat.area(sphere, units)).font(.headline)
                    Text("Perimeter: " + GeoAdvFormat.distance(GeoAdvMath.perimeterKm(points), units))
                    if band >= 6 {
                        let flat = GeoAdvMath.projectedAreaKm2(points, country.map.projection)
                        let diff = sphere > 0 ? (flat - sphere) / sphere * 100 : 0
                        let sign: String = diff >= 0 ? "+" : ""
                        let flatText: String = GeoAdvFormat.area(flat, units)
                        let diffText: String = GeoAdvFormat.number(diff, digits: 1)
                        Text("Area measured on this flat map: \(flatText) (\(sign)\(diffText)%)")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    scaleLine
                }
            } else {
                if points.count < 2 {
                    Text("Add at least two points to measure a distance.")
                } else {
                    Text("Distance along the points: " + GeoAdvFormat.distance(GeoAdvMath.pathKm(points), units)).font(.headline)
                    if band >= 6 {
                        ForEach(1..<points.count, id: \.self) { i in
                            let km = GeoMath.haversineKm(points[i - 1], points[i])
                            let deg = GeoMath.bearingDegrees(points[i - 1], points[i])
                            Text("Leg \(i): \(GeoAdvFormat.distance(km, units)), bearing \(GeoAdvFormat.number(deg))° (\(GeoMath.compass8(deg)))")
                                .font(.callout)
                        }
                    }
                    scaleLine
                }
            }
            Text("Measured on a sphere of radius 6,371 km.").font(.footnote).opacity(0.75)
        }
    }

    @ViewBuilder private var scaleLine: some View {
        if band >= 7, let last = points.last {
            let s = GeoAdvMath.scaleFactorEW(lat: last.lat, country.map.projection)
            Text("East-west scale of this map at the last point: \(GeoAdvFormat.number(s, digits: 4)) (1 means true to scale).")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var pointList: some View {
        if !points.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                    Text("Point \(i + 1): latitude \(GeoAdvFormat.number(p.lat, digits: 2)), longitude \(GeoAdvFormat.number(p.lon, digits: 2))")
                        .font(.footnote)
                }
            }
            .opacity(0.85)
        }
    }
}

/// 5.3: two stations side by side, with a table of the same numbers.
struct GeoAdvClimateCompareTool: View {
    let country: GeoCountry
    let adv: GeoAdvCountry
    let band: Int
    let units: Units
    @State private var first: String
    @State private var second: String

    init(country: GeoCountry, adv: GeoAdvCountry, band: Int, units: Units = .metric) {
        self.country = country
        self.adv = adv
        self.band = band
        self.units = units
        let ready = (adv.tools?.stations ?? []).filter { $0.months(in: country) != nil }
        _first = State(initialValue: ready.first?.id ?? "")
        _second = State(initialValue: ready.count > 1 ? ready[1].id : (ready.first?.id ?? ""))
    }

    private var stations: [GeoAdvStation] { adv.tools?.stations ?? [] }
    private var ready: [GeoAdvStation] { stations.filter { $0.months(in: country) != nil } }

    private func data(_ id: String) -> (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool)? {
        guard let s = ready.first(where: { $0.id == id }), let m = s.months(in: country) else { return nil }
        return (s, m.tempC, m.rainMm, m.check)
    }

    private func rain(_ mm: Double) -> Double { units == .imperial ? mm / 25.4 : mm }
    private func temp(_ c: Double) -> Double { units == .imperial ? c * 9 / 5 + 32 : c }
    private var rainUnit: String { units == .imperial ? "in" : "mm" }
    private var tempUnit: String { units == .imperial ? "°F" : "°C" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ready.isEmpty {
                Text("Figures for these stations are still to come.")
            } else {
                pickers
                let a = data(first), b = data(second)
                if let a {
                    chart(a, b)
                    if a.check || (b?.check ?? false) {
                        Text("These numbers are still being checked.").font(.footnote.italic()).opacity(0.8)
                    }
                    if band >= 6 { readouts(a, b) }
                    table(a, b)
                    if band >= 7 {
                        if let b, a.station.id != b.station.id { difference(a, b) }
                        Text("One year is not a climate: these are long-term averages, and any single year can differ a lot.")
                            .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(stations.filter { $0.months(in: country) == nil }) { s in
                Text("\(s.name): figures still to come.").font(.footnote).opacity(0.75)
            }
        }
    }

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("First station", selection: $first) {
                ForEach(ready) { Text($0.name).tag($0.id) }
            }
            Picker("Second station", selection: $second) {
                ForEach(ready) { Text($0.name).tag($0.id) }
            }
        }
        .pickerStyle(.menu)
        .tint(.white)
    }

    private func chart(_ a: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool),
                       _ b: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool)?) -> some View {
        let rainA = a.rainMm.map(rain), rainB = b?.rainMm.map(rain)
        let tempA = a.tempC.map(temp), tempB = b?.tempC.map(temp)
        let maxRain = max((rainA + (rainB ?? [])).max() ?? 1, 0.001)
        let temps = tempA + (tempB ?? [])
        let tLo = (temps.min() ?? 0) - 2, tHi = (temps.max() ?? 1) + 2
        return VStack(alignment: .leading, spacing: 4) {
            Text("Rain (bars, \(rainUnit)) and temperature (lines, \(tempUnit))").font(.footnote)
            Canvas { ctx, size in
                let left: CGFloat = 4, bottom: CGFloat = 18
                let w = size.width - left * 2, h = size.height - bottom
                let slot = w / 12
                for i in 0..<12 {
                    let x = left + CGFloat(i) * slot
                    let ha = CGFloat(rainA[i] / maxRain) * (h - 4)
                    ctx.fill(Path(CGRect(x: x + slot * 0.1, y: h - ha, width: slot * 0.38, height: ha)), with: .color(.cyan.opacity(0.85)))
                    if let rainB {
                        let hb = CGFloat(rainB[i] / maxRain) * (h - 4)
                        let r = CGRect(x: x + slot * 0.52, y: h - hb, width: slot * 0.38, height: hb)
                        ctx.stroke(Path(r), with: .color(.white), lineWidth: 1.5)
                    }
                    ctx.draw(Text(String(GeoAdvFormat.monthShort[i].prefix(1))).font(.caption2),
                             at: CGPoint(x: x + slot / 2, y: h + 9))
                }
                func line(_ t: [Double], dashed: Bool) {
                    var p = Path()
                    for i in 0..<12 {
                        let y = h - CGFloat((t[i] - tLo) / max(tHi - tLo, 0.001)) * (h - 4)
                        let pt = CGPoint(x: left + CGFloat(i) * slot + slot / 2, y: y)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    ctx.stroke(p, with: .color(.yellow), style: StrokeStyle(lineWidth: 2, dash: dashed ? [5, 4] : []))
                }
                line(tempA, dashed: false)
                if let tempB { line(tempB, dashed: true) }
            }
            .frame(height: 180)
            .accessibilityHidden(true)
            Text("\(a.station.name): filled bars, solid line." + (b.map { " \($0.station.name): outlined bars, dashed line." } ?? ""))
                .font(.footnote).opacity(0.85)
            Text("Tallest bar: \(GeoAdvFormat.smart(maxRain)) \(rainUnit).").font(.footnote).opacity(0.7)
        }
    }

    private func readouts(_ a: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool),
                          _ b: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool)?) -> some View {
        var list = [a]
        if let b, b.station.id != a.station.id { list.append(b) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(list, id: \.station.id) { s in
                GeoAdvBox {
                    Text(s.station.name).font(.headline)
                    if let total = GeoAdvMath.annualTotal(s.rainMm) {
                        Text("Rain in a year: \(GeoAdvFormat.smart(rain(total))) \(rainUnit)")
                    }
                    if let wd = GeoAdvMath.wettestDriest(s.rainMm) {
                        Text("Wettest month: \(GeoAdvFormat.month(wd.wet)); driest: \(GeoAdvFormat.month(wd.dry))")
                    }
                    if let si = GeoAdvMath.seasonalityIndex(s.rainMm) {
                        Text("Seasonality index: \(GeoAdvFormat.number(si, digits: 2)), \(GeoAdvMath.seasonalityClass(si))")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func table(_ a: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool),
                       _ b: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool)?) -> some View {
        let showB = b != nil && b?.station.id != a.station.id
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
            GridRow {
                Text("Month").bold()
                Text(a.station.name).bold()
                if showB, let b { Text(b.station.name).bold() }
            }
            ForEach(0..<12, id: \.self) { i in
                GridRow {
                    Text(GeoAdvFormat.monthShort[i])
                    Text("\(GeoAdvFormat.smart(rain(a.rainMm[i]))) \(rainUnit), \(GeoAdvFormat.number(temp(a.tempC[i]), digits: 1))\(tempUnit)")
                    if showB, let b {
                        Text("\(GeoAdvFormat.smart(rain(b.rainMm[i]))) \(rainUnit), \(GeoAdvFormat.number(temp(b.tempC[i]), digits: 1))\(tempUnit)")
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.footnote)
    }

    private func difference(_ a: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool),
                            _ b: (station: GeoAdvStation, tempC: [Double], rainMm: [Double], check: Bool)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Rain difference, \(a.station.name) minus \(b.station.name)").font(.footnote.weight(.semibold))
            Text((0..<12).map { "\(GeoAdvFormat.monthShort[$0]) \(GeoAdvFormat.smart(rain(a.rainMm[$0] - b.rainMm[$0])))" }.joined(separator: ", "))
                .font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 5.4: each province as a soft circle at its label point (or its own shape when it has one), shaded by class.
struct GeoAdvChoroplethTool: View {
    let country: GeoCountry
    let adv: GeoAdvCountry
    let band: Int
    @State private var datasetID: String
    @State private var quantile = false

    init(country: GeoCountry, adv: GeoAdvCountry, band: Int) {
        self.country = country
        self.adv = adv
        self.band = band
        _datasetID = State(initialValue: adv.tools?.datasets.first?.id ?? "")
    }

    private var datasets: [GeoAdvDataset] { adv.tools?.datasets ?? [] }
    private var dataset: GeoAdvDataset? { datasets.first { $0.id == datasetID } ?? datasets.first }
    private var regions: [GeoRegion] { country.map.regions }

    /// The dataset's numbers by region id (derived ones worked out here).
    private func values(_ d: GeoAdvDataset) -> [String: Double] {
        if let derive = d.derive, derive.count == 2 {
            let num = datasets.first { $0.id == derive[0] }?.values ?? [:]
            let den = datasets.first { $0.id == derive[1] }?.values ?? [:]
            let rate = GeoAdvMath.deriveRate(num, den)
            if !rate.isEmpty { return rate }
        }
        return d.values
    }

    private var categories: [String] {
        Array(Set(regions.map(\.kind).filter { !$0.isEmpty })).sorted()
    }

    static let shapes = ["circle.fill", "square.fill", "triangle.fill", "diamond.fill", "star.fill", "hexagon.fill"]
    static let catColours: [Color] = [.green, .orange, .purple, .cyan, .pink, .yellow]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeoAdvFlow {
                ForEach(datasets) { d in
                    GeoAdvChip(title: d.title, on: d.id == dataset?.id) { datasetID = d.id }
                }
            }
            if let d = dataset {
                if d.isCategory { categoryMap(d) } else { numericMap(d) }
                if d.check { Text("These numbers are still being checked.").font(.footnote.italic()).opacity(0.8) }
            }
        }
    }

    // Category: colour plus a shape, so colour is never the only signal.

    @ViewBuilder private func categoryMap(_ d: GeoAdvDataset) -> some View {
        let cats = categories
        mapCanvas { region in
            let i = cats.firstIndex(of: region.kind) ?? 0
            return (GeoAdvChoroplethTool.catColours[i % 6].opacity(0.75), GeoAdvChoroplethTool.shapes[i % 6])
        }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(cats.enumerated()), id: \.offset) { i, cat in
                Label(GeoMapSupport.kindWord(cat), systemImage: GeoAdvChoroplethTool.shapes[i % 6])
                    .foregroundStyle(GeoAdvChoroplethTool.catColours[i % 6])
                    .font(.footnote)
            }
        }
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
            ForEach(regions) { r in
                GridRow { Text(r.name); Text(GeoMapSupport.kindWord(r.kind)) }
                    .accessibilityElement(children: .combine)
            }
        }
        .font(.footnote)
    }

    // Numeric: five classes, equal steps or the same number in each (b6 and up may choose).

    @ViewBuilder private func numericMap(_ d: GeoAdvDataset) -> some View {
        let vals = values(d)
        if vals.isEmpty {
            Text("Figures for this map are still to come.")
        } else {
            let breaks = GeoAdvMath.classBreaks(Array(vals.values), n: 5, quantile: band >= 6 && quantile)
            if band >= 6 {
                HStack(spacing: 8) {
                    GeoAdvChip(title: "Equal steps", on: !quantile) { quantile = false }
                    GeoAdvChip(title: "Same number in each", on: quantile) { quantile = true }
                }
            }
            mapCanvas { region in
                let c = GeoAdvMath.classOf(vals[region.id], breaks)
                if c < 0 { return (Color.gray.opacity(0.3), "questionmark") }
                return (Color.blue.opacity(0.2 + 0.16 * Double(c)), "\(c + 1).circle.fill")
            }
            legend(breaks, unit: d.unit)
            Text("Shading totals for areas of different size can mislead; use rates.")
                .font(.footnote).fixedSize(horizontal: false, vertical: true)
            if band >= 7 {
                Text(maupLine).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow { Text("Region").bold(); Text("Value").bold(); Text("Class").bold() }
                ForEach(regions) { r in
                    let v = vals[r.id]
                    let c = GeoAdvMath.classOf(v, breaks)
                    GridRow {
                        Text(r.name)
                        Text(v.map { GeoAdvFormat.smart($0) } ?? "no figure")
                        Text(c >= 0 ? "\(c + 1)" : "–")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.footnote)
        }
    }

    private var maupLine: String {
        let methods = adv.sections["methods"]?.items ?? []
        if let item = methods.first(where: { $0.id.lowercased().contains("maup") }) { return item.text.text(band) }
        return "The pattern can change if the same people are counted in different areas, or in larger or smaller ones (the modifiable areal unit problem)."
    }

    private func legend(_ breaks: [Double], unit: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<max(breaks.count - 1, 0), id: \.self) { i in
                HStack(spacing: 6) {
                    Image(systemName: "\(i + 1).circle.fill").foregroundStyle(Color.blue.opacity(0.2 + 0.16 * Double(i)))
                    Text("\(GeoAdvFormat.smart(breaks[i])) to \(GeoAdvFormat.smart(breaks[i + 1]))" + (unit.map { " \($0)" } ?? ""))
                }
                .font(.footnote)
            }
        }
    }

    /// The country outline with each region drawn as its shape or a soft circle at its label point.
    private func mapCanvas(_ style: @escaping (GeoRegion) -> (Color, String)) -> some View {
        let regions = self.regions
        let country = self.country
        return Canvas { ctx, size in
            let fit = GeoFit(bounds: country.map.bounds, projection: country.map.projection, size: size)
            for ring in country.map.outline + country.map.islands.map(\.poly) where ring.count >= 3 {
                var p = Path()
                p.addLines(ring.map(fit.toScreen))
                p.closeSubpath()
                ctx.fill(p, with: .color(GeoMapSupport.land.opacity(0.5)))
                ctx.stroke(p, with: .color(GeoMapSupport.landEdge), lineWidth: 1)
            }
            for region in regions {
                let (colour, symbol) = style(region)
                let centre = fit.toScreen(region.labelAt)
                if let poly = region.poly, poly.count >= 3 {
                    var p = Path()
                    p.addLines(poly.map(fit.toScreen))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(colour))
                } else {
                    let r: CGFloat = max(14, min(size.width, size.height) * 0.07)
                    ctx.fill(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)), with: .color(colour))
                }
                ctx.draw(Image(systemName: symbol), at: centre)
            }
        }
        .frame(height: 240)
        .background(GeoMapSupport.sea.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .foregroundStyle(.white)
        .accessibilityHidden(true)
    }
}

/// 5.5: a simplified teaching model of the canal's yearly water. No goal, no win state.
struct GeoAdvWaterBudgetTool: View {
    let adv: GeoAdvCountry
    let band: Int
    @State private var values: [String: Double]

    static let firstLine = "A simplified teaching model, not the canal's real accounts."
    static let b5Keys = ["basinRainMm", "transitsPerDay", "lakeKm2"]
    static let order = ["basinRainMm", "transitsPerDay", "lakeKm2", "basinKm2", "runoffFrac", "evapMm", "neoShare",
                        "m3PerPanamax", "neoSaving", "neoVolumeRatio", "townM3PerDay"]
    static let names: [String: String] = [
        "basinRainMm": "Rain on the basin (mm a year)",
        "transitsPerDay": "Ships through the locks each day",
        "lakeKm2": "Lake area (km²)",
        "basinKm2": "Basin area (km²)",
        "runoffFrac": "Share of rain that reaches the lakes",
        "evapMm": "Evaporation from the lake (mm a year)",
        "neoShare": "Share of ships using the newer, larger locks",
        "m3PerPanamax": "Water per ship in the older locks (m³)",
        "neoSaving": "Share re-used by the newer locks' basins",
        "neoVolumeRatio": "Newer lock water before re-use, compared with older",
        "townM3PerDay": "Drinking water taken each day (m³)",
    ]
    static let leftOut = ["upstream reservoir storage", "groundwater", "seasonal timing of rain",
                          "spills over the dams in wet months", "water used for hydropower"]

    init(adv: GeoAdvCountry, band: Int) {
        self.adv = adv
        self.band = band
        _values = State(initialValue: GeoAdvWaterBudgetTool.startValues(adv))
    }

    static func startValues(_ adv: GeoAdvCountry) -> [String: Double] {
        (adv.tools?.water ?? [:]).mapValues(\.v)
    }

    private var params: [String: GeoAdvParam] { adv.tools?.water ?? [:] }

    private var keys: [String] {
        let all = GeoAdvWaterBudgetTool.order.filter { params[$0] != nil }
            + params.keys.filter { !GeoAdvWaterBudgetTool.order.contains($0) }.sorted()
        return band <= 5 ? all.filter { GeoAdvWaterBudgetTool.b5Keys.contains($0) } : all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(GeoAdvWaterBudgetTool.firstLine).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let title = adv.tools?.waterTitle, !title.isEmpty { Text(title).font(.subheadline).opacity(0.85) }
            ForEach(keys, id: \.self) { key in
                if let p = params[key] { slider(key, p) }
            }
            result
            Button("Reset to start values") { values = GeoAdvWaterBudgetTool.startValues(adv) }
                .buttonStyle(.bordered).tint(.white).frame(minHeight: 44)
            if band >= 7 {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What this model leaves out").font(.subheadline.weight(.semibold))
                    ForEach(GeoAdvWaterBudgetTool.leftOut, id: \.self) { Text("• " + $0).font(.footnote) }
                }
            }
        }
    }

    private func slider(_ key: String, _ p: GeoAdvParam) -> some View {
        let binding = Binding<Double>(
            get: { values[key] ?? p.v },
            set: { values[key] = $0 }
        )
        let name = GeoAdvWaterBudgetTool.names[key] ?? key
        return GeoAdvBox {
            HStack {
                Text(name).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(GeoAdvFormat.smart(binding.wrappedValue)).monospacedDigit()
            }
            Slider(value: binding, in: p.min...max(p.max, p.min + 1e-9))
                .tint(.white)
                .accessibilityLabel(name)
                .accessibilityValue(GeoAdvFormat.smart(binding.wrappedValue))
            Text(p.isFact ? "Starting value is a fact" : "Starting value is an assumption: yours to change")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background((p.isFact ? Color.green : Color.orange).opacity(0.4), in: Capsule())
            if let src = p.src, !src.isEmpty {
                Text(src).font(.caption).opacity(0.8).fixedSize(horizontal: false, vertical: true)
            }
            if p.check { GeoAdvCheckLine() }
        }
    }

    private var result: some View {
        let b = GeoAdvMath.waterBudget(values)
        return GeoAdvBox {
            Text("Each year, in cubic kilometres").font(.subheadline.weight(.semibold))
            Text("Water flowing in: \(GeoAdvFormat.number(b.inflowKm3, digits: 2)) km³")
            Text("Evaporated from the lake: \(GeoAdvFormat.number(b.evapKm3, digits: 2)) km³")
            Text("Used by the locks: \(GeoAdvFormat.number(b.locksKm3, digits: 2)) km³")
            Text("Drinking water: \(GeoAdvFormat.number(b.townKm3, digits: 2)) km³")
            Text("Balance: \(GeoAdvFormat.number(b.balanceKm3, digits: 2)) km³").font(.headline)
            Text("Lake level change it would mean: \(GeoAdvFormat.number(b.lakeCmPerDay, digits: 2)) cm a day"
                 + (b.lakeCmPerDay < 0 ? " (falling)" : b.lakeCmPerDay > 0 ? " (rising)" : ""))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
