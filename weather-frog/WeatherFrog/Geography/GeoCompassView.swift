import SwiftUI

// Geography Animals: Compass and directions (W6, spec 3.3). A compass rose drawn in code beside the map.
// "Which way?": "The ship is at Colón. Which way is Panama City?" with 4 arrows (b1, b2) or 8 (b3, b4); the right
// arrow is the compass point nearest the true bearing, worked out on the sphere (GeoMath.bearingDegrees).
// "Go that way": an animal stands on a place; the child picks a direction and the animal walks to the nearest
// place in that sector. b4 also sees the bearing in degrees and the distance in km. Nothing is counted.

/// The pure rules of the compass game, for tests.
enum GeoCompass {
    static let order4 = ["N", "E", "S", "W"]
    static let order8 = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    static func points(for band: GeoBand) -> Int { band >= .b3 ? 8 : 4 }
    static func directions(for band: GeoBand) -> [String] { points(for: band) == 8 ? order8 : order4 }

    /// 0 for N, 45 for NE, ... 315 for NW.
    static func angle(of direction: String) -> Double {
        Double(order8.firstIndex(of: direction) ?? 0) * 45
    }

    /// Words for a point ("south-east"), from GeoMath.compassWords.
    static func word(_ direction: String) -> String { GeoMath.compassWords[direction] ?? direction }

    /// SF Symbol arrow for a direction.
    static func symbol(_ direction: String) -> String {
        switch direction {
        case "N": return "arrow.up"
        case "NE": return "arrow.up.right"
        case "E": return "arrow.right"
        case "SE": return "arrow.down.right"
        case "S": return "arrow.down"
        case "SW": return "arrow.down.left"
        case "W": return "arrow.left"
        default: return "arrow.up.left"
        }
    }

    /// The places a band may use.
    static func places(_ country: GeoCountry, band: GeoBand) -> [GeoPlace] {
        country.map.places.filter { $0.shows(band) }
    }

    /// Every ordered pair of places at least 0.3 degrees apart (spec 3.3).
    static func pairs(_ country: GeoCountry, band: GeoBand) -> [(from: GeoPlace, to: GeoPlace)] {
        let ps = places(country, band: band)
        var out: [(from: GeoPlace, to: GeoPlace)] = []
        for a in ps {
            for b in ps where a.id != b.id && hypot(a.lon - b.lon, a.lat - b.lat) >= 0.3 {
                out.append((a, b))
            }
        }
        return out
    }

    /// The right answer: the compass point nearest the true bearing from `from` to `to`.
    static func answer(from: GeoPlace, to: GeoPlace, points: Int) -> String {
        let deg = GeoMath.bearingDegrees(from.at, to.at)
        return points == 8 ? GeoMath.compass8(deg) : GeoMath.compass4(deg)
    }

    /// True when two 8-point directions sit side by side ("Close!").
    static func isNeighbour(_ a: String, _ b: String) -> Bool {
        guard let i = order8.firstIndex(of: a), let j = order8.firstIndex(of: b), i != j else { return false }
        let d = abs(i - j)
        return d == 1 || d == 7
    }

    static func hasShip(_ place: GeoPlace) -> Bool { place.kind == "port" }

    /// The question. A ship only stands at a place on the water's edge; elsewhere the child is there.
    static func question(from: GeoPlace, to: GeoPlace) -> String {
        let start = hasShip(from) ? "The ship is at" : "You are at"
        return "\(start) \(from.name). Which way is \(to.name)?"
    }

    /// Feedback words for a choice. Nothing is called wrong: the right way is simply shown.
    static func feedback(chosen: String, right: String, to: GeoPlace, from: GeoPlace, points: Int) -> String {
        if chosen == right { return "Yes! \(to.name) is \(word(right)) of \(from.name)." }
        if points == 8 && isNeighbour(chosen, right) { return "Close! It is \(word(right))." }
        return "\(to.name) is \(word(right)) of \(from.name). Look at the glowing arrow."
    }

