import SwiftUI

/// Arithmetic for "Bigger or smaller" (specification 3.6). Pure, on plain numbers, so it can be tested alone.
/// Distances are on the sphere (Earth radius 6371 km), never read off a map.
enum GeoCompareMath {
    static let earthKm = 6371.0
    static let milesPerKm = 0.621371
    static let squareMilesPerKm2 = 0.386102

    /// Great-circle distance in km between two points given as latitude and longitude in degrees.
    static func distanceKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = Double.pi / 180
        let dLat = (lat2 - lat1) * r, dLon = (lon2 - lon1) * r
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * r) * cos(lat2 * r) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthKm * asin(min(1, sqrt(a)))
    }

    /// Initial bearing from point 1 to point 2, 0..<360, 0 = north, 90 = east.
    static func bearing(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = Double.pi / 180
        let y = sin((lon2 - lon1) * r) * cos(lat2 * r)
        let x = cos(lat1 * r) * sin(lat2 * r) - sin(lat1 * r) * cos(lat2 * r) * cos((lon2 - lon1) * r)
        let deg = atan2(y, x) / r
        return (deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    static let compassWords8 = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]

    /// The nearest of the eight compass words.
    static func direction(_ degrees: Double) -> String {
        // Int() of a value that is not a number stops the app, so a broken place reads as "north".
        guard degrees.isFinite else { return compassWords8[0] }
        let i = Int(((degrees.truncatingRemainder(dividingBy: 360) + 360) / 45).rounded()) % 8
        return compassWords8[i]
    }

    /// Rounded to two significant figures: 5,234 -> 5,200; 87 -> 87; 0.4 -> 0.
    static func twoFigures(_ value: Double) -> Int {
        guard value.isFinite, value >= 1 else { return 0 }
        let power = pow(10, floor(log10(value)) - 1)
        return Int((value / power).rounded() * power)
    }

    static func grouped(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    /// "about 5,200 km" or "about 3,200 miles".
    static func distanceWords(km: Double, units: Units) -> String {
        let imperial = units == .imperial
        let n = twoFigures(imperial ? km * milesPerKm : km)
        return "about \(grouped(n)) \(imperial ? "miles" : "km")"
    }

    /// One dot stands for a round number of people (1, 2 or 5 times a power of ten) chosen so the larger row has at
    /// most `maxDots` dots. Each row has at least one dot when its number is above zero.
    static func dots(_ a: Double, _ b: Double, maxDots: Int = 40) -> (a: Int, b: Int, perDot: Double) {
        let top = max(a, b, 1)
        let raw = top / Double(max(1, maxDots))
        let power = pow(10, floor(log10(max(raw, 1))))
        var per = power
        for step in [1.0, 2, 5, 10] where step * power >= raw { per = step * power; break }
        func count(_ x: Double) -> Int { x <= 0 ? 0 : max(1, min(maxDots, Int((x / per).rounded()))) }
        return (count(a), count(b), per)
    }

    /// People per km2, whole number.
    static func density(pop: Double, areaKm2: Double) -> Int {
        guard areaKm2 > 0, pop >= 0 else { return 0 }
        return Int((pop / areaKm2).rounded())
    }

    /// "smaller than", "bigger than" or "about the same size as" (within 10%).
    static func sizeWord(_ mine: Double, _ other: Double) -> String {
        guard mine > 0, other > 0 else { return "" }
        if abs(mine - other) / max(mine, other) < 0.1 { return "about the same size as" }
        return mine < other ? "smaller than" : "bigger than"
    }

    /// "more people than", "fewer people than" or "about as many people as" (within 10%).
    static func peopleWord(_ mine: Double, _ other: Double) -> String {
        guard mine > 0, other > 0 else { return "" }
        if abs(mine - other) / max(mine, other) < 0.1 { return "about as many people as" }
        return mine < other ? "fewer people than" : "more people than"
    }

    /// How many times larger the bigger number is, when that is at least 2 ("about 15 times"); nil otherwise.
    static func times(_ a: Double, _ b: Double) -> Int? {
        guard a > 0, b > 0 else { return nil }
        let r = max(a, b) / min(a, b)
        guard r >= 2 else { return nil }
        return r < 10 ? Int(r.rounded()) : twoFigures(r)
    }

    /// Width and height in km of the box around a set of rings of [lon, lat] points.
    static func boxKm(_ rings: [[(lon: Double, lat: Double)]]) -> CGSize {
        let pts = rings.flatMap { $0 }
        guard let w = pts.map(\.lon).min(), let e = pts.map(\.lon).max(),
              let s = pts.map(\.lat).min(), let n = pts.map(\.lat).max() else { return .zero }
        let mid = (s + n) / 2 * Double.pi / 180
        return CGSize(width: (e - w) * 111.32 * cos(mid), height: (n - s) * 110.57)
    }
}

/// The country's outline drawn to fit its rect (equirectangular, `x = lon * cos(mid latitude)`), for the area card.
private struct GeoCompareOutline: Shape {
    let rings: [[(lon: Double, lat: Double)]]

    func path(in rect: CGRect) -> Path {
        let pts = rings.flatMap { $0 }
        guard let w = pts.map(\.lon).min(), let e = pts.map(\.lon).max(),
              let s = pts.map(\.lat).min(), let n = pts.map(\.lat).max() else { return Path() }
        let k = cos((s + n) / 2 * Double.pi / 180)
        let spanX = max((e - w) * k, 1e-9), spanY = max(n - s, 1e-9)
        let scale = min(rect.width / spanX, rect.height / spanY)
        var p = Path()
        for ring in rings where ring.count >= 3 {
            let mapped = ring.map { CGPoint(x: rect.minX + ($0.lon - w) * k * scale, y: rect.minY + (n - $0.lat) * scale) }
            p.addLines(mapped)
            p.closeSubpath()
        }
        return p
    }
}

/// "Bigger or smaller" (3.6): area, people, and how far. Nothing about the child's place is sent anywhere: it is
/// arithmetic on the device.
struct GeoCompareView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @State private var otherA2: String?

    init(country: GeoCountry) {
        self.country = country
    }

    private var band: GeoBand { store.band ?? .b2 }
    private var world: GeoWorld? { GeoLibrary.world }
    private var mine: GeoWorldEntry? { world.flatMap { GeoLibrary.entry(country.iso2.uppercased(), in: $0) } }
    private var home: GeoWorldEntry? {
        guard let world, let entry = GeoLibrary.homeEntry(for: model.selectedPlace, in: world),
              entry.a2.lowercased() != country.iso2.lowercased() else { return nil }
        return entry
    }

    /// The child's own country first (when it can be told), then `compare.with`; never this country twice.
    private var choices: [GeoWorldEntry] {
        guard let world else { return [] }
        var out: [GeoWorldEntry] = []
        if let home { out.append(home) }
        for a2 in country.compare?.with ?? [] {
            guard let e = GeoLibrary.entry(a2, in: world), e.a2.lowercased() != country.iso2.lowercased(),
                  !out.contains(where: { $0.a2 == e.a2 }) else { continue }
            out.append(e)
        }
        return out
    }

    private var other: GeoWorldEntry? {
        choices.first { $0.a2 == otherA2 } ?? choices.first
    }

    private var rings: [[(lon: Double, lat: Double)]] {
        country.map.outline.map { ring in ring.map { (lon: $0.lon, lat: $0.lat) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if choices.count > 1 { chips }
                if let mine, let other {
                    areaCard(mine, other)
                    peopleCard(mine, other)
                }
                farCard
                Color.clear.frame(height: 1)
                    .onAppear { store.markSeen("where", in: country.iso2, need: country.stamp?.need ?? 5) }
            }
            .padding()
        }
        .navigationTitle("Bigger or smaller")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(choices) { e in
                    let on = e.a2 == other?.a2
                    Button {
                        otherA2 = e.a2
                    } label: {
                        Text(e.name)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                            .foregroundStyle(on ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .accessibilityLabel("Compare with")
    }

    // MARK: Area

    private func areaText(_ km2: Double) -> String {
        let metric = GeoLibrary.about(km2) + " km²"
        let imperial = GeoLibrary.about(km2 * GeoCompareMath.squareMilesPerKm2) + " square miles"
        let first = model.units == .imperial ? imperial : metric
        return band >= .b4 ? "\(first) (\(model.units == .imperial ? metric : imperial))" : first
    }

    @ViewBuilder private func areaCard(_ mine: GeoWorldEntry, _ other: GeoWorldEntry) -> some View {
        card("Area", symbol: "square.dashed") {
            let word = GeoCompareMath.sizeWord(mine.area, other.area)
            if !word.isEmpty {
                Text("\(mine.name) is \(word) \(other.name).").font(.headline)
            }
            if band >= .b2, let t = GeoCompareMath.times(mine.area, other.area) {
                Text("\(mine.area > other.area ? mine.name : other.name) is about \(t) times as big.")
            }
            areaPicture(mine, other)
            if band >= .b3 {
                Text("\(mine.name): \(areaText(mine.area))")
                Text("\(other.name): \(areaText(other.area))")
            }
        }
    }

    /// The outline and a square with the other country's area, at the same scale.
    private func areaPicture(_ mine: GeoWorldEntry, _ other: GeoWorldEntry) -> some View {
        let box = GeoCompareMath.boxKm(rings)
        let side = sqrt(max(other.area, 0))
        let largest = max(box.width, box.height, side, 1)
        let maxPt: CGFloat = 150
        let s = maxPt / largest
        return HStack(alignment: .bottom, spacing: 20) {
            VStack {
                GeoCompareOutline(rings: rings)
                    .fill(Color.green.opacity(0.7))
                    .overlay(GeoCompareOutline(rings: rings).stroke(Color.primary.opacity(0.6), lineWidth: 1))
                    .frame(width: max(4, box.width * s), height: max(4, box.height * s))
                Text(mine.name).font(.caption)
            }
            VStack {
                Rectangle()
                    .fill(Color.blue.opacity(0.35))
                    .overlay(Rectangle().stroke(Color.primary.opacity(0.6), lineWidth: 1))
                    .frame(width: max(4, side * s), height: max(4, side * s))
                Text("\(other.name) as a square").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, minHeight: maxPt + 24, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("\(mine.name)'s shape beside a square as big as \(other.name), drawn to the same scale")
    }

    // MARK: People

    @ViewBuilder private func peopleCard(_ mine: GeoWorldEntry, _ other: GeoWorldEntry) -> some View {
        card("People", symbol: "person.3.fill") {
            let word = GeoCompareMath.peopleWord(Double(mine.pop), Double(other.pop))
            if !word.isEmpty {
                Text("\(mine.name) has \(word) \(other.name).").font(.headline)
            }
            let d = GeoCompareMath.dots(Double(mine.pop), Double(other.pop))
            if band >= .b2 {
                Text("One dot is \(GeoLibrary.about(d.perDot)) people.").font(.subheadline)
            }
            dotRow(mine.name, d.a)
            dotRow(other.name, d.b)
            if band >= .b3 {
                Text("\(mine.name): \(GeoLibrary.about(Double(mine.pop))) (\(String(mine.popYear)))")
                Text("\(other.name): \(GeoLibrary.about(Double(other.pop))) (\(String(other.popYear)))")
            }
            if band >= .b4 {
                Text("People per km²: \(mine.name) \(GeoCompareMath.density(pop: Double(mine.pop), areaKm2: mine.area)), \(other.name) \(GeoCompareMath.density(pop: Double(other.pop), areaKm2: other.area))")
            }
        }
    }

    private func dotRow(_ name: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption.weight(.semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(8), spacing: 3), count: 20), alignment: .leading, spacing: 3) {
                ForEach(0..<count, id: \.self) { _ in
                    Image(systemName: "person.fill").font(.system(size: 8))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(count) \(count == 1 ? "dot" : "dots")")
    }

    // MARK: How far

    @ViewBuilder private var farCard: some View {
        card("How far", symbol: "location.north.line.fill") {
            if let place = model.selectedPlace, let target = capital {
                let km = GeoCompareMath.distanceKm(lat1: place.latitude, lon1: place.longitude, lat2: target.lat, lon2: target.lon)
                let deg = GeoCompareMath.bearing(lat1: place.latitude, lon1: place.longitude, lat2: target.lat, lon2: target.lon)
                Text("\(target.name) is \(GeoCompareMath.distanceWords(km: km, units: model.units)) \(GeoCompareMath.direction(deg)) of you.")
                    .font(.headline)
                if band >= .b4, deg.isFinite {
                    Text("Bearing \(Int(deg.rounded()))°, measured on the globe.").font(.subheadline)
                }
                worldLine(from: (place.longitude, place.latitude), to: (target.lon, target.lat))
            } else {
                Text("Add your place on the Forecast screen to see how far \(country.name) is from you.")
            }
        }
    }

    /// The capital (or the country's point) from world.json, else the live-weather point of the climate part.
    private var capital: (name: String, lat: Double, lon: Double)? {
        if let mine { return (mine.capital ?? mine.name, mine.lat, mine.lon) }
        if let p = country.parts.climate?.liveAt { return (p.name, p.lat, p.lon) }
        return nil
    }

    private func worldLine(from a: (Double, Double), to b: (Double, Double)) -> some View {
        let continents = GeoLibrary.shapes?.continents ?? []
        return Canvas { ctx, size in
            func pt(_ lon: Double, _ lat: Double) -> CGPoint {
                CGPoint(x: (lon + 180) / 360 * size.width, y: (90 - lat) / 180 * size.height)
            }
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.blue.opacity(0.18)))
            for shape in continents {
                for poly in shape.polys where poly.count >= 3 {
                    var p = Path()
                    p.addLines(poly.map { pt($0.lon, $0.lat) })
                    p.closeSubpath()
                    ctx.fill(p, with: .color(.green.opacity(0.45)))
                }
            }
            var line = Path()
            line.move(to: pt(a.0, a.1)); line.addLine(to: pt(b.0, b.1))
            ctx.stroke(line, with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
            for (q, c) in [(pt(a.0, a.1), Color.white), (pt(b.0, b.1), Color.red)] {
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8)), with: .color(c))
            }
        }
        .aspectRatio(2, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }

    private func card<C: View>(_ title: String, symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
