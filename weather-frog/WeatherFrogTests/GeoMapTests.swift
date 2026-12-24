import XCTest
import SwiftUI
@testable import WeatherFrog

/// Geography Animals, W6: the iPhone map engine, map explorer, Find it and compass (GeoMapView.swift,
/// GeoMapExplorerView.swift, GeoFindItView.swift, GeoCompassView.swift). The same ideas as the web's
/// test_geo_map.py: projection round trip, tap rules, the compass answer, and no score anywhere.
/// Built against the bundled Panama file, or the template while it stands in; nothing depends on a fact that
/// might be missing.
final class GeoMapTests: XCTestCase {

    private func panama() throws -> GeoCountry {
        try XCTUnwrap(GeoLibrary.country("pa"), "geo-pa.json or the template should be bundled")
    }

    private func place(_ id: String, in country: GeoCountry) -> GeoPlace? {
        country.map.places.first { $0.id == id }
    }

    // MARK: Layers

    func testLayersGrowWithTheBand() {
        XCTAssertEqual(GeoMapLayers.forBand(.b1), [.places, .lines])
        XCTAssertFalse(GeoMapLayers.forBand(.b1).contains(.regions), "b1 maps have no regions (spec 1.4)")
        XCTAssertTrue(GeoMapLayers.forBand(.b2).isSuperset(of: [.regions, .neighbours, .seas]))
        XCTAssertTrue(GeoMapLayers.forBand(.b3).contains(.habitats))
        XCTAssertEqual(GeoMapLayers.forBand(.b4), .all)
        for band in GeoBand.allCases where band != .b1 {
            let lower = GeoBand(rawValue: band.rawValue - 1)!
            XCTAssertTrue(GeoMapLayers.forBand(band).isSuperset(of: GeoMapLayers.forBand(lower)))
        }
        XCTAssertEqual(GeoMapLayers.forBand.resolved(for: .b2), GeoMapLayers.forBand(.b2))
        XCTAssertEqual(GeoMapLayers([.seas, .lines]).resolved(for: .b1), [.seas, .lines])
    }

    // MARK: Viewport

    func testViewportRoundTripAndClamp() {
        let box = CGRect(x: -3, y: -1.3, width: 6, height: 2.6)
        var vp = GeoMapViewport(size: CGSize(width: 390, height: 260), box: box)
        for p in [CGPoint(x: 0, y: 0), CGPoint(x: -2.5, y: 1.1), CGPoint(x: 2.9, y: -1.2)] {
            let back = vp.fromScreen(vp.toScreen(p))
            XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
            XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
        }
        // At 1x the map cannot be dragged at all; zoom stays between 1 and 6.
        vp.pan = CGSize(width: 500, height: -500)
        XCTAssertEqual(vp.clamped().pan, .zero)
        vp.zoom = 40
        XCTAssertEqual(vp.clamped().zoom, 6)
        vp.zoom = 0.1
        XCTAssertEqual(vp.clamped().zoom, 1)
        // Zoomed in, the box edge can reach the view edge but no further.
        vp.zoom = 3
        let c = vp.clamped()
        let left = c.toScreen(CGPoint(x: box.minX, y: box.midY)).x
        XCTAssertLessThanOrEqual(left, c.pad + 0.001)
        // Focusing on a small rect zooms in and centres it.
        let small = CGRect(x: 1, y: -0.5, width: 0.5, height: 0.5)
        let f = GeoMapViewport(size: vp.size, box: box).focused(on: small)
        XCTAssertGreaterThan(f.zoom, 1)
        XCTAssertLessThanOrEqual(f.zoom, 6)
    }

    func testProjectionRoundTripThroughTheEngine() throws {
        let country = try panama()
        let proj = country.map.projection
        for p in country.map.places {
            let back = GeoMath.unproject(GeoMath.project(p.at, proj), proj)
            XCTAssertEqual(back.lon, p.lon, accuracy: 1e-9)
            XCTAssertEqual(back.lat, p.lat, accuracy: 1e-9)
        }
        XCTAssertNotNil(GeoMapSupport.lonLat(-79.5, 9))
        XCTAssertNil(GeoMapSupport.lonLat(.nan, 9))
        let r = GeoMapSupport.rect(country.map.bounds, proj)
        XCTAssertGreaterThan(r.width, 0)
        XCTAssertGreaterThan(r.height, 0)
    }

