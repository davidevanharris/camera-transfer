import Foundation

// Geography Animals: every type read from the three kinds of data file (docs/geography-animals-spec.md, 4 and 5.5).
// geo-world.json, geo-world-shapes.json and geo-<iso2>.json (or geo-country-template.json while a country file is
// not written). Property names are the JSON keys. Every reader is lenient: a missing, null or damaged value
// becomes its default, one bad entry in a list is dropped without losing the rest, unknown keys and keys that
// start with "_" are ignored. Nothing here ever throws out of a list or a whole file because of one value.
//
// Each decoder lives in an extension, so every struct keeps its memberwise initializer (handy in tests).

// MARK: - Small JSON helpers

/// A key of any name.
struct GeoKey: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(_ name: String) { stringValue = name }
}

/// Decodes a value, or gives nil when that one value is damaged.
struct GeoLossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

extension KeyedDecodingContainer where K == GeoKey {
    func geoString(_ name: String) -> String? {
        try? decodeIfPresent(String.self, forKey: GeoKey(name))
    }

    func geoDouble(_ name: String) -> Double? {
        guard let value = try? decodeIfPresent(Double.self, forKey: GeoKey(name)), value.isFinite else { return nil }
        return value
    }

    /// A whole number that may be written with a decimal point.
    func geoInt(_ name: String) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: GeoKey(name)) { return value }
        if let value = geoDouble(name), abs(value) < 9e15 { return Int(value.rounded()) }
        return nil
    }

    func geoBool(_ name: String) -> Bool? {
        try? decodeIfPresent(Bool.self, forKey: GeoKey(name))
    }

    func geoValue<T: Decodable>(_ name: String) -> T? {
        (try? decodeIfPresent(T.self, forKey: GeoKey(name))) ?? nil
    }

    /// A list where each damaged entry is dropped; a missing or damaged list is empty.
    func geoList<T: Decodable>(_ name: String) -> [T] {
        let list: [GeoLossy<T>]? = try? decodeIfPresent([GeoLossy<T>].self, forKey: GeoKey(name))
        return (list ?? []).compactMap(\.value)
    }

    func geoStrings(_ name: String) -> [String] {
        geoList(name)
    }
}

// MARK: - Bands on items

/// Items with an optional age-band range (minBand and maxBand default to 1 and 4).
protocol GeoBanded {
    var minBand: Int? { get }
    var maxBand: Int? { get }
}

extension GeoBanded {
    func shows(_ band: GeoBand) -> Bool {
        (minBand ?? 1) <= band.rawValue && band.rawValue <= (maxBand ?? 4)
    }
}

// MARK: - Basic values

/// Text for the four age bands. A band with no text uses the nearest lower band. Also decodes from a bare string.
struct GeoText: Decodable, Equatable {
    var b1: String
    var b2: String?
    var b3: String?
    var b4: String?

    init(b1: String, b2: String? = nil, b3: String? = nil, b4: String? = nil) {
        self.b1 = b1; self.b2 = b2; self.b3 = b3; self.b4 = b4
    }

    /// The band's own text, else the nearest lower band's; "" when there is none.
    func text(_ band: GeoBand) -> String {
        let all = [b1, b2 ?? "", b3 ?? "", b4 ?? ""]
        var index = band.rawValue - 1
        while index >= 0 {
            let value = all[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
            index -= 1
        }
        return ""
    }
}

extension GeoText {
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            self.init(b1: text)
            return
        }
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(b1: c.geoString("b1") ?? "", b2: c.geoString("b2"), b3: c.geoString("b3"), b4: c.geoString("b4"))
    }
}

/// A point, written [lon, lat] in the files (an object {lon, lat} is read too).
struct GeoLonLat: Decodable, Equatable, Hashable {
    var lon: Double
    var lat: Double
}

extension GeoLonLat {
    init(from decoder: Decoder) throws {
        if var list = try? decoder.unkeyedContainer() {
            let lon = try list.decode(Double.self)
            let lat = try list.decode(Double.self)
            guard lon.isFinite, lat.isFinite else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a number"))
            }
            self.init(lon: lon, lat: lat)
            return
        }
        let c = try decoder.container(keyedBy: GeoKey.self)
        guard let lon = c.geoDouble("lon"), let lat = c.geoDouble("lat") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no point"))
        }
        self.init(lon: lon, lat: lat)
    }
}

/// [west, south, east, north] in degrees.
struct GeoBounds: Decodable, Equatable {
    var west: Double
    var south: Double
    var east: Double
    var north: Double

    static let world = GeoBounds(west: -180, south: -90, east: 180, north: 90)
}

