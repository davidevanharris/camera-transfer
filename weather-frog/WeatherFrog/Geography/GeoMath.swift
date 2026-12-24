import Foundation
import CoreGraphics

// Geography Animals: projection and sphere arithmetic, pure (no views, no saved data). Mirrors web/js/geo/geomath.js.
// Maps use one equirectangular projection per file: x = (lon - lon0) * k, y = -(lat - lat0) (spec 4.3).
// Distances and directions are never read off a map: they are worked out on the sphere (radius 6371 km).

/// A projection fitted into a view: equal scale on both axes, centred, with a margin.
struct GeoFit {
    let projection: GeoProjection
    let scale: CGFloat
    let dx: CGFloat
    let dy: CGFloat

    init(bounds: GeoBounds, projection: GeoProjection, size: CGSize, pad: CGFloat = 12) {
        self.projection = projection
        let topLeft = GeoMath.project(GeoLonLat(lon: bounds.west, lat: bounds.north), projection)
        let bottomRight = GeoMath.project(GeoLonLat(lon: bounds.east, lat: bounds.south), projection)
        let minX = min(topLeft.x, bottomRight.x), maxX = max(topLeft.x, bottomRight.x)
        let minY = min(topLeft.y, bottomRight.y), maxY = max(topLeft.y, bottomRight.y)
        let width = max(maxX - minX, 1e-6), height = max(maxY - minY, 1e-6)
        let roomX = max(size.width - 2 * pad, 1), roomY = max(size.height - 2 * pad, 1)
        let scale = max(min(roomX / width, roomY / height), 1e-6)
        self.scale = scale
        dx = (size.width - width * scale) / 2 - minX * scale
        dy = (size.height - height * scale) / 2 - minY * scale
    }

    func toScreen(_ point: GeoLonLat) -> CGPoint {
        let p = GeoMath.project(point, projection)
        return CGPoint(x: p.x * scale + dx, y: p.y * scale + dy)
    }

    func toLonLat(_ point: CGPoint) -> GeoLonLat {
        GeoMath.unproject(CGPoint(x: (point.x - dx) / scale, y: (point.y - dy) / scale), projection)
    }
}

enum GeoMath {
    static let earthKm = 6371.0

    static let compassWords: [String: String] = [
        "N": "north", "NE": "north-east", "E": "east", "SE": "south-east",
        "S": "south", "SW": "south-west", "W": "west", "NW": "north-west",
    ]

    // MARK: Projection

    /// Projected units (degrees): x grows east, y grows south.
    static func project(_ point: GeoLonLat, _ projection: GeoProjection) -> CGPoint {
        var lon = point.lon
        if projection.shift360 && lon < 0 { lon += 360 }
        return CGPoint(x: (lon - projection.lon0) * projection.k, y: -(point.lat - projection.lat0))
    }

    static func unproject(_ point: CGPoint, _ projection: GeoProjection) -> GeoLonLat {
        let k = abs(projection.k) < 1e-9 ? 1 : projection.k
        return GeoLonLat(lon: Double(point.x) / k + projection.lon0, lat: projection.lat0 - Double(point.y))
    }

    // MARK: Shapes