    func testCoordinatesHaveOneDecimal() throws {
        XCTAssertEqual(GeoMapView.degreeText(-79.52, east: true), "79.5° W")
        XCTAssertEqual(GeoMapView.degreeText(8.98, east: false), "9.0° N")
        XCTAssertEqual(GeoMapView.degreeText(-23.44, east: false), "23.4° S")
    }

    // MARK: Explorer

    func testExplorerCardComesFromTheData() throws {
        let country = try panama()
        XCTAssertNil(GeoMapExplorer.card(for: nil, in: country, band: .b2))
        XCTAssertNil(GeoMapExplorer.card(for: .place("no-such-place"), in: country, band: .b2))
        if let region = country.map.regions.first {
            let card = try XCTUnwrap(GeoMapExplorer.card(for: .region(region.id), in: country, band: .b3))
            XCTAssertEqual(card.name, region.name)
            XCTAssertEqual(card.capital, region.capital)
            XCTAssertEqual(card.text, region.text?.text(.b3) ?? "")
        }
        if let comarca = country.map.regions.first(where: { $0.kind == "comarca" }) {
            let card = try XCTUnwrap(GeoMapExplorer.card(for: .region(comarca.id), in: country, band: .b2))
            XCTAssertEqual(card.kind, "Comarca: a region an Indigenous people governs")
        }
        if let line = country.map.lines.first {
            XCTAssertEqual(GeoMapExplorer.card(for: .line(line.id), in: country, band: .b4)?.name, line.name)
        }
    }

    func testNearestRegionForAPointNearDavidIsChiriqui() throws {
        let country = try panama()
        guard country.map.regions.contains(where: { $0.id == "chiriqui" }), let david = place("david", in: country) else {
            throw XCTSkip("this Panama file has no David or Chiriquí")
        }
        XCTAssertEqual(GeoMath.nearestRegion(country, david.at)?.id, "chiriqui")
    }

    // MARK: Find it

    func testFindItAsksTwoAtBandOneAndFiveLater() throws {
        let country = try panama()
        let b1 = GeoFindIt.targets(country, band: .b1, seed: 3)
        XCTAssertLessThanOrEqual(b1.count, 2)
        if country.map.places.contains(where: { $0.kind == "capital" && $0.shows(.b1) }) {
            let firstID = b1.first?.id
            XCTAssertEqual(country.map.places.first(where: { "place:\($0.id)" == firstID })?.kind, "capital")
        }
        for band in [GeoBand.b2, .b3, .b4] {
            let ts = GeoFindIt.targets(country, band: band, seed: 9)
            XCTAssertLessThanOrEqual(ts.count, GeoFindIt.perSitting)
            XCTAssertEqual(Set(ts.map(\.id)).count, ts.count, "no place twice in a sitting")
            for t in ts {
                if case .place(let id) = t.target {
                    XCTAssertTrue(place(id, in: country)?.shows(band) ?? false, "\(id) is above band \(band)")
                }
            }
        }
        // The same seed gives the same sitting; "More places" prefers places not yet asked.
        XCTAssertEqual(GeoFindIt.targets(country, band: .b3, seed: 5).map(\.id), GeoFindIt.targets(country, band: .b3, seed: 5).map(\.id))
        let first = GeoFindIt.targets(country, band: .b3, seed: 5)
        let second = GeoFindIt.targets(country, band: .b3, exclude: Set(first.map(\.id)), seed: 6)
        let pool = GeoFindIt.pool(country, band: .b3)
        if pool.count >= 2 * GeoFindIt.perSitting {
            XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
        }
    }