extension GeoBounds {
    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        let w = try list.decode(Double.self), s = try list.decode(Double.self)
        let e = try list.decode(Double.self), n = try list.decode(Double.self)
        self.init(west: w, south: s, east: e, north: n)
    }
}

/// Equirectangular, per file: x = (lon - lon0) * k, y = -(lat - lat0) (spec 4.3).
struct GeoProjection: Decodable, Equatable {
    var kind: String = "equirect"
    var lon0: Double = 0
    var lat0: Double = 0
    var k: Double = 1
    var shift360: Bool = false

    static let world = GeoProjection()
}

extension GeoProjection {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let lat0 = c.geoDouble("lat0") ?? 0
        self.init(kind: c.geoString("kind") ?? "equirect",
                  lon0: c.geoDouble("lon0") ?? 0,
                  lat0: lat0,
                  k: c.geoDouble("k") ?? cos(lat0 * .pi / 180),
                  shift360: c.geoBool("shift360") ?? false)
    }
}

// MARK: - world.json

struct GeoWorld: Decodable, Equatable {
    var version: Int = 0
    var src: String?
    var year: Int?
    var srcNote: String?
    var continents: [GeoContinent] = []
    var continentsSrc: String?
    var oceans: [GeoOcean] = []
    var oceansSrc: String?
    var subregions: [GeoSubregion] = []
    var ready: [String] = []
    var countries: [GeoWorldEntry] = []
}

extension GeoWorld {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(version: c.geoInt("version") ?? 0, src: c.geoString("src"), year: c.geoInt("year"),
                  srcNote: c.geoString("srcNote"),
                  continents: c.geoList("continents").filter { (item: GeoContinent) in !item.id.isEmpty },
                  continentsSrc: c.geoString("continentsSrc"),
                  oceans: c.geoList("oceans").filter { (item: GeoOcean) in !item.id.isEmpty },
                  oceansSrc: c.geoString("oceansSrc"),
                  subregions: c.geoList("subregions").filter { (item: GeoSubregion) in !item.id.isEmpty },
                  ready: c.geoStrings("ready").map { $0.lowercased() },
                  countries: c.geoList("countries").filter { (item: GeoWorldEntry) in !item.a2.isEmpty })
    }
}

struct GeoContinent: Decodable, Equatable {
    var id: String = ""
    var name: String = ""
    var area: Double = 0
    var labelAt: GeoLonLat = GeoLonLat(lon: 0, lat: 0)
}

extension GeoContinent {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", area: c.geoDouble("area") ?? 0,
                  labelAt: c.geoValue("labelAt") ?? GeoLonLat(lon: 0, lat: 0))
    }
}

struct GeoOcean: Decodable, Equatable {
    var id: String = ""
    var name: String = ""
    var area: Double = 0
    var labelAt: GeoLonLat = GeoLonLat(lon: 0, lat: 0)
}

extension GeoOcean {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", area: c.geoDouble("area") ?? 0,
                  labelAt: c.geoValue("labelAt") ?? GeoLonLat(lon: 0, lat: 0))
    }
}

struct GeoSubregion: Decodable, Equatable {
    var id: String = ""
    var name: String = ""
    var continent: String = ""
}

extension GeoSubregion {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", continent: c.geoString("continent") ?? "")
    }
}

struct GeoCurrency: Decodable, Equatable {
    var code: String = ""
    var name: String = ""
}

extension GeoCurrency {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(code: c.geoString("code") ?? "", name: c.geoString("name") ?? "")
    }
}

/// One of the 250 entries: a country, an observer state, another place or a territory.
struct GeoWorldEntry: Decodable, Equatable, Identifiable {
    var a2: String = ""
    var a3: String = ""
    var name: String = ""
    var capital: String?
    var lat: Double = 0
    var lon: Double = 0
    var pointIs: String = "capital"
    var continent: String = ""
    var subregion: String?
    var area: Double = 0
    var pop: Int = 0
    var popYear: Int = 0
    var languages: [String] = []
    var currency: GeoCurrency?
    var status: String = ""
    var of: String?
    var spans: [String]?
    var capitalNote: String?
    var languageNote: String?
    var note: String?

    var id: String { a2 }
    /// "Country" means a UN member or observer state (spec 4.1).
    var isCountry: Bool { status == "un-member" || status == "un-observer" }
    var point: GeoLonLat { GeoLonLat(lon: lon, lat: lat) }
}