    /// "Go that way": the nearest place whose bearing lies in the direction's sector (90 degrees wide with
    /// 4 points, 45 with 8), or nil when there is none.
    static func step(from: GeoPlace, direction: String, places: [GeoPlace], points: Int) -> GeoPlace? {
        let centre = angle(of: direction)
        let half = points == 8 ? 22.5 : 45.0
        return places
            .filter { $0.id != from.id && hypot($0.lon - from.lon, $0.lat - from.lat) > 0.0001 }
            .filter {
                let b = GeoMath.bearingDegrees(from.at, $0.at)
                let diff = abs(((b - centre).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180)
                return diff <= half
            }
            .min { GeoMath.haversineKm(from.at, $0.at) < GeoMath.haversineKm(from.at, $1.at) }
    }

    /// b4 line: "Bearing 135°, about 60 km."
    static func bearingLine(from: GeoPlace, to: GeoPlace) -> String {
        let deg = Int(GeoMath.bearingDegrees(from.at, to.at).rounded()) % 360
        let km = GeoMath.haversineKm(from.at, to.at)
        let rounded = km < 10 ? max(1, Int(km.rounded())) : Int((km / 10).rounded() * 10)
        return "Bearing \(deg)°, about \(rounded) km."
    }
}

struct GeoCompassView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Mode: String, CaseIterable, Identifiable { case which = "Which way?", walk = "Go that way"; var id: String { rawValue } }

    @State private var mode: Mode = .which
    @State private var pairIndex = 0
    @State private var chosen: String?
    @State private var walker: GeoPlace?
    @State private var walkLine = ""
    @State private var lastWalk: (from: GeoPlace, to: GeoPlace)?
    @State private var rounds = 0
    @State private var order: [Int] = []

    init(country: GeoCountry) { self.country = country }