    /// Even-odd rule. The last point joins the first.
    static func pointInPolygon(_ point: GeoLonLat, _ polygon: [GeoLonLat]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i], b = polygon[j]
            if (a.lat > point.lat) != (b.lat > point.lat) {
                let crossLon = (b.lon - a.lon) * (point.lat - a.lat) / (b.lat - a.lat) + a.lon
                if point.lon < crossLon { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Inside any mainland ring or island of the country.
    static func inOutline(_ point: GeoLonLat, _ country: GeoCountry) -> Bool {
        country.map.outline.contains { pointInPolygon(point, $0) }
            || country.map.islands.contains { pointInPolygon(point, $0.poly) }
    }

    /// The region whose shape holds the point; else (regions with no shape yet) the one with the nearest label.
    static func nearestRegion(_ country: GeoCountry, _ point: GeoLonLat) -> GeoRegion? {
        let regions = country.map.regions
        if let holder = regions.first(where: { region in
            guard let poly = region.poly else { return false }
            return pointInPolygon(point, poly)
        }) { return holder }
        return regions.min { haversineKm(point, $0.labelAt) < haversineKm(point, $1.labelAt) }
    }

    /// The nearest place shown at this band, and how far it is.
    static func nearestPlace(_ country: GeoCountry, _ point: GeoLonLat, band: GeoBand) -> (place: GeoPlace, km: Double)? {
        var best: (place: GeoPlace, km: Double)?
        for place in country.map.places where place.shows(band) {
            let km = haversineKm(point, place.at)
            if best == nil || km < best!.km { best = (place, km) }
        }
        return best
    }

    // MARK: On the sphere

    static func haversineKm(_ a: GeoLonLat, _ b: GeoLonLat) -> Double {
        let rad = Double.pi / 180
        let dLat = (b.lat - a.lat) * rad, dLon = (b.lon - a.lon) * rad
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.lat * rad) * cos(b.lat * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthKm * asin(min(1, sqrt(h)))
    }

    /// The initial bearing from a to b: 0 to 360, 0 = north, 90 = east.
    static func bearingDegrees(_ a: GeoLonLat, _ b: GeoLonLat) -> Double {
        let rad = Double.pi / 180
        let lat1 = a.lat * rad, lat2 = b.lat * rad, dLon = (b.lon - a.lon) * rad
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let degrees = atan2(y, x) / rad
        let result = (degrees + 360).truncatingRemainder(dividingBy: 360)
        return result.isFinite ? result : 0
    }

    /// "N", "E", "S" or "W".
    static func compass4(_ degrees: Double) -> String {
        let names = ["N", "E", "S", "W"]
        return names[sector(degrees, count: 4)]
    }

    /// "N", "NE", "E", "SE", "S", "SW", "W" or "NW".
    static func compass8(_ degrees: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[sector(degrees, count: 8)]
    }

    private static func sector(_ degrees: Double, count: Int) -> Int {
        guard degrees.isFinite else { return 0 }
        let width = 360 / Double(count)
        let normal = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return Int(((normal + width / 2) / width).rounded(.down)) % count
    }

    // MARK: Bounds and paths

    /// The box around the points. `grow` is a fraction: 0.2 makes the box 20% wider and taller (10% on each side).
    static func bounds(of points: [GeoLonLat], grow: Double = 0) -> GeoBounds {
        guard let first = points.first else { return .world }
        var box = GeoBounds(west: first.lon, south: first.lat, east: first.lon, north: first.lat)
        for p in points.dropFirst() {
            box.west = min(box.west, p.lon); box.east = max(box.east, p.lon)
            box.south = min(box.south, p.lat); box.north = max(box.north, p.lat)
        }
        // A single point or a straight line still gets a little room.
        let width = max(box.east - box.west, 0.1), height = max(box.north - box.south, 0.1)
        let padX = width * max(grow, 0) / 2 + (width - (box.east - box.west)) / 2
        let padY = height * max(grow, 0) / 2 + (height - (box.north - box.south)) / 2
        return GeoBounds(west: box.west - padX, south: max(-90, box.south - padY),
                         east: box.east + padX, north: min(90, box.north + padY))
    }

    /// The point a fraction `t` (0 to 1) of the way along a path, measured by length in degrees.
    static func along(_ points: [GeoLonLat], _ t: Double) -> GeoLonLat {
        guard let first = points.first else { return GeoLonLat(lon: 0, lat: 0) }
        guard points.count > 1 else { return first }
        var lengths: [Double] = []
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            lengths.append(((b.lon - a.lon) * (b.lon - a.lon) + (b.lat - a.lat) * (b.lat - a.lat)).squareRoot())
        }
        let total = lengths.reduce(0, +)
        guard total > 0 else { return first }
        var remaining = min(max(t.isFinite ? t : 0, 0), 1) * total
        for (index, length) in lengths.enumerated() {
            if remaining <= length || index == lengths.count - 1 {
                let f = length > 0 ? min(remaining / length, 1) : 0
                let a = points[index], b = points[index + 1]
                return GeoLonLat(lon: a.lon + (b.lon - a.lon) * f, lat: a.lat + (b.lat - a.lat) * f)
            }
            remaining -= length
        }
        return points[points.count - 1]
    }

    // MARK: Words for numbers

    /// A number rounded to two significant figures (5,234 -> 5,200; 87 -> 87; 0.49 -> 0.49).
    static func twoFigures(_ value: Double) -> Double {
        guard value.isFinite, value != 0 else { return 0 }
        let magnitude = pow(10, floor(log10(abs(value))) - 1)
        return (value / magnitude).rounded() * magnitude
    }

    /// "about 5,200 km", or "about 3,200 miles" when the app's units are imperial (two significant figures).
    static func roundedDistance(km: Double, units: Units) -> String {
        let imperial = units == .imperial
        let value = imperial ? km * 0.621371 : km
        let unit = imperial ? "miles" : "km"
        guard value.isFinite, value >= 1 else { return imperial ? "less than 1 mile" : "less than 1 km" }
        let rounded = value < 10 ? value.rounded() : twoFigures(value)
        if rounded == 1 { return imperial ? "about 1 mile" : "about 1 km" }
        return "about \(grouped(Int(rounded))) \(unit)"
    }

    /// 1234567 -> "1,234,567".
    static func grouped(_ value: Int) -> String {
        let digits = String(abs(value))
        var out = ""
        for (index, char) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 { out.append(",") }
            out.append(char)
        }
        return value < 0 ? "-" + out : out
    }
}