extension GeoWorldEntry {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let spans = c.geoStrings("spans")
        self.init(a2: (c.geoString("a2") ?? "").uppercased(), a3: (c.geoString("a3") ?? "").uppercased(),
                  name: c.geoString("name") ?? "", capital: c.geoString("capital"),
                  lat: c.geoDouble("lat") ?? 0, lon: c.geoDouble("lon") ?? 0,
                  pointIs: c.geoString("pointIs") ?? "capital", continent: c.geoString("continent") ?? "",
                  subregion: c.geoString("subregion"), area: c.geoDouble("area") ?? 0,
                  pop: c.geoInt("pop") ?? 0, popYear: c.geoInt("popYear") ?? 0,
                  languages: c.geoStrings("languages"), currency: c.geoValue("currency"),
                  status: c.geoString("status") ?? "", of: c.geoString("of")?.uppercased(),
                  spans: spans.isEmpty ? nil : spans,
                  capitalNote: c.geoString("capitalNote"), languageNote: c.geoString("languageNote"),
                  note: c.geoString("note"))
    }
}

// MARK: - world-shapes.json

struct GeoShapes: Decodable, Equatable {
    var projection: GeoProjection = .world
    var bounds: GeoBounds = .world
    var lines: [GeoShapeLine] = []
    var continents: [GeoContinentShape] = []
    var src: String?
}

extension GeoShapes {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(projection: c.geoValue("projection") ?? .world, bounds: c.geoValue("bounds") ?? .world,
                  lines: c.geoList("lines"), continents: c.geoList("continents"), src: c.geoString("src"))
    }
}

/// A line of latitude (Equator, tropics, polar circles) or longitude (Prime Meridian).
struct GeoShapeLine: Decodable, Equatable {
    var id: String = ""
    var name: String = ""
    var lat: Double?
    var lon: Double?
}

extension GeoShapeLine {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", lat: c.geoDouble("lat"), lon: c.geoDouble("lon"))
    }
}

struct GeoContinentShape: Decodable, Equatable {
    var id: String = ""
    var polys: [[GeoLonLat]] = []
}

extension GeoContinentShape {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let rings: [GeoLossy<GeoRing>]? = try? c.decodeIfPresent([GeoLossy<GeoRing>].self, forKey: GeoKey("polys"))
        self.init(id: c.geoString("id") ?? "", polys: (rings ?? []).compactMap { $0.value?.points }.filter { $0.count >= 3 })
    }
}

/// A list of points where a damaged point is dropped (used for every polygon and line).
struct GeoRing: Decodable, Equatable {
    var points: [GeoLonLat] = []
}

extension GeoRing {
    init(from decoder: Decoder) throws {
        let list = try decoder.singleValueContainer().decode([GeoLossy<GeoLonLat>].self)
        self.init(points: list.compactMap(\.value))
    }
}

private extension KeyedDecodingContainer where K == GeoKey {
    /// A list of [lon, lat] points; nil when the key is missing or null.
    func geoPoints(_ name: String) -> [GeoLonLat]? {
        let ring: GeoRing? = geoValue(name)
        return ring?.points
    }

    func geoRings(_ name: String) -> [[GeoLonLat]] {
        let rings: [GeoLossy<GeoRing>]? = try? decodeIfPresent([GeoLossy<GeoRing>].self, forKey: GeoKey(name))
        return (rings ?? []).compactMap { $0.value?.points }
    }
}

// MARK: - A country file (countries/<iso2>.json, or the template)

struct GeoCountry: Decodable, Equatable, Identifiable {
    var format: Int = 0
    var template: Bool = false
    var iso2: String = ""
    var iso3: String = ""
    var name: String = ""
    var nameLocal: String?
    var nameLocalLang: String?
    var continent: String?
    var subregion: String?
    var src: String?
    var stats: GeoStats?
    var map: GeoCountryMap = GeoCountryMap()
    var parts: GeoParts = GeoParts()
    var journeys: [GeoJourney] = []
    var compare: GeoCompare?
    var quiz: [String: [GeoQuizItem]] = [:]
    var stamp: GeoStamp?

    var id: String { iso2 }
}

