import Foundation

// Geography Animals: the bundled data files (spec 4), the child's home country, and numbers in words.
// The app bundle is flat: geo-world.json, geo-world-shapes.json, geo-<iso2>.json and geo-country-template.json
// sit beside the animal pictures. Nothing here asks the internet for anything.

enum GeoLibrary {
    /// geo-world.json: every country, territory and other place, the continents, oceans and UN subregions.
    static let world: GeoWorld? = bundled("geo-world").flatMap(decodeWorld)

    /// geo-world-shapes.json: the seven continents as simple drawings, and the Equator and other lines.
    static let shapes: GeoShapes? = bundled("geo-world-shapes").flatMap(decodeShapes)

    /// The country template, which is also a small, true Panama (used while geo-pa.json is not written).
    static let template: GeoCountry? = bundled("geo-country-template").flatMap(decodeCountry)

    private static let lock = NSLock()
    private static var kept: [String: GeoCountry] = [:]
    private static var missing: Set<String> = []
    /// Held while a country file is read, so the file is only ever read once: a tap that asks for a country the
    /// prewarm is already reading waits for that reading to finish instead of reading the whole file a second time.
    private static let reading = NSLock()

    /// What is already known about a code: the country, or that it has no file. Nil when it has not been read yet.
    private static func known(_ code: String) -> (country: GeoCountry?, settled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let country = kept[code] { return (country, true) }
        return (nil, missing.contains(code))
    }

    /// geo-<iso2>.json, else the template when its iso2 matches; kept in memory once read.
    static func country(_ iso2: String) -> GeoCountry? {
        let code = iso2.lowercased().trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return nil }
        let first = known(code)
        if first.settled { return first.country }

        reading.lock()
        defer { reading.unlock() }
        // Another thread may have read it while this one waited.
        let second = known(code)
        if second.settled { return second.country }