    private var band: GeoBand { store.band ?? .b1 }
    private var points: Int { GeoCompass.points(for: band) }
    private var pairs: [(from: GeoPlace, to: GeoPlace)] { GeoCompass.pairs(country, band: band) }
    private var pair: (from: GeoPlace, to: GeoPlace)? {
        guard !pairs.isEmpty else { return nil }
        let i = order.isEmpty ? pairIndex : order[pairIndex % order.count]
        return pairs[i % pairs.count]
    }
    private var animal: String? { country.parts.animals?.list.first?.animal }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Game", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                switch mode {
                case .which: whichWay
                case .walk: goThatWay
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Compass")
        .onAppear {
            if order.isEmpty { order = Array(pairs.indices).shuffled() }
            if walker == nil { walker = GeoCompass.places(country, band: band).first { $0.kind == "capital" } ?? GeoCompass.places(country, band: band).first }
        }
    }

    // MARK: Which way?

    @ViewBuilder private var whichWay: some View {
        if let pair {
            let right = GeoCompass.answer(from: pair.from, to: pair.to, points: points)
            VStack(alignment: .leading, spacing: 8) {
                Text(GeoCompass.question(from: pair.from, to: pair.to))
                    .font(band == .b1 ? .title2.weight(.bold) : .title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                if let chosen {
                    Text(GeoCompass.feedback(chosen: chosen, right: right, to: pair.to, from: pair.from, points: points))
                        .font(.body)
                    if band == .b4 {
                        Text(GeoCompass.bearingLine(from: pair.from, to: pair.to)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                ReadItButton(id: "geo-compass-\(pair.from.id)-\(pair.to.id)",
                             parts: { [GeoCompass.question(from: pair.from, to: pair.to)] })
            }
            .padding(.horizontal)

            HStack(alignment: .center, spacing: 10) {
                GeoMapView(country: country, band: band, layers: [.places, .lines], highlight: nil,
                           markers: [GeoMapMarker(id: "ship", at: pair.from.at, label: pair.from.name,
                                                  pic: GeoCompass.hasShip(pair.from) ? "emoji:🚢" : "emoji:🧒"),
                                     GeoMapMarker(id: "goal", at: pair.to.at, label: pair.to.name, pic: nil)],
                           paths: chosen == nil ? [] : [GeoMapPath(id: "way", points: [pair.from.at, pair.to.at], dashed: true)],
                           interactive: false)
                GeoCompassRose(points: points)
                    .frame(width: 96)
            }
            .padding(.horizontal)

            arrowPad(highlight: chosen == nil ? nil : right) { dir in
                chosen = dir
                AccessibilityNotification.Announcement(GeoCompass.feedback(chosen: dir, right: right, to: pair.to, from: pair.from, points: points)).post()
            }

            if chosen != nil {
                Button {
                    chosen = nil
                    pairIndex += 1
                    rounds += 1
                    if rounds == 3 { store.markSeen("where", in: country.iso2, need: country.stamp?.need ?? 5) }
                } label: {
                    Label("Another one", systemImage: "arrow.right.circle.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal)
            }
        } else {
            Text("This map needs two places far apart to play.").padding(.horizontal)
        }
    }

    // MARK: Go that way

    @ViewBuilder private var goThatWay: some View {
        if let walker {
            VStack(alignment: .leading, spacing: 8) {
                Text(walkLine.isEmpty ? "The animal is at \(walker.name). Which way should it go?" : walkLine)
                    .font(band == .b1 ? .title2.weight(.bold) : .title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                if band == .b4, let lastWalk {
                    Text(GeoCompass.bearingLine(from: lastWalk.from, to: lastWalk.to)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)

            HStack(alignment: .center, spacing: 10) {
                GeoMapView(country: country, band: band, layers: [.places, .lines], highlight: .place(walker.id),
                           markers: [GeoMapMarker(id: "walker", at: walker.at, label: walker.name,
                                                  pic: animal.map { "animal:\($0):1" })],
                           paths: lastWalk.map { [GeoMapPath(id: "walk", points: [$0.from.at, $0.to.at], dashed: true)] } ?? [],
                           interactive: false)
                GeoCompassRose(points: points)
                    .frame(width: 96)
            }
            .padding(.horizontal)

            arrowPad(highlight: nil) { dir in walk(dir, from: walker) }
        } else {
            Text("This map has no places yet.").padding(.horizontal)
        }
    }

    private func walk(_ dir: String, from: GeoPlace) {
        let all = GeoCompass.places(country, band: band)
        if let next = GeoCompass.step(from: from, direction: dir, places: all, points: points) {
            lastWalk = (from, next)
            walkLine = "It walked \(GeoCompass.word(dir)) to \(next.name)."
            if reduceMotion { walker = next } else { withAnimation(.easeInOut(duration: 0.7)) { walker = next } }
            rounds += 1
            if rounds == 3 { store.markSeen("where", in: country.iso2, need: country.stamp?.need ?? 5) }
        } else {
            walkLine = "There is no place to the \(GeoCompass.word(dir)) on this map. Try another way."
        }
        AccessibilityNotification.Announcement(walkLine).post()
    }

    // MARK: Arrows

    /// 4 or 8 arrow buttons in a compass layout; `highlight` glows (the right way after a choice).
    private func arrowPad(highlight: String?, pick: @escaping (String) -> Void) -> some View {
        let grid: [[String?]] = points == 8
            ? [["NW", "N", "NE"], ["W", nil, "E"], ["SW", "S", "SE"]]
            : [[nil, "N", nil], ["W", nil, "E"], [nil, "S", nil]]
        return VStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { col in
                        if let dir = grid[row][col] {
                            Button { pick(dir) } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: GeoCompass.symbol(dir)).font(.title2.weight(.bold))
                                    Text(dir).font(.caption.weight(.bold))
                                }
                                .frame(width: 72, height: 60)
                                .background(highlight == dir ? GeoMapSupport.lit.opacity(0.6) : Color(.secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(highlight == dir ? Color.orange : Color.clear, lineWidth: 3))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(GeoCompass.word(dir))
                            .accessibilityAddTraits(highlight == dir ? .isSelected : [])
                        } else {
                            Color.clear.frame(width: 72, height: 60)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