extension GeoCountry {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        var quiz: [String: [GeoQuizItem]] = [:]
        if let box = try? c.nestedContainer(keyedBy: GeoKey.self, forKey: GeoKey("quiz")) {
            for key in box.allKeys where !key.stringValue.hasPrefix("_") {
                let items: [GeoQuizItem] = box.geoList(key.stringValue)
                quiz[key.stringValue] = items.filter { !$0.id.isEmpty }
            }
        }
        self.init(format: c.geoInt("format") ?? 0, template: c.geoBool("template") ?? false,
                  iso2: (c.geoString("iso2") ?? "").lowercased(), iso3: (c.geoString("iso3") ?? "").uppercased(),
                  name: c.geoString("name") ?? "", nameLocal: c.geoString("nameLocal"),
                  nameLocalLang: c.geoString("nameLocalLang"), continent: c.geoString("continent"),
                  subregion: c.geoString("subregion"), src: c.geoString("src"), stats: c.geoValue("stats"),
                  map: c.geoValue("map") ?? GeoCountryMap(), parts: c.geoValue("parts") ?? GeoParts(),
                  journeys: c.geoList("journeys"), compare: c.geoValue("compare"), quiz: quiz,
                  stamp: c.geoValue("stamp"))
    }
}

struct GeoCountryMap: Decodable, Equatable {
    var projection: GeoProjection = .world
    var bounds: GeoBounds = .world
    var outline: [[GeoLonLat]] = []
    var islands: [GeoIsland] = []
    var neighbours: [GeoNeighbour] = []
    var seas: [GeoSea] = []
    var regions: [GeoRegion] = []
    var places: [GeoPlace] = []
    var lines: [GeoLine] = []
    var areas: [GeoArea] = []
    var habitats: [GeoHabitat] = []
}

extension GeoCountryMap {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(projection: c.geoValue("projection") ?? .world, bounds: c.geoValue("bounds") ?? .world,
                  outline: c.geoRings("outline").filter { $0.count >= 3 },
                  islands: c.geoList("islands"), neighbours: c.geoList("neighbours"), seas: c.geoList("seas"),
                  regions: c.geoList("regions").filter { (item: GeoRegion) in !item.id.isEmpty },
                  places: c.geoList("places").filter { (item: GeoPlace) in !item.id.isEmpty },
                  lines: c.geoList("lines").filter { (item: GeoLine) in !item.id.isEmpty },
                  areas: c.geoList("areas").filter { (item: GeoArea) in !item.id.isEmpty },
                  habitats: c.geoList("habitats").filter { (item: GeoHabitat) in !item.id.isEmpty })
    }
}

struct GeoIsland: Decodable, Equatable {
    var id: String = ""
    var name: String = ""
    var poly: [GeoLonLat] = []
}

extension GeoIsland {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", poly: c.geoPoints("poly") ?? [])
    }
}

struct GeoNeighbour: Decodable, Equatable {
    var a2: String = ""
    var name: String = ""
    var labelAt: GeoLonLat = GeoLonLat(lon: 0, lat: 0)
}

extension GeoNeighbour {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(a2: (c.geoString("a2") ?? "").uppercased(), name: c.geoString("name") ?? "",
                  labelAt: c.geoValue("labelAt") ?? GeoLonLat(lon: 0, lat: 0))
    }
}

struct GeoSea: Decodable, Equatable, GeoBanded {
    var id: String = ""
    var name: String = ""
    var labelAt: GeoLonLat = GeoLonLat(lon: 0, lat: 0)
    var minBand: Int?
    var maxBand: Int?
}

extension GeoSea {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "",
                  labelAt: c.geoValue("labelAt") ?? GeoLonLat(lon: 0, lat: 0),
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"))
    }
}

struct GeoRegion: Decodable, Equatable, Identifiable {
    var id: String = ""
    var name: String = ""
    var kind: String = ""
    var capital: String?
    var labelAt: GeoLonLat = GeoLonLat(lon: 0, lat: 0)
    var poly: [GeoLonLat]?
    var text: GeoText?
    var src: String?
}

extension GeoRegion {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let poly = c.geoPoints("poly")
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", kind: c.geoString("kind") ?? "",
                  capital: c.geoString("capital"), labelAt: c.geoValue("labelAt") ?? GeoLonLat(lon: 0, lat: 0),
                  poly: (poly?.count ?? 0) >= 3 ? poly : nil, text: c.geoValue("text"), src: c.geoString("src"))
    }
}

struct GeoPlace: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var name: String = ""
    var kind: String = ""
    var lat: Double = 0
    var lon: Double = 0
    var minBand: Int?
    var maxBand: Int?
    var text: GeoText?
    var animal: String?
    var src: String?

    var at: GeoLonLat { GeoLonLat(lon: lon, lat: lat) }
}

extension GeoPlace {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", kind: c.geoString("kind") ?? "",
                  lat: c.geoDouble("lat") ?? 0, lon: c.geoDouble("lon") ?? 0,
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"), text: c.geoValue("text"),
                  animal: c.geoString("animal"), src: c.geoString("src"))
    }
}

