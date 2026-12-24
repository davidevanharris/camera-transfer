import SwiftUI

// Geography Animals: Find it (W6, spec 3.2). "Can you find Volcán Barú?" A tap within reach (max(24 pt, 6% of the
// map width), or inside the place's shape) makes it glow and an animal hops there. Any other tap names the spot
// tapped if it has a name, then the right place pulses with "Here it is." and waits. Nothing is counted: there is
// no score, no timer and no "wrong".

/// One thing to find.
struct GeoFindItTarget: Identifiable, Equatable {
    var id: String            // "place:<id>" or "region:<id>"
    var name: String
    var at: GeoLonLat
    var target: GeoMapTarget
    var text: GeoText?
    var poly: [GeoLonLat]?
    var animal: String?
}

/// The pure rules of Find it, for tests.
enum GeoFindIt {
    static let perSitting = 5

    static func target(_ p: GeoPlace) -> GeoFindItTarget {
        GeoFindItTarget(id: "place:\(p.id)", name: p.name, at: p.at, target: .place(p.id), text: p.text, poly: nil, animal: p.animal)
    }

    static func target(_ r: GeoRegion) -> GeoFindItTarget {
        GeoFindItTarget(id: "region:\(r.id)", name: r.name, at: r.labelAt, target: .region(r.id), text: r.text, poly: r.poly, animal: nil)
    }

    /// Everything that may be asked at this band: places that show at the band, and regions from b2 (b1 maps
    /// have no regions, spec 1.4).
    static func pool(_ country: GeoCountry, band: GeoBand) -> [GeoFindItTarget] {
        let places = country.map.places.filter { $0.shows(band) }.map(target)
        let regions = band >= .b2 ? country.map.regions.map(target) : []
        return places + regions
    }

    /// The places for one sitting: five (b1: two, the capital and one picture place), skipping `exclude` while
    /// there are enough others. `seed` makes the order repeatable.
    static func targets(_ country: GeoCountry, band: GeoBand, exclude: Set<String> = [], seed: UInt64 = 1) -> [GeoFindItTarget] {
        if band == .b1 {
            let places = country.map.places.filter { $0.shows(.b1) }
            var out: [GeoFindItTarget] = []
            if let capital = places.first(where: { $0.kind == "capital" }) { out.append(target(capital)) }
            let others = places.filter { $0.kind != "capital" }
            let picture = others.filter { $0.animal != nil } + others.filter { $0.animal == nil }
            let fresh = picture.filter { !exclude.contains("place:\($0.id)") }
            if let one = shuffled(fresh.isEmpty ? picture : fresh, seed: seed).first { out.append(target(one)) }
            return out
        }
        let all = pool(country, band: band)
        let fresh = shuffled(all.filter { !exclude.contains($0.id) }, seed: seed)
        let used = shuffled(all.filter { exclude.contains($0.id) }, seed: seed &+ 7)
        return Array((fresh + used).prefix(perSitting))
    }

    /// True when the tap is within reach of the target, or inside its shape. A region with no shape in the data
    /// counts when the tap is inside the country and that region's label is the nearest (spec 3.1).
    static func isHit(_ target: GeoFindItTarget, _ hit: GeoMapHit, in country: GeoCountry) -> Bool {
        if let poly = target.poly, poly.count > 2, GeoMath.pointInPolygon(hit.lonlat, poly) { return true }
        let proj = country.map.projection
        let a = GeoMath.project(target.at, proj), b = GeoMath.project(hit.lonlat, proj)
        let degrees = Double(hypot(a.x - b.x, a.y - b.y))
        if hit.scale > 0 {
            let reach = Double(GeoMapSupport.reach(mapWidth: CGFloat(hit.mapWidth))) / hit.scale
            if degrees <= reach { return true }
        } else if GeoMath.haversineKm(target.at, hit.lonlat) <= 15 {
            return true
        }
        if case .region(let id) = target.target, target.poly == nil {
            return GeoMath.inOutline(hit.lonlat, country) && GeoMath.nearestRegion(country, hit.lonlat)?.id == id
        }
        return false
    }

    static func question(_ target: GeoFindItTarget) -> String { "Can you find \(target.name)?" }
    static func missLine(_ hit: GeoMapHit) -> String {
        if let name = hit.name { return "That is \(name). Here it is." }
        return "Here it is."
    }
    static let endLine = "You found them all."

    /// The animal that hops: the place's own animal, else the first of the country's animals.
    static func hopper(for target: GeoFindItTarget?, in country: GeoCountry) -> String? {
        target?.animal ?? country.parts.animals?.list.first?.animal
    }

