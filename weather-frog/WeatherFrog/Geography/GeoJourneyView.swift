import SwiftUI
import UIKit

// Geography Animals: the Journey (spec 3.5, W8). For one entry in `journeys`: the route on the country map (zoomed to
// the path plus a margin), a ship, and the list of stops. "Go" moves the ship along `path` to the next stop, where
// its card opens. A stop of kind "lock" plays a side view drawn in code: gates close, water rises or falls by
// `steps` chambers to `level`, gates open. b2 and up tap "Fill" / "Empty" for each chamber; b1 watches and taps
// "Next". b3 and b4 see a level profile along the bottom. With less motion the ship jumps from stop to stop and the
// lock shows before and after pictures. The last stop ends with a cheer and marks `landuse` explored.
// Nothing here knows about any one country: every name, height and sentence comes from the data.

/// The journey's arithmetic, free of views so it can be tested.
struct GeoJourneyPlan {
    let path: [GeoLonLat]
    /// The stops that point inside the path, in path order (ties keep the file's order).
    let stops: [GeoStop]

    init(_ journey: GeoJourney) {
        let count = journey.path.count
        path = journey.path
        stops = journey.stops.enumerated()
            .filter { $0.element.at >= 0 && $0.element.at < count }
            .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
            .map(\.element)
    }

    var isPlayable: Bool { !stops.isEmpty }
    var lastIndex: Int { stops.count - 1 }

    func next(after index: Int) -> Int? {
        index + 1 < stops.count ? index + 1 : nil
    }

    /// Where stop `index` is on the map.
    func point(_ index: Int) -> GeoLonLat? {
        guard stops.indices.contains(index) else { return nil }
        return path[stops[index].at]
    }

    /// The piece of path the ship sails to reach stop `index` from the stop before it.
    func leg(to index: Int) -> [GeoLonLat] {
        guard stops.indices.contains(index) else { return [] }
        let end = stops[index].at
        let start = index > 0 ? stops[index - 1].at : end
        return Array(path[min(start, end)...max(start, end)])
    }

    /// The water height (metres above the sea) before stop `index`: the last earlier stop that gives one, else 0.
    func levelBefore(_ index: Int) -> Double {
        var i = min(index, stops.count) - 1
        while i >= 0 {
            if let level = stops[i].level { return level }
            i -= 1
        }
        return 0
    }

    /// The water height after stop `index`.
    func levelAfter(_ index: Int) -> Double {
        guard stops.indices.contains(index) else { return 0 }
        return stops[index].level ?? levelBefore(index)
    }

    /// How many chambers a stop has: 0 for anything that is not a lock; a lock has at least 1 (at most 6 are drawn).
    static func chambers(_ stop: GeoStop) -> Int {
        guard stop.kind == "lock" else { return 0 }
        return min(6, max(1, stop.steps ?? 1))
    }

    /// The heights for the profile along the bottom (b3 and up), one per stop.
    var profile: [(name: String, metres: Double)] {
        stops.indices.map { (stops[$0].name, levelAfter($0)) }
    }

    /// A height in the child's units: b3 "26 m" or "85 ft"; b4 adds the other unit in brackets.
    static func heightText(_ metres: Double, units: Units, band: GeoBand) -> String {
        let m = "\(Self.trim(metres)) m"
        let ft = "\(Int((metres * 3.28084).rounded())) ft"
        let mine = units == .imperial ? ft : m
        let other = units == .imperial ? m : ft
        return band >= .b4 ? "\(mine) (\(other))" : mine
    }

    /// The same height in words for screen readers.
    static func heightWords(_ metres: Double, units: Units) -> String {
        units == .imperial ? "\(Int((metres * 3.28084).rounded())) feet above the sea"
                           : "\(Self.trim(metres)) metres above the sea"
    }

    /// 26 -> "26", 16.5 -> "16.5".
    static func trim(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }
}

/// What the lock picture shows at one moment.
struct GeoLockState: Equatable {
    /// Water height in each bay, left to right: the water before the lock, each chamber, the water after.
    var waters: [Double]
    /// The bay the ship is in (1...chambers).
    var shipBay: Int
    var shipLevel: Double
    /// The gates are shut while water runs.
    var gatesClosed: Bool
}

/// A side view of a lock, drawn in code. `progress` runs 0 (before) to 1 (after) across all the chambers.
struct GeoLockDiagram: View, Animatable {
    let steps: Int
    let from: Double
    let to: Double
    var progress: Double