struct GeoLine: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var name: String = ""
    var kind: String = ""
    var points: [GeoLonLat] = []
    var minBand: Int?
    var maxBand: Int?
    var text: GeoText?
    var src: String?
}

extension GeoLine {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", kind: c.geoString("kind") ?? "",
                  points: c.geoPoints("points") ?? [], minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"),
                  text: c.geoValue("text"), src: c.geoString("src"))
    }
}

struct GeoArea: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var name: String = ""
    var kind: String = ""
    var poly: [GeoLonLat] = []
    var minBand: Int?
    var maxBand: Int?
    var src: String?
}

extension GeoArea {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", kind: c.geoString("kind") ?? "",
                  poly: c.geoPoints("poly") ?? [], minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"),
                  src: c.geoString("src"))
    }
}

struct GeoHabitat: Decodable, Equatable, Identifiable {
    var id: String = ""
    var name: String = ""
    var at: GeoLonLat = GeoLonLat(lon: 0, lat: 0)
    var text: GeoText?
    var landscape: String?
    var src: String?
}

extension GeoHabitat {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "",
                  at: c.geoValue("at") ?? GeoLonLat(lon: 0, lat: 0), text: c.geoValue("text"),
                  landscape: c.geoString("landscape"), src: c.geoString("src"))
    }
}

// MARK: - Facts and parts

/// Fact = { id, text: T, minBand?, maxBand?, place?, pic?, src }
struct GeoFact: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var text: GeoText = GeoText(b1: "")
    var minBand: Int?
    var maxBand: Int?
    var place: String?
    var pic: String?
    var src: String?
}

extension GeoFact {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", text: c.geoValue("text") ?? GeoText(b1: ""),
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"), place: c.geoString("place"),
                  pic: c.geoString("pic"), src: c.geoString("src"))
    }
}

private extension KeyedDecodingContainer where K == GeoKey {
    /// Facts with an id and some text; others are dropped.
    func geoFacts(_ name: String = "facts") -> [GeoFact] {
        let facts: [GeoFact] = geoList(name)
        return facts.filter { !$0.id.isEmpty && !$0.text.text(.b4).isEmpty }
    }
}

/// The ten parts of a country page. `where` is a Swift keyword, so that part is `where_` (JSON key "where").
/// The Map part has no object of its own: it is drawn from `map`.
struct GeoParts: Decodable, Equatable {
    var where_: GeoWherePart?
    var land: GeoLandPart?
    var climate: GeoClimatePart?
    var animals: GeoAnimalsPart?
    var people: GeoFactsPart?
    var landuse: GeoFactsPart?
    var history: GeoHistoryPart?
    var flag: GeoFlag?
    var words: GeoWordsPart?
}

extension GeoParts {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(where_: c.geoValue("where"), land: c.geoValue("land"), climate: c.geoValue("climate"),
                  animals: c.geoValue("animals"), people: c.geoValue("people"), landuse: c.geoValue("landuse"),
                  history: c.geoValue("history"), flag: c.geoValue("flag"), words: c.geoValue("words"))
    }
}

struct GeoFactsPart: Decodable, Equatable {
    var title: String?
    var facts: [GeoFact] = []
}

extension GeoFactsPart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(title: c.geoString("title"), facts: c.geoFacts())
    }
}

struct GeoWherePart: Decodable, Equatable {
    var title: String?
    var facts: [GeoFact] = []
    var locator: GeoLocator?
}

extension GeoWherePart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(title: c.geoString("title"), facts: c.geoFacts(), locator: c.geoValue("locator"))
    }
}

struct GeoLocator: Decodable, Equatable {
    var lon: Double = 0
    var lat: Double = 0
    /// The continent id to light in the second step.
    var zoom: String = ""
}

extension GeoLocator {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(lon: c.geoDouble("lon") ?? 0, lat: c.geoDouble("lat") ?? 0, zoom: c.geoString("zoom") ?? "")
    }
}

struct GeoLandPart: Decodable, Equatable {
    var title: String?
    var facts: [GeoFact] = []
    var words: [GeoGlossWord] = []
}

extension GeoLandPart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let words: [GeoGlossWord] = c.geoList("words")
        self.init(title: c.geoString("title"), facts: c.geoFacts(),
                  words: words.filter { !$0.word.isEmpty && !$0.means.isEmpty })
    }
}

/// A glossary word: dotted and tap-to-explain from band 3.
struct GeoGlossWord: Decodable, Equatable, GeoBanded {
    var word: String = ""
    var means: String = ""
    var minBand: Int?
    var maxBand: Int?
    var src: String?
}

extension GeoGlossWord {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(word: c.geoString("word") ?? "", means: c.geoString("means") ?? "",
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"), src: c.geoString("src"))
    }
}