    func testFindItReachRule() throws {
        let country = try panama()
        guard let target = country.map.places.first.map(GeoFindIt.target) else { throw XCTSkip("no places") }
        let proj = country.map.projection
        // 100 points per degree on a 390-point map: reach is max(24, 23.4) = 24 points = 0.24 degrees.
        let near = GeoMath.unproject(GeoMath.project(target.at, proj).applying(.init(translationX: 0.2, y: 0)), proj)
        let far = GeoMath.unproject(GeoMath.project(target.at, proj).applying(.init(translationX: 0.3, y: 0)), proj)
        XCTAssertTrue(GeoFindIt.isHit(target, GeoMapHit(lonlat: target.at, scale: 100, mapWidth: 390), in: country))
        XCTAssertTrue(GeoFindIt.isHit(target, GeoMapHit(lonlat: near, scale: 100, mapWidth: 390), in: country))
        XCTAssertFalse(GeoFindIt.isHit(target, GeoMapHit(lonlat: far, scale: 100, mapWidth: 390), in: country))
        // A wider map reaches further (6% of the width).
        XCTAssertTrue(GeoFindIt.isHit(target, GeoMapHit(lonlat: far, scale: 100, mapWidth: 1000), in: country))
    }

    func testFindItRegionWithoutShapeUsesTheNearestLabel() throws {
        let country = try panama()
        guard let region = country.map.regions.first(where: { $0.poly == nil }) else { throw XCTSkip("every region has a shape") }
        let t = GeoFindIt.target(region)
        if GeoMath.inOutline(region.labelAt, country) {
            XCTAssertTrue(GeoFindIt.isHit(t, GeoMapHit(lonlat: region.labelAt, scale: 1, mapWidth: 1), in: country))
        }
    }