        var found: GeoCountry?
        if let data = bundled("geo-" + code), let country = decodeCountry(data), country.iso2 == code {
            found = country
        } else if let template = GeoLibrary.template, template.iso2 == code {
            found = template
        }
        lock.lock()
        if let found { kept[code] = found } else { missing.insert(code) }
        lock.unlock()
        return found
    }

    /// Reads the world files and every ready country once, so later calls only look them up. Safe from any thread
    /// (the static files are read once by Swift; the country cache is behind the lock).
    static func prewarm() {
        _ = shapes
        for code in world?.ready ?? [] {
            _ = country(code)
            _ = GeoAdvLibrary.country(code)
        }
    }

    // MARK: Decoding (lenient; see GeoModels.swift)

    static func decodeWorld(_ data: Data) -> GeoWorld? {
        guard let world = try? JSONDecoder().decode(GeoWorld.self, from: data), !world.countries.isEmpty else { return nil }
        return world
    }

    static func decodeShapes(_ data: Data) -> GeoShapes? {
        try? JSONDecoder().decode(GeoShapes.self, from: data)
    }

    /// A country file. It needs at least its iso2; every other part may be missing and is then empty.
    static func decodeCountry(_ data: Data) -> GeoCountry? {
        guard let country = try? JSONDecoder().decode(GeoCountry.self, from: data), !country.iso2.isEmpty else { return nil }
        return country
    }

    private static func bundled(_ name: String) -> Data? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: Looking things up

    /// The entry with this two-letter code, in any case.
    static func entry(_ a2: String, in world: GeoWorld) -> GeoWorldEntry? {
        let code = a2.uppercased()
        return world.countries.first { $0.a2 == code }
    }

    static func continent(_ id: String, in world: GeoWorld) -> GeoContinent? {
        world.continents.first { $0.id == id }
    }

    /// The countries (UN members and observer states) of a continent, by UN subregion in the file's order and
    /// by name inside each; then its territories and its other places, by name.
    static func grouped(_ continent: String, in world: GeoWorld)
        -> (subregions: [(GeoSubregion, [GeoWorldEntry])], territories: [GeoWorldEntry], others: [GeoWorldEntry]) {
        let here = world.countries.filter { $0.continent == continent }
        let countries = here.filter(\.isCountry)
        var groups: [(GeoSubregion, [GeoWorldEntry])] = []
        var placed = Set<String>()
        for subregion in world.subregions where subregion.continent == continent {
            let members = sortedByName(countries.filter { $0.subregion == subregion.id })
            guard !members.isEmpty else { continue }
            groups.append((subregion, members))
            placed.formUnion(members.map(\.a2))
        }
        // A country with no known subregion is never hidden.
        let rest = sortedByName(countries.filter { !placed.contains($0.a2) })
        if !rest.isEmpty {
            groups.append((GeoSubregion(id: "", name: "More countries", continent: continent), rest))
        }
        return (groups,
                sortedByName(here.filter { $0.status == "territory" }),
                sortedByName(here.filter { !$0.isCountry && $0.status != "territory" }))
    }

    /// How many countries (UN members and observer states) a continent has.
    static func countryCount(_ continent: String, in world: GeoWorld) -> Int {
        world.countries.filter { $0.continent == continent && $0.isCountry }.count
    }

    /// Entries listed under another continent that also lie partly on this one (Russia, Türkiye and others).
    static func alsoPartly(_ continent: String, in world: GeoWorld) -> [GeoWorldEntry] {
        sortedByName(world.countries.filter { $0.continent != continent && ($0.spans ?? []).contains(continent) })
    }

    static func isReady(_ a2: String, in world: GeoWorld) -> Bool {
        world.ready.contains(a2.lowercased())
    }

    static func sortedByName(_ entries: [GeoWorldEntry]) -> [GeoWorldEntry] {
        entries.sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")) == .orderedAscending }
    }

    /// Other names a device may give for a country, by the two-letter code (lower case, no accents).
    private static let otherNames: [String: String] = [
        "united states": "US", "usa": "US", "u.s.": "US", "u.s.a.": "US", "america": "US",
        "uk": "GB", "u.k.": "GB", "great britain": "GB", "britain": "GB",
        "england": "GB", "scotland": "GB", "wales": "GB", "northern ireland": "GB",
        "turkey": "TR", "czech republic": "CZ", "ivory coast": "CI", "the netherlands": "NL", "holland": "NL",
        "republic of korea": "KR", "korea": "KR", "russian federation": "RU", "viet nam": "VN",
        "the bahamas": "BS", "the gambia": "GM", "burma": "MM", "swaziland": "SZ", "cape verde": "CV",
        "east timor": "TL", "macedonia": "MK", "vatican city": "VA", "congo-kinshasa": "CD", "congo-brazzaville": "CG",
    ]

    /// The child's own country, from the last part of the saved place's region ("California, United States").
    /// Worked out on the device; nothing is sent anywhere.
    static func homeEntry(for place: Place?, in world: GeoWorld) -> GeoWorldEntry? {
        guard let place else { return nil }
        guard let last = place.region.split(separator: ",").last else { return nil }
        let name = fold(String(last))
        guard !name.isEmpty else { return nil }
        if let found = world.countries.first(where: { fold($0.name) == name }) { return found }
        if let code = otherNames[name], let found = entry(code, in: world) { return found }
        if name.count == 2 || name.count == 3 {
            let code = name.uppercased()
            if let found = world.countries.first(where: { $0.a2 == code || $0.a3 == code }) { return found }
        }
        return nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Numbers in words

    /// 4,520,000 -> "about 4.5 million"; 14,200,000 -> "about 14 million"; 165,000,000 -> "about 165 million"; 75,417 -> "about 75,000";
    /// 1,580 -> "about 1,600"; 2.08 -> "about 2"; 0.49 -> "less than 1"; 0 -> "0". Never to the last person.
    static func about(_ n: Double) -> String {
        guard n.isFinite, n > 0 else { return "0" }
        if n < 1 { return "less than 1" }
        if n >= 1e9 { return "about " + oneDecimal(n / 1e9) + " billion" }
        if n >= 1e6 {
            let millions = n / 1e6
            return "about " + (millions >= 10 ? GeoMath.grouped(Int(millions.rounded())) : oneDecimal(millions)) + " million"
        }
        if n < 100 { return "about " + GeoMath.grouped(Int(n.rounded())) }
        return "about " + GeoMath.grouped(Int(GeoMath.twoFigures(n)))
    }

    /// 4.52 -> "4.5"; 3.0 -> "3"; 9.97 -> "10".
    private static func oneDecimal(_ value: Double) -> String {
        let tenths = (value * 10).rounded()
        if tenths.truncatingRemainder(dividingBy: 10) == 0 { return GeoMath.grouped(Int(tenths / 10)) }
        return String(format: "%.1f", tenths / 10)
    }

    /// An area in the child's units: "about 75,000 km²" or "about 29,000 square miles".
    static func area(_ km2: Double, units: Units) -> String {
        guard km2 > 0 else { return "" }
        if units == .imperial { return about(km2 * 0.386102) + " square miles" }
        return about(km2) + " km²"
    }
}