    /// A small repeatable shuffle (no randomness source needed in tests).
    static func shuffled<T>(_ items: [T], seed: UInt64) -> [T] {
        var state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        var out = items
        guard out.count > 1 else { return out }
        for i in stride(from: out.count - 1, to: 0, by: -1) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let j = Int((state >> 33) % UInt64(i + 1))
            out.swapAt(i, j)
        }
        return out
    }
}

struct GeoFindItView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable { case asking, showing, found, finished }

    @State private var targets: [GeoFindItTarget] = []
    @State private var index = 0
    @State private var phase: Phase = .asking
    @State private var message = ""
    @State private var asked: Set<String> = []
    @State private var sitting: UInt64 = UInt64.random(in: 1...UInt64.max / 2)
    @State private var hopTo: GeoLonLat?
    @State private var cheer = 0

    init(country: GeoCountry) { self.country = country }

    private var band: GeoBand { store.band ?? .b1 }
    private var current: GeoFindItTarget? { targets.indices.contains(index) ? targets[index] : nil }
    private var animalIDs: [String] {
        Array((country.parts.animals?.list ?? []).map(\.animal).prefix(3))
    }

    private var markers: [GeoMapMarker] {
        var out: [GeoMapMarker] = []
        if phase == .showing, let current { out.append(GeoMapMarker(id: "here", at: current.at, label: "Here it is.", pic: "ring")) }
        if let hopTo, let animal = GeoFindIt.hopper(for: current, in: country) {
            out.append(GeoMapMarker(id: "hopper", at: hopTo, label: "", pic: "animal:\(animal):1"))
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                prompt
                    .padding(.horizontal)
                if let current {
                    GeoMapView(country: country, band: band, layers: .forBand,
                               highlight: phase == .found ? current.target : nil,
                               markers: markers, labels: band == .b1 && phase != .asking, onTap: tap)
                        .padding(.horizontal)
                }
                controls
                    .padding(.horizontal)
                if !animalIDs.isEmpty {
                    GeoRewardStage(animalIDs: animalIDs, cheer: cheer)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Find it")
        .onAppear { if targets.isEmpty { newSitting() } }
    }

    // MARK: Pieces

    @ViewBuilder private var prompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            if phase == .finished {
                Text(GeoFindIt.endLine).font(.title2.weight(.bold))
            } else if let current {
                Text(GeoFindIt.question(current))
                    .font(band == .b1 ? .title.weight(.bold) : .title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if !message.isEmpty {
                    Text(message).font(band == .b1 ? .title3 : .body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ReadItButton(id: "geo-findit-\(current.id)", parts: { [GeoFindIt.question(current), message].filter { !$0.isEmpty } })
            } else {
                Text("There are no places to find on this map yet.").font(.body)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 10) {
            switch phase {
            case .asking, .showing:
                if let current {
                    // "Show me" is always there (3.2).
                    // VoiceOver users reach every place and region through the map's own elements.
                    wide("Show me", symbol: "eye") { showMe(current, hit: nil) }
                }
            case .found:
                wide(index + 1 < targets.count ? "Next place" : "Done", symbol: "arrow.right.circle.fill") { next() }
            case .finished:
                wide("More places", symbol: "arrow.clockwise") { newSitting() }
                wide("Back", symbol: "chevron.backward") { dismiss() }
            }
        }
    }

    private func wide(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
    }

    // MARK: Flow

    private func newSitting() {
        sitting = sitting &+ 1
        targets = GeoFindIt.targets(country, band: band, exclude: asked, seed: sitting)
        index = 0
        phase = targets.isEmpty ? .finished : .asking
        message = ""
        hopTo = nil
        if let current { announce(GeoFindIt.question(current)) }
    }

    private func tap(_ hit: GeoMapHit) {
        guard let current, phase == .asking || phase == .showing else { return }
        if GeoFindIt.isHit(current, hit, in: country) {
            found(current)
        } else if phase == .asking {
            showMe(current, hit: hit)
        }
        // While "Here it is." is showing, other taps simply wait for the right place.
    }

    private func showMe(_ target: GeoFindItTarget, hit: GeoMapHit?) {
        phase = .showing
        message = hit.map(GeoFindIt.missLine) ?? "Here it is."
        announce(message)
    }

    private func found(_ target: GeoFindItTarget) {
        phase = .found
        asked.insert(target.id)
        let line = target.text?.text(band) ?? ""
        message = line.isEmpty ? "You found \(target.name)!" : "You found \(target.name)! \(line)"
        hopTo = target.at
        cheer += 1
        announce(message)
    }

    private func next() {
        if index + 1 < targets.count {
            index += 1
            phase = .asking
            message = ""
            if let current { announce(GeoFindIt.question(current)) }
        } else {
            phase = .finished
            message = ""
            hopTo = nil
            // Finishing the activity explores its part (spec 3, common rules).
            store.markSeen("map", in: country.iso2, need: country.stamp?.need ?? 5)
            announce(GeoFindIt.endLine)
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