    init(steps: Int, from: Double, to: Double, progress: Double) {
        self.steps = steps
        self.from = from
        self.to = to
        self.progress = progress
    }

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// The water levels, the ship and the gates for a moment of the lock. Pure.
    static func state(steps: Int, from: Double, to: Double, progress: Double) -> GeoLockState {
        let n = max(1, steps)
        let p = min(max(progress.isFinite ? progress : 0, 0), 1)
        let levels = (0...n).map { from + (to - from) * Double($0) / Double(n) }
        let along = p * Double(n)
        let chamber = min(n - 1, Int(along))
        let f = along - Double(chamber)
        var waters = [levels[0]]
        for j in 0..<n {
            if j < chamber { waters.append(levels[j + 1]) }
            else if j == chamber { waters.append(levels[j] + (levels[j + 1] - levels[j]) * f) }
            else { waters.append(levels[j]) }
        }
        waters.append(levels[n])
        return GeoLockState(waters: waters, shipBay: chamber + 1, shipLevel: waters[chamber + 1],
                            gatesClosed: f > 0.02 && f < 0.98)
    }

    var body: some View {
        let s = Self.state(steps: steps, from: from, to: to, progress: progress)
        Canvas { context, size in
            Self.draw(s, in: &context, size: size, low: min(from, to), high: max(from, to))
        }
        .accessibilityElement()
        .accessibilityLabel("A lock with \(max(1, steps)) \(max(1, steps) == 1 ? "chamber" : "chambers"). "
                            + (s.gatesClosed ? "The gates are closed and the water is moving." : "The gates are open."))
    }

    private static func draw(_ s: GeoLockState, in context: inout GraphicsContext, size: CGSize, low: Double, high: Double) {
        let bays = s.waters.count
        guard bays > 0 else { return }
        let bayW = size.width / CGFloat(bays)
        let bottom = size.height - 6
        let span = max(1, high - low)
        func y(_ level: Double) -> CGFloat {
            bottom - size.height * 0.15 - CGFloat((level - low) / span) * size.height * 0.55
        }
        let wallTop = y(high) - size.height * 0.12

        // Sky and ground.
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xDDF1FB)))
        // Water, bay by bay.
        for (i, level) in s.waters.enumerated() {
            let rect = CGRect(x: CGFloat(i) * bayW, y: y(level), width: bayW, height: bottom - y(level))
            context.fill(Path(rect), with: .color(Color(hex: 0x4A90D9).opacity(0.85)))
        }
        context.fill(Path(CGRect(x: 0, y: bottom, width: size.width, height: size.height - bottom)),
                     with: .color(Color(hex: 0x8A6A45)))
        // Walls and gates between the bays.
        for i in 1..<bays {
            let x = CGFloat(i) * bayW
            let gate = Path(CGRect(x: x - 3, y: wallTop, width: 6, height: bottom - wallTop))
            if s.gatesClosed {
                context.fill(gate, with: .color(Color(hex: 0x3B3B3B)))
            } else {
                context.stroke(gate, with: .color(Color(hex: 0x3B3B3B).opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        // The ship floats on the water of its bay.
        let hullW = bayW * 0.7
        let hullH = max(8, size.height * 0.09)
        let cx = (CGFloat(s.shipBay) + 0.5) * bayW
        let ship = GeoJourneyShipShape().path(in: CGRect(x: cx - hullW / 2, y: y(s.shipLevel) - hullH * 1.9,
                                                         width: hullW, height: hullH * 2.2))
        context.fill(ship, with: .color(Color(hex: 0xC8442E)))
        context.stroke(ship, with: .color(.black.opacity(0.4)), lineWidth: 1)
    }
}

/// A ship drawn in code: a hull with a small cabin.
struct GeoJourneyShipShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        // Hull.
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + h * 0.55))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h * 0.55))
        p.addLine(to: CGPoint(x: rect.maxX - w * 0.12, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.08, y: rect.maxY))
        p.closeSubpath()
        // Cabin and funnel.
        p.addRect(CGRect(x: rect.minX + w * 0.55, y: rect.minY + h * 0.25, width: w * 0.28, height: h * 0.3))
        p.addRect(CGRect(x: rect.minX + w * 0.62, y: rect.minY, width: w * 0.08, height: h * 0.25))
        return p
    }
}

struct GeoJourneyView: View {
    let country: GeoCountry
    let journey: GeoJourney

    init(country: GeoCountry, journey: GeoJourney) {
        self.country = country
        self.journey = journey
    }

    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("calmScene") private var calm = false
    @AppStorage("animationSpeed") private var speed = 1.0

    @State private var current = 0
    @State private var shipAt: GeoLonLat?
    @State private var moving = false
    @State private var visited: Set<Int> = [0]
    /// Chambers done at the lock where the ship is.
    @State private var chambersDone = 0
    @State private var lockProgress: Double = 0
    @State private var lockBusy = false
    @State private var finished = false
    @State private var cheer = 0
    @State private var mover: Task<Void, Never>?
    @State private var started = false

