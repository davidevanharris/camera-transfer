import XCTest
import CoreGraphics
@testable import WeatherFrog

/// Geography Animals: the bundled data files, the lenient readers, the library and the arithmetic
/// (docs/geography-animals-spec.md 4, 5.5 and 5.7).
final class GeoDataTests: XCTestCase {

    // MARK: The three bundled files

    func testWorldFileReadsWithEveryEntry() throws {
        let world = try XCTUnwrap(GeoLibrary.world, "geo-world.json should be in the app and readable")
        XCTAssertEqual(world.countries.count, 250)
        let byStatus = Dictionary(grouping: world.countries, by: \.status).mapValues(\.count)
        XCTAssertEqual(byStatus["un-member"], 193)
        XCTAssertEqual(byStatus["un-observer"], 2)
        XCTAssertEqual(byStatus["other"], 6)
        XCTAssertEqual(byStatus["territory"], 49)
        XCTAssertEqual(world.continents.count, 7)
        XCTAssertEqual(world.oceans.count, 5)
        XCTAssertEqual(world.subregions.count, 22)
        XCTAssertTrue(world.ready.contains("pa"))

        let members = world.countries.filter { $0.status == "un-member" }
        let perContinent = Dictionary(grouping: members, by: \.continent).mapValues(\.count)
        XCTAssertEqual(perContinent, ["africa": 54, "asia": 47, "europe": 43, "north-america": 23, "oceania": 14, "south-america": 12])
    }

    func testWorldEntriesAreConsistent() throws {
        let world = try XCTUnwrap(GeoLibrary.world)
        XCTAssertEqual(Set(world.countries.map(\.a2)).count, 250, "no repeated a2")
        XCTAssertEqual(Set(world.countries.map(\.a3)).count, 250, "no repeated a3")
        XCTAssertEqual(Set(world.countries.map(\.name)).count, 250, "no repeated name")
        let continents = Set(world.continents.map(\.id))
        let subregions = Dictionary(uniqueKeysWithValues: world.subregions.map { ($0.id, $0.continent) })
        for entry in world.countries {
            XCTAssertTrue((-90...90).contains(entry.lat), entry.a2)
            XCTAssertTrue((-180...180).contains(entry.lon), entry.a2)
            XCTAssertTrue(continents.contains(entry.continent), entry.a2)
            if let sub = entry.subregion {
                XCTAssertEqual(subregions[sub], entry.continent, "\(entry.a2): subregion \(sub) is on another continent")
            }
            if let of = entry.of {
                XCTAssertNotNil(GeoLibrary.entry(of, in: world), "\(entry.a2): of \(of) is not in the list")
            }
            if entry.status == "territory" { XCTAssertNotNil(entry.of, "\(entry.a2): a territory says what it belongs with") }
        }
        for code in world.ready {
            XCTAssertNotNil(GeoLibrary.country(code), "ready country \(code) has no file and no template")
        }
    }

    func testShapesFileReads() throws {
        let shapes = try XCTUnwrap(GeoLibrary.shapes)
        XCTAssertEqual(shapes.continents.count, 7)
        XCTAssertEqual(shapes.bounds, .world)
        XCTAssertEqual(shapes.projection.k, 1)
        XCTAssertTrue(shapes.lines.contains { $0.id == "equator" && $0.lat == 0 })
        for continent in shapes.continents {
            XCTAssertFalse(continent.polys.isEmpty, continent.id)
            XCTAssertTrue(continent.polys.allSatisfy { $0.count >= 3 }, continent.id)
        }
    }

    func testTemplateIsASmallPanama() throws {
        let template = try XCTUnwrap(GeoLibrary.template)
        XCTAssertEqual(template.format, 1)
        XCTAssertTrue(template.template)
        XCTAssertEqual(template.iso2, "pa")
        XCTAssertEqual(template.name, "Panama")
        XCTAssertFalse(template.map.outline.isEmpty)
        XCTAssertGreaterThan(template.map.projection.k, 0.9)
        XCTAssertEqual(template.parts.flag?.shapes.count, 6)
        XCTAssertEqual(template.parts.flag?.ratio, [3, 2])
        XCTAssertEqual(template.parts.where_?.locator?.zoom, "north-america")
        XCTAssertEqual(template.stamp?.need, 5)
        XCTAssertFalse(template.journeys.isEmpty)
        // Panama (from its own file, or the template while that is not written) is found by either case.
        XCTAssertEqual(GeoLibrary.country("PA")?.iso2, "pa")
        XCTAssertNil(GeoLibrary.country("zz"))
    }