    func testFindItNeverScoresOrScolds() throws {
        let country = try panama()
        let ts = GeoFindIt.targets(country, band: .b3, seed: 2)
        var lines = ts.map(GeoFindIt.question) + [GeoFindIt.endLine, "Here it is."]
        if let p = country.map.places.first {
            lines.append(GeoFindIt.missLine(GeoMapHit(lonlat: p.at, place: p)))
        }
        for line in lines {
            let lower = line.lowercased()
            for banned in ["wrong", "score", "point", "out of", "try again", "fail", "lives", "seconds"] {
                XCTAssertFalse(lower.contains(banned), "\"\(line)\" says \(banned)")
            }
            XCTAssertNil(line.range(of: #"\d+\s*/\s*\d+"#, options: .regularExpression), "\"\(line)\" looks like a count")
        }
        XCTAssertEqual(GeoFindIt.endLine, "You found them all.")
        if let david = place("david", in: country) {
            XCTAssertEqual(GeoFindIt.missLine(GeoMapHit(lonlat: david.at, place: david)), "That is David. Here it is.")
        }
    }

    func testShuffleIsAPermutation() {
        let items = Array(0..<20)
        let s = GeoFindIt.shuffled(items, seed: 42)
        XCTAssertEqual(s.sorted(), items)
        XCTAssertEqual(s, GeoFindIt.shuffled(items, seed: 42))
    }

    // MARK: Compass

    func testColonToPanamaCityIsSouthEast() throws {
        let country = try panama()
        guard let colon = place("colon-city", in: country), let city = place("panama-city", in: country) else {
            throw XCTSkip("no Colón or Panama City in this file")
        }
        XCTAssertEqual(GeoCompass.answer(from: colon, to: city, points: 8), "SE")
        XCTAssertTrue(["S", "E"].contains(GeoCompass.answer(from: colon, to: city, points: 4)))
        XCTAssertEqual(GeoCompass.feedback(chosen: "S", right: "SE", to: city, from: colon, points: 8), "Close! It is south-east.")
        XCTAssertTrue(GeoCompass.feedback(chosen: "SE", right: "SE", to: city, from: colon, points: 8).hasPrefix("Yes!"))
        XCTAssertTrue(GeoCompass.bearingLine(from: colon, to: city).hasPrefix("Bearing 1"))
        // Only a port gets the ship; a ship is never "at" a volcano or an inland town.
        XCTAssertEqual(GeoCompass.question(from: colon, to: city), "The ship is at \(colon.name). Which way is \(city.name)?")
        XCTAssertTrue(GeoCompass.question(from: city, to: colon).hasPrefix("You are at"))
    }

    func testCompassPointsByBand() {
        XCTAssertEqual(GeoCompass.directions(for: .b1), ["N", "E", "S", "W"])
        XCTAssertEqual(GeoCompass.directions(for: .b2).count, 4)
        XCTAssertEqual(GeoCompass.directions(for: .b3).count, 8)
        XCTAssertEqual(GeoCompass.directions(for: .b4).count, 8)
        XCTAssertTrue(GeoCompass.isNeighbour("N", "NW"))
        XCTAssertTrue(GeoCompass.isNeighbour("SE", "S"))
        XCTAssertFalse(GeoCompass.isNeighbour("N", "S"))
        XCTAssertFalse(GeoCompass.isNeighbour("N", "N"))
        XCTAssertEqual(GeoCompass.word("SE"), "south-east")
    }

    func testPairsAreNeverCloserThanAThirdOfADegree() throws {
        let country = try panama()
        for band in GeoBand.allCases {
            for pair in GeoCompass.pairs(country, band: band) {
                XCTAssertGreaterThanOrEqual(hypot(pair.from.lon - pair.to.lon, pair.from.lat - pair.to.lat), 0.3)
                XCTAssertTrue(pair.from.shows(band) && pair.to.shows(band))
            }
        }
    }

    func testGoThatWayWalksToTheNearestPlaceInTheSector() throws {
        let country = try panama()
        let all = GeoCompass.places(country, band: .b4)
        for from in all {
            for dir in GeoCompass.order8 {
                guard let to = GeoCompass.step(from: from, direction: dir, places: all, points: 8) else { continue }
                XCTAssertNotEqual(to.id, from.id)
                XCTAssertEqual(GeoMath.compass8(GeoMath.bearingDegrees(from.at, to.at)), dir)
            }
            for dir in GeoCompass.order4 {
                guard let to = GeoCompass.step(from: from, direction: dir, places: all, points: 4) else { continue }
                XCTAssertEqual(GeoMath.compass4(GeoMath.bearingDegrees(from.at, to.at)), dir)
            }
        }
    }

    // MARK: World map

    func testWorldLinesFollowTheBand() {
        XCTAssertEqual(GeoWorldMapView.lineIDs(for: .b1), ["equator"])
        XCTAssertTrue(GeoWorldMapView.lineIDs(for: .b3).contains("tropic-cancer"))
        XCTAssertFalse(GeoWorldMapView.lineIDs(for: .b3).contains("prime-meridian"))
        XCTAssertTrue(GeoWorldMapView.lineIDs(for: .b4).contains("arctic-circle"))
        XCTAssertTrue(GeoWorldMapView.lineIDs(for: .b4).contains("prime-meridian"))
        if let equator = GeoLibrary.shapes?.lines.first(where: { $0.id == "equator" }) {
            XCTAssertEqual(GeoWorldMapView.lineName(equator, band: .b1), "the warm middle line")
            XCTAssertEqual(GeoWorldMapView.lineName(equator, band: .b2), "Equator")
        }
    }

    func testOutlineShapeFitsItsRect() throws {
        let country = try panama()
        let rect = CGRect(x: 10, y: 10, width: 200, height: 100)
        let box = GeoOutlineShape(country: country).path(in: rect).boundingRect
        guard !box.isNull, box.width > 0 else { throw XCTSkip("no outline") }
        XCTAssertGreaterThanOrEqual(box.minX, rect.minX - 0.5)
        XCTAssertLessThanOrEqual(box.maxX, rect.maxX + 0.5)
        XCTAssertGreaterThanOrEqual(box.minY, rect.minY - 0.5)
        XCTAssertLessThanOrEqual(box.maxY, rect.maxY + 0.5)
    }
}
