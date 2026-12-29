import Foundation
import CoreGraphics

/// What the map can show. Rain is real radar; the others are drawn by the app from forecast values on a grid of points.
enum MapLayer: String, CaseIterable, Identifiable {
    case rain, temperature, wind, air

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rain: return "Rain"
        case .temperature: return "Temp"
        case .wind: return "Wind"
        case .air: return "Air"
        }
    }

    var longTitle: String {
        switch self {
        case .rain: return "Rain and snow"
        case .temperature: return "Temperature"
        case .wind: return "Wind speed"
        case .air: return "Air quality"
        }
    }
}

/// Values on a grid over the map: row by row from north to south, each row west to east.
struct GridField: Equatable {
    var layer: MapLayer
    var columns: Int
    var rows: Int
    var values: [Double?]
    /// The area the grid covers, in map points: x, y, width, height.
    var area: [Double] = []
    /// Changes whenever a new field is loaded, so the map knows to redraw.
    var stamp = UUID()
}

enum MapField {
    static let columns = 8
    static let rows = 6

    typealias RGB = (r: Double, g: Double, b: Double)

    /// Colour stops for the smooth layers. Temperatures are in °F and wind in mph, whatever the app's units.
    static let temperatureStops: [(Double, RGB)] = [
        (-10, (0.42, 0.25, 0.75)), (20, (0.22, 0.42, 0.90)), (40, (0.30, 0.74, 0.90)), (60, (0.38, 0.78, 0.42)),
        (75, (0.98, 0.84, 0.30)), (90, (0.96, 0.52, 0.20)), (105, (0.80, 0.16, 0.16)),
    ]
    static let windStops: [(Double, RGB)] = [
        (0, (0.86, 0.93, 0.98)), (8, (0.56, 0.80, 0.95)), (18, (0.30, 0.56, 0.90)), (30, (0.46, 0.32, 0.80)), (45, (0.70, 0.20, 0.60)),
    ]
    /// The standard US air quality colours, one per band.
    static let airBands: [(Double, RGB, String)] = [
        (50, (0.00, 0.89, 0.00), "Good"), (100, (1.00, 1.00, 0.00), "Moderate"),
        (150, (1.00, 0.49, 0.00), "Unhealthy for sensitive groups"), (200, (1.00, 0.00, 0.00), "Unhealthy"),
        (300, (0.56, 0.25, 0.59), "Very unhealthy"), (Double.infinity, (0.49, 0.00, 0.14), "Hazardous"),
    ]

    static func blend(_ stops: [(Double, RGB)], at value: Double) -> RGB {
        guard let first = stops.first, let last = stops.last else { return (0, 0, 0) }
        if value <= first.0 { return first.1 }
        if value >= last.0 { return last.1 }
        for index in 1..<stops.count where value <= stops[index].0 {
            let low = stops[index - 1], high = stops[index]
            let t = (value - low.0) / (high.0 - low.0)
            return (low.1.r + (high.1.r - low.1.r) * t, low.1.g + (high.1.g - low.1.g) * t, low.1.b + (high.1.b - low.1.b) * t)
        }
        return last.1
    }

    /// The colour for a value in the app's units.
    static func color(for layer: MapLayer, value: Double, units: Units) -> RGB {
        switch layer {
        case .temperature:
            return blend(temperatureStops, at: units == .imperial ? value : value * 9 / 5 + 32)
        case .wind:
            return blend(windStops, at: units == .imperial ? value : value / 1.609)
        case .air:
            return (airBands.first { value <= $0.0 } ?? airBands[airBands.count - 1]).1
        case .rain:
            return (0, 0, 0)
        }
    }

    static func airWord(_ value: Double) -> String {
        (airBands.first { value <= $0.0 } ?? airBands[airBands.count - 1]).2
    }

    /// One plain line for children about what an air quality number means.
    static func airAdvice(_ value: Double) -> String {
        switch value {
        case ..<51: return "Great air for playing outside."
        case ..<101: return "The air is okay for most people."
        case ..<151: return "Some people may want to take it easy outside."
        default: return "The air is not clean today. Ask a grown-up before playing outside."
        }
    }

    /// A point on the map as the weather service accepts it. Past the date line the map repeats sideways and gives
    /// longitudes such as -200 or 190, which the service refuses (the whole layer then failed): they are brought
    /// back into -180 to 180. Latitude stays inside -85 to 85, as far as the map goes.
    static func servicePoint(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        let lat = latitude.isFinite ? min(max(latitude, -85), 85) : 0
        guard longitude.isFinite else { return (lat, 0) }
        var lon = (longitude + 180).truncatingRemainder(dividingBy: 360)
        if lon < 0 { lon += 360 }
        return (lat, lon - 180)
    }

    /// The value at a point inside the grid (x and y from 0 to 1, y downwards), blended from the four nearest points.
    /// Missing points are left out of the blend; nil when all four are missing.
    static func sample(_ field: GridField, x: Double, y: Double) -> Double? {
        guard field.columns > 1, field.rows > 1, field.values.count == field.columns * field.rows else { return nil }
        guard x.isFinite, y.isFinite else { return nil }   // `Int(_:)` of a number that is not one stops the app
        let fx = min(max(x, 0), 1) * Double(field.columns - 1)
        let fy = min(max(y, 0), 1) * Double(field.rows - 1)
        let x0 = min(Int(fx), field.columns - 2), y0 = min(Int(fy), field.rows - 2)
        let tx = fx - Double(x0), ty = fy - Double(y0)
        // No list of corners is built here: this runs for every pixel of the layer's picture (some 19,000 times).
        var total = 0.0, weight = 0.0
        func add(_ cx: Int, _ cy: Int, _ w: Double) {
            if let value = field.values[cy * field.columns + cx], value.isFinite {
                total += value * w
                weight += w
            }
        }
        add(x0, y0, (1 - tx) * (1 - ty))
        add(x0 + 1, y0, tx * (1 - ty))
        add(x0, y0 + 1, (1 - tx) * ty)
        add(x0 + 1, y0 + 1, tx * ty)
        return weight > 0.0001 ? total / weight : nil
    }

    /// A soft colour picture of the field, ready to lay over the map.
    static func image(for field: GridField, units: Units, width: Int = 160, height: Int = 120) -> CGImage? {
        guard width > 1, height > 1 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let alpha = 0.62
        for py in 0..<height {
            for px in 0..<width {
                guard let value = sample(field, x: Double(px) / Double(width - 1), y: Double(py) / Double(height - 1)) else { continue }
                let c = color(for: field.layer, value: value, units: units)
                let i = (py * width + px) * 4
                // Premultiplied alpha.
                bytes[i] = UInt8(max(0, min(255, c.r * alpha * 255)))
                bytes[i + 1] = UInt8(max(0, min(255, c.g * alpha * 255)))
                bytes[i + 2] = UInt8(max(0, min(255, c.b * alpha * 255)))
                bytes[i + 3] = UInt8(alpha * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Colours and end labels for a layer's key, in the app's units.
    static func legend(for layer: MapLayer, units: Units) -> (colors: [RGB], low: String, high: String) {
        switch layer {
        case .temperature:
            let low = Fmt.temp(units == .imperial ? -10 : -23), high = Fmt.temp(units == .imperial ? 105 : 41)
            return (temperatureStops.map(\.1), low, high)
        case .wind:
            return (windStops.map(\.1), "Calm", units == .imperial ? "45 mph" : "72 km/h")
        case .air:
            return (airBands.map(\.1), "Good", "Hazardous")
        case .rain:
            return ([], "", "")
        }
    }
}