    private var plan: GeoJourneyPlan { GeoJourneyPlan(journey) }
    private var band: GeoBand { store.band ?? .b2 }
    private var still: Bool { LangStageMotion.from(calm: calm, speed: speed, reduceMotion: reduceMotion) == .still }
    private var partTitle: String { GeoQuiz.partTitle(country, "landuse") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let intro = journey.intro?.text(band), !intro.isEmpty {
                    Text(intro).font(band <= .b2 ? .title3 : .body).fixedSize(horizontal: false, vertical: true)
                    if band <= .b2 { GeoReadButton(id: "geo-journey-\(journey.id)", text: intro) }
                }
                if plan.isPlayable {
                    map
                    stopCard
                    controls
                    if band >= .b3 { profile }
                    stopList
                } else {
                    Text("This trip is not ready yet.").font(.title3)
                }
                Button("Back to \(partTitle)") { dismiss() }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
            .padding()
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(journey.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            GeoRewardStage(animalIDs: GeoQuiz.stageAnimals(country), cheer: cheer)
                .padding(.horizontal)
                .padding(.bottom, 6)
        }
        .onAppear {
            guard !started else { return }
            started = true
            shipAt = plan.point(0)
            arrive(0, first: true)
        }
        .onDisappear { settleAfterLeaving() }
    }

    // MARK: Pieces