struct GeoClimatePart: Decodable, Equatable {
    var title: String?
    var liveAt: GeoLivePoint?
    var facts: [GeoFact] = []
    var seasons: [GeoSeason] = []
    var months: GeoMonths?
}

extension GeoClimatePart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let seasons: [GeoSeason] = c.geoList("seasons")
        self.init(title: c.geoString("title"), liveAt: c.geoValue("liveAt"), facts: c.geoFacts(),
                  seasons: seasons.filter { !$0.id.isEmpty }, months: c.geoValue("months"))
    }
}

struct GeoLivePoint: Decodable, Equatable {
    var name: String = ""
    var lat: Double = 0
    var lon: Double = 0
}

extension GeoLivePoint {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        guard let lat = c.geoDouble("lat"), let lon = c.geoDouble("lon"), abs(lat) <= 90, abs(lon) <= 360 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no point"))
        }
        self.init(name: c.geoString("name") ?? "", lat: lat, lon: lon)
    }
}

struct GeoSeason: Decodable, Equatable {
    var id: String = ""
    var name: String = ""
    /// Month numbers 1 to 12.
    var months: [Int] = []
    var text: GeoText?
    var src: String?
}

extension GeoSeason {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let months: [Int] = c.geoList("months")
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "",
                  months: months.filter { (1...12).contains($0) }, text: c.geoValue("text"), src: c.geoString("src"))
    }
}

/// Twelve monthly values, January first. A list that is not twelve numbers long is read as empty.
struct GeoMonths: Decodable, Equatable {
    var place: String?
    var tempC: [Double] = []
    var rainMm: [Double] = []
    var check: Bool = false
    var src: String?
}

extension GeoMonths {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let temp: [Double] = c.geoList("tempC"), rain: [Double] = c.geoList("rainMm")
        self.init(place: c.geoString("place"), tempC: temp.count == 12 ? temp : [],
                  rainMm: rain.count == 12 ? rain : [], check: c.geoBool("check") ?? false, src: c.geoString("src"))
    }
}

struct GeoAnimalsPart: Decodable, Equatable {
    var title: String?
    var intro: GeoText?
    var list: [GeoAnimalEntry] = []
}

extension GeoAnimalsPart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let list: [GeoAnimalEntry] = c.geoList("list")
        self.init(title: c.geoString("title"), intro: c.geoValue("intro"), list: list.filter { !$0.animal.isEmpty })
    }
}

struct GeoAnimalEntry: Decodable, Equatable {
    /// An animal id from animals.json.
    var animal: String = ""
    var habitat: String?
    var place: String?
    var text: GeoText?
    var src: String?
}

extension GeoAnimalEntry {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(animal: c.geoString("animal") ?? "", habitat: c.geoString("habitat"), place: c.geoString("place"),
                  text: c.geoValue("text"), src: c.geoString("src"))
    }
}

struct GeoHistoryPart: Decodable, Equatable {
    var title: String?
    var steps: [GeoHistoryStep] = []
}

extension GeoHistoryPart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let steps: [GeoHistoryStep] = c.geoList("steps")
        self.init(title: c.geoString("title"), steps: steps.filter { !$0.id.isEmpty && !$0.text.text(.b4).isEmpty })
    }
}

struct GeoHistoryStep: Decodable, Equatable, Identifiable {
    var id: String = ""
    var when: String?
    var year: Int?
    var text: GeoText = GeoText(b1: "")
    var src: String?
}

extension GeoHistoryStep {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", when: c.geoString("when"), year: c.geoInt("year"),
                  text: c.geoValue("text") ?? GeoText(b1: ""), src: c.geoString("src"))
    }
}

/// A flag drawn in code. Units: ratio[0] wide and ratio[1] tall, x to the right, y down (spec 4.2).
struct GeoFlag: Decodable, Equatable {
    var title: String?
    var ratio: [Double] = [3, 2]
    /// Colour name to "#rrggbb".
    var colors: [String: String] = [:]
    var shapes: [GeoFlagShape] = []
    var facts: [GeoFact] = []
}

extension GeoFlag {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let ratio: [Double] = c.geoList("ratio")
        let colors: [String: String] = c.geoValue("colors") ?? [:]
        let shapes: [GeoFlagShape] = c.geoList("shapes")
        let facts: [GeoFact] = c.geoList("facts")
        self.init(title: c.geoString("title"),
                  ratio: ratio.count == 2 && ratio[0] > 0 && ratio[1] > 0 ? ratio : [3, 2],
                  colors: colors.filter { !$0.key.hasPrefix("_") },
                  shapes: shapes.filter { !$0.id.isEmpty && !$0.t.isEmpty },
                  facts: facts.filter { !$0.id.isEmpty && !$0.text.text(.b4).isEmpty })
    }
}

