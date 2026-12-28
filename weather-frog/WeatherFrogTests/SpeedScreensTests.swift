import XCTest
import MapKit
@testable import WeatherFrog

/// Speed and reliability of the map: the layer picture's blend gives the same answers as before, without
/// stopping the app on a number that is not one.
final class SpeedScreensTests: XCTestCase {
    func testSampleBlendsTheFourNearestPoints() {
        // 3 x 2: 0, 10, 20 on top and 30, 40, 50 below.
        let grid = GridField(layer: .temperature, columns: 3, rows: 2, values: [0, 10, 20, 30, 40, 50])
        XCTAssertEqual(MapField.sample(grid, x: 0, y: 0) ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(MapField.sample(grid, x: 1, y: 0) ?? -1, 20, accuracy: 0.001)
        XCTAssertEqual(MapField.sample(grid, x: 1, y: 1) ?? -1, 50, accuracy: 0.001)
        XCTAssertEqual(MapField.sample(grid, x: 0.25, y: 0) ?? -1, 5, accuracy: 0.001)
        XCTAssertEqual(MapField.sample(grid, x: 0.5, y: 0.5) ?? -1, 25, accuracy: 0.001)
        // Outside the grid is held at its edge.
        XCTAssertEqual(MapField.sample(grid, x: -3, y: 9) ?? -1, 30, accuracy: 0.001)
    }

    func testSampleSurvivesNumbersThatAreNotNumbers() {
        let grid = GridField(layer: .wind, columns: 2, rows: 2, values: [1, 2, 3, 4])
        XCTAssertNil(MapField.sample(grid, x: .nan, y: 0.5))
        XCTAssertNil(MapField.sample(grid, x: 0.5, y: .infinity))
        // A value that is not a number is left out of the blend, like a missing one.
        let odd = GridField(layer: .wind, columns: 2, rows: 2, values: [Double.nan, 8, 8, 8])
        XCTAssertEqual(MapField.sample(odd, x: 0.25, y: 0.25) ?? -1, 8, accuracy: 0.001)
        // A grid whose list is the wrong length gives nothing instead of reading past its end.
        XCTAssertNil(MapField.sample(GridField(layer: .wind, columns: 3, rows: 3, values: [1, 2]), x: 0.5, y: 0.5))
    }

    func testLayerPictureIsMadeForAnyField() {
        let grid = GridField(layer: .temperature, columns: MapField.columns, rows: MapField.rows,
                             values: [Double?](repeating: 60, count: MapField.columns * MapField.rows))
        let picture = MapField.image(for: grid, units: .imperial)
        XCTAssertEqual(picture?.width, 160)
        XCTAssertEqual(picture?.height, 120)
        // All points missing: still a picture (a clear one), never a crash.
        let empty = GridField(layer: .air, columns: 2, rows: 2, values: [nil, nil, nil, nil])
        XCTAssertNotNil(MapField.image(for: empty, units: .metric))
        XCTAssertNil(MapField.image(for: grid, units: .imperial, width: 1, height: 1))
    }

    func testCloserRadarTilesComeFromTheZoomSevenTile() {
        let deep = RadarOverlay.source(z: 12, x: 1_000, y: 2_000)
        XCTAssertEqual(deep.z, RadarOverlay.deepestZoom)
        XCTAssertEqual(deep.extra, 5)
        XCTAssertEqual(deep.x, 1_000 >> 5)
        XCTAssertEqual(deep.y, 2_000 >> 5)
        XCTAssertTrue(RadarView.usable(MKMapRect(x: 0, y: 0, width: 10, height: 10)))
        XCTAssertFalse(RadarView.usable(MKMapRect.null))
        XCTAssertFalse(RadarView.usable(MKMapRect(x: 0, y: 0, width: 0, height: 10)))
    }
}