    private var map: some View {
        var markers: [GeoMapMarker] = plan.stops.indices.compactMap { i in
            plan.point(i).map { GeoMapMarker(id: "stop-\(plan.stops[i].id)", at: $0, label: plan.stops[i].name, pic: nil) }
        }
        if let shipAt {
            markers.append(GeoMapMarker(id: "ship", at: shipAt, label: "The ship", pic: "emoji:🚢"))
        }
        return GeoMapView(country: country, band: band, markers: markers,
                          paths: [GeoMapPath(id: "journey-\(journey.id)", points: journey.path, dashed: true)],
                          focus: GeoMath.bounds(of: journey.path, grow: 0.2))
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var currentStop: GeoStop? {
        plan.stops.indices.contains(current) ? plan.stops[current] : nil
    }

    @ViewBuilder
    private var stopCard: some View {
        if let stop = currentStop {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    GeoJourneyShipShape().fill(Color(hex: 0xC8442E)).frame(width: 34, height: 20).accessibilityHidden(true)
                    Text(stop.name).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                }
                if let text = stop.text?.text(band), !text.isEmpty {
                    Text(text).fixedSize(horizontal: false, vertical: true)
                    if band <= .b2 { GeoReadButton(id: "geo-stop-\(stop.id)", text: text) }
                }
                if GeoJourneyPlan.chambers(stop) > 0 { lock(stop) }
                if finished && current == plan.lastIndex {
                    Text("The ship made it all the way!").font(.headline)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    @ViewBuilder
    private func lock(_ stop: GeoStop) -> some View {
        let n = GeoJourneyPlan.chambers(stop)
        let from = plan.levelBefore(current)
        let to = plan.levelAfter(current)
        if still {
            HStack(spacing: 10) {
                VStack { GeoLockDiagram(steps: n, from: from, to: to, progress: 0).frame(height: 120); Text("Before") }
                VStack { GeoLockDiagram(steps: n, from: from, to: to, progress: 1).frame(height: 120); Text("After") }
            }
        } else {
            GeoLockDiagram(steps: n, from: from, to: to, progress: lockProgress)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        if band >= .b3 {
            Text("\(GeoJourneyPlan.heightText(from, units: model.units, band: band)) → \(GeoJourneyPlan.heightText(to, units: model.units, band: band))")
                .font(.subheadline.monospacedDigit())
                .accessibilityLabel("From \(GeoJourneyPlan.heightWords(from, units: model.units)) to \(GeoJourneyPlan.heightWords(to, units: model.units)).")
        }
    }

    private var lockPending: Bool {
        guard let stop = currentStop, !still else { return false }
        return chambersDone < GeoJourneyPlan.chambers(stop)
    }

    @ViewBuilder
    private var controls: some View {
        if let stop = currentStop {
            HStack(spacing: 12) {
                if lockPending && band >= .b2 {
                    let up = plan.levelAfter(current) >= plan.levelBefore(current)
                    Button(up ? "Fill" : "Empty") { doChamber(stop) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(lockBusy)
                        .accessibilityHint(up ? "Water runs in and lifts the ship" : "Water runs out and lowers the ship")
                } else if plan.next(after: current) != nil {
                    Button(band == .b1 ? "Next" : "Go") { go() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(moving || lockBusy)
                }
            }
            .frame(minHeight: 44)
        }
    }

    private var profile: some View {
        let rows = plan.profile
        let top = max(1, rows.map(\.metres).max() ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Water height").font(.subheadline.weight(.semibold))
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    VStack(spacing: 3) {
                        Text(GeoJourneyPlan.heightText(row.metres, units: model.units, band: band))
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.6)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(i == current ? Color(hex: 0xC8442E) : Color(hex: 0x4A90D9))
                            .frame(height: 6 + 60 * CGFloat(row.metres / top))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.name): \(GeoJourneyPlan.heightWords(row.metres, units: model.units))")
                }
            }
            .frame(height: 90, alignment: .bottom)
        }
    }

    private var stopList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Stops").font(.headline)
            ForEach(Array(plan.stops.enumerated()), id: \.offset) { i, stop in
                Button {
                    // A stop already reached can be read again; the ship stays where it is.
                    if visited.contains(i) && !moving && !lockBusy { showOnly(i) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: i == current ? "location.fill" : (visited.contains(i) ? "circle.fill" : "circle"))
                            .foregroundStyle(i == current ? Color(hex: 0xC8442E) : Color.secondary)
                            .accessibilityHidden(true)
                        Text(stop.name).foregroundStyle(visited.contains(i) ? Color.primary : Color.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(i == current ? "\(stop.name), the ship is here" : stop.name)
            }
        }
    }

    // MARK: Moving

    private func go() {
        guard let next = plan.next(after: current), !moving else { return }
        let leg = plan.leg(to: next)
        mover?.cancel()
        if still || leg.count < 2 {
            shipAt = plan.point(next)
            arrive(next)
            return
        }
        moving = true
        mover = Task { @MainActor in
            let frames = max(15, (leg.count - 1) * 20)
            for f in 1...frames {
                try? await Task.sleep(for: .milliseconds(40))
                if Task.isCancelled { return }
                shipAt = GeoMath.along(leg, Double(f) / Double(frames))
            }
            moving = false
            arrive(next)
        }
    }

    private func arrive(_ index: Int, first: Bool = false) {
        current = index
        visited.insert(index)
        chambersDone = 0
        lockProgress = 0
        guard let stop = currentStop else { return }
        if !first { UIAccessibility.post(notification: .announcement, argument: stop.name) }
        let n = GeoJourneyPlan.chambers(stop)
        if n > 0 && !still && band == .b1 {
            // b1 watches the whole lock, then taps "Next".
            playLock(n, from: 0)
        } else if n == 0 || still {
            finishIfLast()
        }
    }

    private func showOnly(_ index: Int) {
        guard index != current else { return }
        // Reading an earlier stop again: the card shows it, the lock is shown already done.
        current = index
        let n = currentStop.map(GeoJourneyPlan.chambers) ?? 0
        chambersDone = n
        lockProgress = 1
        shipAt = plan.point(index)
        // The ship carries on from here when "Go" is tapped.
    }

    private func doChamber(_ stop: GeoStop) {
        let n = GeoJourneyPlan.chambers(stop)
        guard chambersDone < n, !lockBusy else { return }
        playLock(n, from: chambersDone, only: 1)
    }

    /// Runs chambers `from...` (all of them, or `only` this many), one after another.
    private func playLock(_ n: Int, from start: Int, only: Int? = nil) {
        lockBusy = true
        let end = min(n, start + (only ?? n))
        mover?.cancel()
        mover = Task { @MainActor in
            for k in start..<end {
                withAnimation(.easeInOut(duration: 1.8)) { lockProgress = Double(k + 1) / Double(n) }
                try? await Task.sleep(for: .seconds(1.9))
                if Task.isCancelled { return }
                chambersDone = k + 1
            }
            lockBusy = false
            if chambersDone >= n { finishIfLast() }
        }
    }

    /// The screen went away (another tab, a sheet, the back button) while the ship sailed or a lock filled. The
    /// task is stopped; without also clearing `moving` and `lockBusy`, "Go" and "Fill" stayed greyed out for good
    /// when the child came back. The ship goes back to the stop it is at, and a lock shows the chambers done.
    private func settleAfterLeaving() {
        mover?.cancel()
        mover = nil
        if moving {
            moving = false
            shipAt = plan.point(current)
        }
        if lockBusy {
            lockBusy = false
            let n = currentStop.map(GeoJourneyPlan.chambers) ?? 0
            lockProgress = n > 0 ? Double(min(chambersDone, n)) / Double(n) : 0
        }
    }

    private func finishIfLast() {
        guard current == plan.lastIndex, !finished else { return }
        finished = true
        cheer = GeoReward.nextCheer(after: cheer, playing: .together)
        store.markSeen("landuse", in: country.iso2, need: country.stamp?.need ?? 5)
    }
}