struct GeoFlagShape: Decodable, Equatable, Identifiable {
    var id: String = ""
    /// "rect", "star", "circle" or "poly".
    var t: String = ""
    /// A colour name from GeoFlag.colors.
    var fill: String = ""
    var paint: Bool = false
    var label: String?
    var x: Double?
    var y: Double?
    var w: Double?
    var h: Double?
    var cx: Double?
    var cy: Double?
    var r: Double?
    var points: Int?
    var pts: [[Double]]?
}

extension GeoFlagShape {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let pts: [[Double]] = c.geoList("pts")
        self.init(id: c.geoString("id") ?? "", t: c.geoString("t") ?? "", fill: c.geoString("fill") ?? "",
                  paint: c.geoBool("paint") ?? false, label: c.geoString("label"),
                  x: c.geoDouble("x"), y: c.geoDouble("y"), w: c.geoDouble("w"), h: c.geoDouble("h"),
                  cx: c.geoDouble("cx"), cy: c.geoDouble("cy"), r: c.geoDouble("r"), points: c.geoInt("points"),
                  pts: pts.isEmpty ? nil : pts.filter { $0.count >= 2 })
    }
}

struct GeoWordsPart: Decodable, Equatable {
    var title: String?
    var languages: [GeoWordLanguage] = []
}

extension GeoWordsPart {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let languages: [GeoWordLanguage] = c.geoList("languages")
        self.init(title: c.geoString("title"), languages: languages.filter { !$0.code.isEmpty })
    }
}

struct GeoWordLanguage: Decodable, Equatable {
    var code: String = ""
    var name: String = ""
    var inLanguageAnimals: Bool = false
    var items: [GeoWordItem] = []
}

extension GeoWordLanguage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let items: [GeoWordItem] = c.geoList("items")
        self.init(code: c.geoString("code") ?? "", name: c.geoString("name") ?? "",
                  inLanguageAnimals: c.geoBool("inLanguageAnimals") ?? false,
                  items: items.filter { !$0.id.isEmpty && !$0.t.isEmpty })
    }
}

struct GeoWordItem: Decodable, Equatable, Identifiable {
    var id: String = ""
    /// The word in its own language.
    var t: String = ""
    var en: String = ""
    /// A sound guide for English readers.
    var say: String?
    var tr: String?
    var src: String?
}

extension GeoWordItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", t: c.geoString("t") ?? "", en: c.geoString("en") ?? "",
                  say: c.geoString("say"), tr: c.geoString("tr"), src: c.geoString("src"))
    }
}

// MARK: - Journeys, comparisons, quiz, stamp

struct GeoJourney: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var title: String = ""
    var vehicle: String = "ship"
    var minBand: Int?
    var maxBand: Int?
    var intro: GeoText?
    var path: [GeoLonLat] = []
    var stops: [GeoStop] = []
}

extension GeoJourney {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let path = c.geoPoints("path") ?? []
        let stops: [GeoStop] = c.geoList("stops")
        self.init(id: c.geoString("id") ?? "", title: c.geoString("title") ?? "", vehicle: c.geoString("vehicle") ?? "ship",
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"), intro: c.geoValue("intro"), path: path,
                  // A stop must point into the path.
                  stops: stops.filter { !$0.id.isEmpty && $0.at >= 0 && $0.at < path.count })
    }
}

struct GeoStop: Decodable, Equatable, Identifiable {
    var id: String = ""
    var name: String = ""
    /// "sea", "lock", "lake", "cut", "bridge", "port" or "town".
    var kind: String = ""
    /// An index into the journey's path.
    var at: Int = 0
    var steps: Int?
    /// Water level in metres.
    var level: Double?
    var text: GeoText?
    var src: String?
}

extension GeoStop {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", name: c.geoString("name") ?? "", kind: c.geoString("kind") ?? "",
                  at: c.geoInt("at") ?? -1, steps: c.geoInt("steps"), level: c.geoDouble("level"),
                  text: c.geoValue("text"), src: c.geoString("src"))
    }
}

struct GeoCompare: Decodable, Equatable {
    /// a2 codes of the countries to compare with.
    var with: [String] = []
}

extension GeoCompare {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(with: c.geoStrings("with").map { $0.uppercased() })
    }
}