    /// Every fact in the country files carries a source, and every animal and landscape is one the app has.
    func testCountryFactsHaveSourcesAndKnownAnimals() throws {
        let country = try XCTUnwrap(GeoLibrary.country("pa"))
        var facts: [GeoFact] = []
        facts += country.parts.where_?.facts ?? []
        facts += country.parts.land?.facts ?? []
        facts += country.parts.climate?.facts ?? []
        facts += country.parts.people?.facts ?? []
        facts += country.parts.landuse?.facts ?? []
        facts += country.parts.flag?.facts ?? []
        for fact in facts {
            XCTAssertFalse((fact.src ?? "").isEmpty, "fact \(fact.id) has no src")
            XCTAssertFalse(fact.text.b1.isEmpty, "fact \(fact.id) has no b1 text")
        }
        for step in country.parts.history?.steps ?? [] { XCTAssertFalse((step.src ?? "").isEmpty, step.id) }
        for place in country.map.places where place.text != nil { XCTAssertFalse((place.src ?? "").isEmpty, place.id) }
        let animals = Set(AnimalLibrary.all.map(\.id))
        let landscapes = Set(AnimalLibrary.landscapes.map(\.id))
        for entry in country.parts.animals?.list ?? [] {
            XCTAssertTrue(animals.contains(entry.animal), "unknown animal \(entry.animal)")
            XCTAssertFalse((entry.src ?? "").isEmpty, entry.animal)
        }
        for habitat in country.map.habitats {
            if let land = habitat.landscape { XCTAssertTrue(landscapes.contains(land), "unknown landscape \(land)") }
        }
        for place in country.map.places {
            if let animal = place.animal { XCTAssertTrue(animals.contains(animal), "unknown animal \(animal)") }
        }
    }

    // MARK: Lenient reading

    func testACountryFileWithMissingKeysStillReads() throws {
        let data = Data(#"{"iso2":"XX","name":"Somewhere","_note":"ignored","parts":{"where":{"facts":[{"id":"a","text":"One line."},{"id":"b"},42]}},"map":{"outline":[[[0,0],[1,0],"bad",[1,1]]],"places":[{"id":"p","lat":"x","lon":3}]},"quiz":{"where":[{"id":"q","kind":"month","answer":10,"q":{"b1":"When?"}},{"oops":true}]},"stamp":{"need":0},"unknown":{"a":1}}"#.utf8)
        let country = try XCTUnwrap(GeoLibrary.decodeCountry(data))
        XCTAssertEqual(country.iso2, "xx")
        XCTAssertEqual(country.format, 0)
        XCTAssertEqual(country.parts.where_?.facts.map(\.id), ["a"], "facts with no text, and non-objects, are dropped")
        XCTAssertEqual(country.parts.where_?.facts.first?.text.text(.b4), "One line.")
        XCTAssertNil(country.parts.land)
        XCTAssertEqual(country.map.outline.first?.count, 3, "a damaged point is dropped, the ring is kept")
        XCTAssertEqual(country.map.places.first?.lat, 0)
        XCTAssertEqual(country.map.places.first?.lon, 3)
        XCTAssertEqual(country.quiz["where"]?.count, 1)
        XCTAssertEqual(country.quiz["where"]?.first?.answer, .month(10))
        XCTAssertEqual(country.stamp?.need, 1, "a stamp always needs at least one part")
        XCTAssertTrue(country.journeys.isEmpty)
        XCTAssertNil(country.parts.flag)
    }

    func testFilesThatAreNotCountriesAreRefused() {
        XCTAssertNil(GeoLibrary.decodeCountry(Data("[]".utf8)))
        XCTAssertNil(GeoLibrary.decodeCountry(Data(#"{"name":"No code"}"#.utf8)))
        XCTAssertNil(GeoLibrary.decodeWorld(Data(#"{"countries":[]}"#.utf8)))
        XCTAssertNil(GeoLibrary.decodeWorld(Data("nonsense".utf8)))
    }

    func testBandTextUsesTheNearestLowerBand() throws {
        let text = GeoText(b1: "One.", b2: nil, b3: "Three.", b4: nil)
        XCTAssertEqual(text.text(.b1), "One.")
        XCTAssertEqual(text.text(.b2), "One.")
        XCTAssertEqual(text.text(.b3), "Three.")
        XCTAssertEqual(text.text(.b4), "Three.")
        let bare = try JSONDecoder().decode(GeoText.self, from: Data(#""Just this.""#.utf8))
        XCTAssertEqual(bare.text(.b4), "Just this.")
        XCTAssertEqual(GeoText(b1: "").text(.b4), "")
    }

    func testBandedItemsShowOnlyInTheirBands() {
        let fact = GeoFact(id: "f", text: GeoText(b1: "x"), minBand: 2, maxBand: 3)
        XCTAssertFalse(fact.shows(.b1))
        XCTAssertTrue(fact.shows(.b2))
        XCTAssertTrue(fact.shows(.b3))
        XCTAssertFalse(fact.shows(.b4))
        XCTAssertTrue(GeoPlace(id: "p").shows(.b1))
    }

    func testPointsBoundsAndAnswersDecode() throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(GeoLonLat.self, from: Data("[-79.5, 8.9]".utf8)), GeoLonLat(lon: -79.5, lat: 8.9))
        XCTAssertEqual(try decoder.decode(GeoBounds.self, from: Data("[-83.1, 7.1, -77.1, 9.7]".utf8)),
                       GeoBounds(west: -83.1, south: 7.1, east: -77.1, north: 9.7))
        XCTAssertEqual(try decoder.decode(GeoQuizAnswer.self, from: Data(#""b""#.utf8)), .choice("b"))
        XCTAssertEqual(try decoder.decode(GeoQuizAnswer.self, from: Data("3".utf8)), .month(3))
        let projection = try decoder.decode(GeoProjection.self, from: Data(#"{"lon0":-80,"lat0":60}"#.utf8))
        XCTAssertEqual(projection.k, 0.5, accuracy: 1e-9, "k defaults to cos(lat0)")
    }

    // MARK: The library

    func testContinentGroups() throws {
        let world = try XCTUnwrap(GeoLibrary.world)
        let north = GeoLibrary.grouped("north-america", in: world)
        let countryCount = north.subregions.reduce(0) { $0 + $1.1.count }
        XCTAssertEqual(countryCount, GeoLibrary.countryCount("north-america", in: world))
        let central = try XCTUnwrap(north.subregions.first { $0.0.id == "central-america" })
        XCTAssertTrue(central.1.contains { $0.a2 == "PA" })
        XCTAssertEqual(central.1.map(\.name), GeoLibrary.sortedByName(central.1).map(\.name))
        XCTAssertTrue(north.territories.allSatisfy { $0.status == "territory" })
        // Every entry of a continent is shown somewhere: as a country, a territory or another place.
        for continent in world.continents {
            let groups = GeoLibrary.grouped(continent.id, in: world)
            let shown = groups.subregions.reduce(0) { $0 + $1.1.count } + groups.territories.count + groups.others.count
            XCTAssertEqual(shown, world.countries.filter { $0.continent == continent.id }.count, continent.id)
        }
        XCTAssertTrue(GeoLibrary.alsoPartly("asia", in: world).contains { $0.a2 == "RU" })
        XCTAssertTrue(GeoLibrary.isReady("PA", in: world))
        XCTAssertEqual(GeoLibrary.entry("pa", in: world)?.name, "Panama")
    }

    func testHomeCountryFromTheSavedPlace() throws {
        let world = try XCTUnwrap(GeoLibrary.world)
        func place(_ region: String) -> Place {
            Place(id: "t", name: "Somewhere", region: region, latitude: 0, longitude: 0)
        }
        XCTAssertEqual(GeoLibrary.homeEntry(for: place("Chiriquí, Panama"), in: world)?.a2, "PA")
        XCTAssertEqual(GeoLibrary.homeEntry(for: place("California, United States"), in: world)?.a2, "US")
        XCTAssertEqual(GeoLibrary.homeEntry(for: place("Scotland, United Kingdom"), in: world)?.a2, "GB")
        XCTAssertEqual(GeoLibrary.homeEntry(for: place("Costa Rica"), in: world)?.a2, "CR")
        XCTAssertNil(GeoLibrary.homeEntry(for: place(""), in: world))
        XCTAssertNil(GeoLibrary.homeEntry(for: nil, in: world))
    }

    func testNumbersInWords() {
        XCTAssertEqual(GeoLibrary.about(4_520_000), "about 4.5 million")
        XCTAssertEqual(GeoLibrary.about(14_200_000), "about 14 million")
        XCTAssertEqual(GeoLibrary.about(165_000_000), "about 165 million")
        XCTAssertEqual(GeoLibrary.about(1_441_000_000), "about 1.4 billion")
        XCTAssertEqual(GeoLibrary.about(75_417), "about 75,000")
        XCTAssertEqual(GeoLibrary.about(1_580), "about 1,600")
        XCTAssertEqual(GeoLibrary.about(2.08), "about 2")
        XCTAssertEqual(GeoLibrary.about(0.49), "less than 1")
        XCTAssertEqual(GeoLibrary.about(0), "0")
        XCTAssertEqual(GeoLibrary.area(75_417, units: .metric), "about 75,000 km²")
        XCTAssertEqual(GeoLibrary.area(75_417, units: .imperial), "about 29,000 square miles")
    }

    @MainActor
    func testFactCardForACountryWithNoPage() throws {
        let world = try XCTUnwrap(GeoLibrary.world)
        let antarctica = try XCTUnwrap(GeoLibrary.entry("AQ", in: world))
        let lines = GeoEntryCard.lines(antarctica, world: world, band: .b3, units: .metric)
        XCTAssertFalse(lines.contains { $0.label == "People" }, "no population line when no one lives there all year")
        XCTAssertTrue(lines.contains { $0.label == "Good to know" && $0.value == antarctica.note })
        let territory = try XCTUnwrap(world.countries.first { $0.status == "territory" })
        let territoryLines = GeoEntryCard.lines(territory, world: world, band: .b2, units: .metric)
        XCTAssertTrue(territoryLines.contains { $0.label == "Belongs with" })
        let panama = try XCTUnwrap(GeoLibrary.entry("PA", in: world))
        XCTAssertFalse(GeoEntryCard.lines(panama, world: world, band: .b1, units: .metric).contains { $0.label == "Size" })
        let older = GeoEntryCard.lines(panama, world: world, band: .b4, units: .metric)
        XCTAssertEqual(older.first { $0.label == "Size" }?.value, "about 75,000 km² (about 29,000 square miles)")
        XCTAssertEqual(older.first { $0.label == "People" }?.value, "about 4.5 million people (2024)")
        XCTAssertEqual(GeoWorldScreen.countLine(54), "54 countries")
        XCTAssertEqual(GeoWorldScreen.countLine(0), "No countries")
    }

    // MARK: Arithmetic

    func testProjectionRoundTrip() {
        let projection = GeoProjection(kind: "equirect", lon0: -80.1, lat0: 8.4, k: 0.9893, shift360: false)
        let point = GeoLonLat(lon: -79.52, lat: 8.98)
        let back = GeoMath.unproject(GeoMath.project(point, projection), projection)
        XCTAssertEqual(back.lon, point.lon, accuracy: 1e-9)
        XCTAssertEqual(back.lat, point.lat, accuracy: 1e-9)
        let fit = GeoFit(bounds: GeoBounds(west: -83.1, south: 7.1, east: -77.1, north: 9.7), projection: projection,
                         size: CGSize(width: 400, height: 300))
        let screen = fit.toScreen(point)
        XCTAssertTrue((0...400).contains(screen.x) && (0...300).contains(screen.y))
        let again = fit.toLonLat(screen)
        XCTAssertEqual(again.lon, point.lon, accuracy: 1e-6)
        XCTAssertEqual(again.lat, point.lat, accuracy: 1e-6)
        let shifted = GeoProjection(kind: "equirect", lon0: 178, lat0: -17, k: 1, shift360: true)
        XCTAssertEqual(GeoMath.project(GeoLonLat(lon: -179, lat: -17), shifted).x, 3, accuracy: 1e-9)
    }

    func testPolygonsRegionsAndPlaces() throws {
        let square = [GeoLonLat(lon: 0, lat: 0), GeoLonLat(lon: 2, lat: 0), GeoLonLat(lon: 2, lat: 2), GeoLonLat(lon: 0, lat: 2)]
        XCTAssertTrue(GeoMath.pointInPolygon(GeoLonLat(lon: 1, lat: 1), square))
        XCTAssertFalse(GeoMath.pointInPolygon(GeoLonLat(lon: 3, lat: 1), square))
        let country = try XCTUnwrap(GeoLibrary.country("pa"))
        // Near David, in the west: Chiriquí.
        XCTAssertEqual(GeoMath.nearestRegion(country, GeoLonLat(lon: -82.43, lat: 8.43))?.id, "chiriqui")
        XCTAssertTrue(GeoMath.inOutline(GeoLonLat(lon: -80.5, lat: 8.5), country))
        XCTAssertFalse(GeoMath.inOutline(GeoLonLat(lon: -80.5, lat: 10.5), country))
        let nearest = try XCTUnwrap(GeoMath.nearestPlace(country, GeoLonLat(lon: -79.5, lat: 9.0), band: .b4))
        XCTAssertLessThan(nearest.km, 100)
    }

    func testDistancesAndDirections() {
        let colon = GeoLonLat(lon: -79.90, lat: 9.36), panamaCity = GeoLonLat(lon: -79.52, lat: 8.98)
        let km = GeoMath.haversineKm(colon, panamaCity)
        XCTAssertGreaterThan(km, 50)
        XCTAssertLessThan(km, 70)
        let bearing = GeoMath.bearingDegrees(colon, panamaCity)
        XCTAssertEqual(GeoMath.compass8(bearing), "SE")
        XCTAssertEqual(GeoMath.compassWords["SE"], "south-east")
        XCTAssertEqual(GeoMath.compass4(0), "N")
        XCTAssertEqual(GeoMath.compass4(100), "E")
        XCTAssertEqual(GeoMath.compass4(359), "N")
        XCTAssertEqual(GeoMath.compass8(-45), "NW")
        XCTAssertEqual(GeoMath.bearingDegrees(GeoLonLat(lon: 0, lat: 0), GeoLonLat(lon: 1, lat: 0)), 90, accuracy: 1e-6)
        XCTAssertEqual(GeoMath.roundedDistance(km: 5234, units: .metric), "about 5,200 km")
        XCTAssertEqual(GeoMath.roundedDistance(km: 5234, units: .imperial), "about 3,300 miles")
        XCTAssertEqual(GeoMath.roundedDistance(km: 0.4, units: .metric), "less than 1 km")
    }

    func testBoundsAndPaths() {
        let points = [GeoLonLat(lon: 0, lat: 0), GeoLonLat(lon: 10, lat: 0), GeoLonLat(lon: 10, lat: 10)]
        let box = GeoMath.bounds(of: points)
        XCTAssertEqual(box, GeoBounds(west: 0, south: 0, east: 10, north: 10))
        let grown = GeoMath.bounds(of: points, grow: 0.2)
        XCTAssertEqual(grown.west, -1, accuracy: 1e-9)
        XCTAssertEqual(grown.east, 11, accuracy: 1e-9)
        let middle = GeoMath.along(points, 0.5)
        XCTAssertEqual(middle.lon, 10, accuracy: 1e-9)
        XCTAssertEqual(middle.lat, 0, accuracy: 1e-9)
        XCTAssertEqual(GeoMath.along(points, 2), GeoLonLat(lon: 10, lat: 10))
        XCTAssertEqual(GeoMath.along([], 0.5), GeoLonLat(lon: 0, lat: 0))
    }

    // MARK: Privacy page

    func testPrivacyPageNamesWhatGeographyAnimalsKeeps() {
        XCTAssertTrue(PrivacyPage.allText.contains("In Geography Animals: the age or grade chosen, the parts explored, and the stamps collected."))
    }
}