/// The right answer of a quiz item: a choice id, or a month 1 to 12.
enum GeoQuizAnswer: Decodable, Equatable {
    case choice(String)
    case month(Int)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let month = try? c.decode(Int.self) { self = .month(month); return }
        // In range before Int(): Int(1e20) would stop the app. No month is outside 1...12 anyway.
        if let number = try? c.decode(Double.self), number.isFinite, number == number.rounded(), abs(number) < 1e9 {
            self = .month(Int(number)); return
        }
        self = .choice(try c.decode(String.self))
    }
}

struct GeoQuizTarget: Decodable, Equatable {
    /// "places" or "regions".
    var layer: String = ""
    var id: String = ""
}

extension GeoQuizTarget {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(layer: c.geoString("layer") ?? "", id: c.geoString("id") ?? "")
    }
}

struct GeoQuizChoice: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var text: GeoText?
    var pic: String?
    var minBand: Int?
    var maxBand: Int?
}

extension GeoQuizChoice {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(id: c.geoString("id") ?? "", text: c.geoValue("text"), pic: c.geoString("pic"),
                  minBand: c.geoInt("minBand"), maxBand: c.geoInt("maxBand"))
    }
}

/// A gentle quiz item: kind "choice", "find" or "month".
struct GeoQuizItem: Decodable, Equatable, Identifiable, GeoBanded {
    var id: String = ""
    var kind: String = ""
    var minBand: Int?
    var maxBand: Int?
    var q: GeoText = GeoText(b1: "")
    var choices: [GeoQuizChoice] = []
    var answer: GeoQuizAnswer?
    var target: GeoQuizTarget?
    var why: GeoText?
    var src: String?
}

extension GeoQuizItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        let choices: [GeoQuizChoice] = c.geoList("choices")
        self.init(id: c.geoString("id") ?? "", kind: c.geoString("kind") ?? "", minBand: c.geoInt("minBand"),
                  maxBand: c.geoInt("maxBand"), q: c.geoValue("q") ?? GeoText(b1: ""),
                  choices: choices.filter { !$0.id.isEmpty }, answer: c.geoValue("answer"),
                  target: c.geoValue("target"), why: c.geoValue("why"), src: c.geoString("src"))
    }
}

struct GeoStamp: Decodable, Equatable {
    var title: String?
    /// A <pic>: "animal:<id>:<cell>", "land:<id>" or "emoji:<one emoji>".
    var pic: String?
    /// How many different parts must be explored for the stamp.
    var need: Int = 5
    var line: GeoText?
}

extension GeoStamp {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(title: c.geoString("title"), pic: c.geoString("pic"), need: max(1, c.geoInt("need") ?? 5),
                  line: c.geoValue("line"))
    }
}

// MARK: - Stats

struct GeoStats: Decodable, Equatable {
    var area: GeoStatArea?
    var pop: GeoStatPop?
    var capital: GeoStatCapital?
    var highest: GeoStatHighest?
    var coastKm: Double?
    var currency: GeoStatCurrency?
    var languages: [String] = []
}

extension GeoStats {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(area: c.geoValue("area"), pop: c.geoValue("pop"), capital: c.geoValue("capital"),
                  highest: c.geoValue("highest"), coastKm: c.geoDouble("coastKm"), currency: c.geoValue("currency"),
                  languages: c.geoStrings("languages"))
    }
}

struct GeoStatArea: Decodable, Equatable {
    var km2: Double?
    var src: String?
}

extension GeoStatArea {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(km2: c.geoDouble("km2"), src: c.geoString("src"))
    }
}

struct GeoStatPop: Decodable, Equatable {
    var n: Int?
    var year: Int?
    var src: String?
}

extension GeoStatPop {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(n: c.geoInt("n"), year: c.geoInt("year"), src: c.geoString("src"))
    }
}

struct GeoStatCapital: Decodable, Equatable {
    var name: String = ""
    var lat: Double?
    var lon: Double?
    var src: String?
}

extension GeoStatCapital {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(name: c.geoString("name") ?? "", lat: c.geoDouble("lat"), lon: c.geoDouble("lon"), src: c.geoString("src"))
    }
}

struct GeoStatHighest: Decodable, Equatable {
    var name: String = ""
    var m: Double?
    var src: String?
}

extension GeoStatHighest {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(name: c.geoString("name") ?? "", m: c.geoDouble("m"), src: c.geoString("src"))
    }
}

struct GeoStatCurrency: Decodable, Equatable {
    var text: String = ""
    var src: String?
}

extension GeoStatCurrency {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: GeoKey.self)
        self.init(text: c.geoString("text") ?? "", src: c.geoString("src"))
    }
}
