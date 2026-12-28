import SwiftUI

/// Arithmetic and words for the climate graph (specification 3.7). Pure: no views, no saved data.
enum GeoClimateMath {
    static let monthNames = ["January", "February", "March", "April", "May", "June",
                             "July", "August", "September", "October", "November", "December"]
    static let monthLetters = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"]

    /// True when there are twelve finite numbers of each kind.
    static func usable(_ months: GeoMonths?) -> Bool {
        guard let m = months else { return false }
        return m.tempC.count == 12 && m.rainMm.count == 12 && (m.tempC + m.rainMm).allSatisfy(\.isFinite)
    }

    static func name(_ month: Int) -> String {
        (1...12).contains(month) ? monthNames[month - 1] : ""
    }

    /// The month or months (1...12) with the most rain.
    static func wettest(_ rain: [Double]) -> [Int] {
        guard let top = rain.max() else { return [] }
        return rain.indices.filter { rain[$0] == top }.map { $0 + 1 }
    }

    /// The month or months (1...12) with the least rain.
    static func driest(_ rain: [Double]) -> [Int] {
        guard let low = rain.min() else { return [] }
        return rain.indices.filter { rain[$0] == low }.map { $0 + 1 }
    }

    /// The months of the drier season: the season in the data whose months have the least rain on average; with no
    /// seasons, the months with at most a quarter of the wettest month's rain.
    static func drySeason(_ seasons: [GeoSeason], rain: [Double]) -> Set<Int> {
        guard rain.count == 12 else { return [] }
        let usable = seasons.map { $0.months.filter { (1...12).contains($0) } }.filter { !$0.isEmpty }
        if usable.count >= 2,
           let best = usable.min(by: { mean($0, rain) < mean($1, rain) }) {
            return Set(best)
        }
        let top = rain.max() ?? 0
        return Set(rain.indices.filter { rain[$0] <= top / 4 }.map { $0 + 1 })
    }

    private static func mean(_ months: [Int], _ rain: [Double]) -> Double {
        months.map { rain[$0 - 1] }.reduce(0, +) / Double(max(1, months.count))
    }

    /// Degrees in the child's units, from °C.
    static func temperature(_ celsius: Double, units: Units) -> Double {
        units == .imperial ? celsius * 9 / 5 + 32 : celsius
    }

    /// Rain in the child's units, from mm: millimetres, or inches to one decimal.
    static func rain(_ mm: Double, units: Units) -> Double {
        units == .imperial ? (mm / 25.4 * 10).rounded() / 10 : mm.rounded()
    }

    static func rainWords(_ mm: Double, units: Units) -> String {
        let n = rain(mm, units: units)
        if units == .imperial { return String(format: "%.1f inches", n) }
        return "\(Int(n)) millimetres"
    }

    /// "October: 330 millimetres of rain, 27 degrees". `both` adds the other units in brackets (b4).
    static func spoken(month: Int, rainMm: Double, tempC: Double, units: Units, both: Bool = false) -> String {
        let t = Int(temperature(tempC, units: units).rounded())
        var text = "\(name(month)): \(rainWords(rainMm, units: units)) of rain, \(t) degrees"
        if both {
            let other: Units = units == .imperial ? .metric : .imperial
            text += " (\(rainWords(rainMm, units: other)), \(Int(temperature(tempC, units: other).rounded())) degrees)"
        }
        return text
    }

    /// "October has 320 millimetres more rain than February."
    static func difference(_ a: Int, _ b: Int, rain: [Double], units: Units) -> String {
        guard rain.count == 12, (1...12).contains(a), (1...12).contains(b) else { return "" }
        let more = max(0, rain[a - 1] - rain[b - 1])
        return "\(name(a)) has \(rainWords(more, units: units)) more rain than \(name(b))."
    }

    /// A tidy axis top: the next "nice" number at or above `value` (10, 20, 50, 100, 200, 500 ...).
    static func niceTop(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 10 }
        let power = pow(10, floor(log10(value)))
        for step in [1.0, 2, 2.5, 5, 10] where step * power >= value { return step * power }
        return 10 * power
    }
}

/// The climate graph reader, b3 and b4 (3.7): twelve rain bars and a temperature line with dots, both axes labelled,
/// every month reachable by VoiceOver. Gentle prompts with no score; a wrong tap shows where the right month is.
struct GeoClimateGraphView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @State private var picked: Int?
    @State private var prompt = 0
    @State private var reply = ""
    @State private var showRight: Set<Int> = []
    @State private var diffTapped: Set<Int> = []
    @State private var finished = false

    init(country: GeoCountry) {
        self.country = country
    }

    private var band: GeoBand { store.band ?? .b3 }
    private var climate: GeoClimatePart? { country.parts.climate }

    private enum Prompt: Equatable { case wettest, dry, difference, why }

    private var prompts: [Prompt] {
        guard band >= .b4 else { return [.wettest, .dry] }
        // "Why?" only when the data has a line to answer it; an empty "Why?" would look like a question left hanging.
        return whyLine.isEmpty ? [.wettest, .dry, .difference] : [.wettest, .dry, .difference, .why]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let months = climate?.months, GeoClimateMath.usable(months) {
                    content(months)
                } else {
                    Text("The climate numbers for this place are not here yet.")
                }
            }
            .padding()
        }
        .navigationTitle("Climate graph")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func content(_ months: GeoMonths) -> some View {
        if let place = months.place, !place.isEmpty {
            Text("The weather in \(place) through a usual year").font(.headline)
        }
        if months.check {
            Text("These numbers are still being checked.")
                .font(.footnote.italic())
        }
        promptCard(months)
        GeoClimateChart(months: months, units: model.units, picked: picked, glow: showRight.union(diffTapped),
                        youToday: model.selectedWeather?.current.temperature, both: band >= .b4) { month in
            tap(month, months)
        }
        .frame(height: 260)
        if let picked {
            Text(GeoClimateMath.spoken(month: picked, rainMm: months.rainMm[picked - 1], tempC: months.tempC[picked - 1],
                                       units: model.units, both: band >= .b4))
                .font(.body.weight(.semibold))
        }
        if let src = months.src, band >= .b4 {
            Text("Source: \(src)").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func promptCard(_ months: GeoMonths) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if finished {
                Text("You read the climate graph.").font(.headline)
            } else {
                Text(question(months)).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            if !reply.isEmpty {
                Text(reply).fixedSize(horizontal: false, vertical: true)
            }
            if !finished, readyForNext {
                Button(prompt + 1 < prompts.count ? "Next question" : "All done") { next() }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }

    private var current: Prompt? { prompt < prompts.count ? prompts[prompt] : nil }

    private func question(_ months: GeoMonths) -> String {
        let wet = GeoClimateMath.wettest(months.rainMm).first ?? 1
        let dry = GeoClimateMath.driest(months.rainMm).first ?? 1
        switch current {
        case .wettest: return "Tap the wettest month."
        case .dry: return "Tap a dry-season month."
        case .difference: return "How much more rain falls in \(GeoClimateMath.name(wet)) than in \(GeoClimateMath.name(dry))? Tap both months."
        case .why: return "Why?"
        case nil: return ""
        }
    }

    private var readyForNext: Bool {
        switch current {
        case .why: return true
        case nil: return false
        case .difference: return diffTapped.count >= 2
        default: return !reply.isEmpty && showRight.isEmpty
        }
    }

    private func tap(_ month: Int, _ months: GeoMonths) {
        picked = month
        let rain = months.rainMm
        let said = GeoClimateMath.spoken(month: month, rainMm: rain[month - 1], tempC: months.tempC[month - 1], units: model.units)
        switch current {
        case .wettest:
            let right = GeoClimateMath.wettest(rain)
            answer(month, right: Set(right), said: said, rightWord: "the wettest month")
        case .dry:
            let season = GeoClimateMath.drySeason(climate?.seasons ?? [], rain: rain)
            // Never an empty answer (rain much the same all year): then the driest month is the one that glows.
            let right = season.isEmpty ? Set(GeoClimateMath.driest(rain)) : season
            answer(month, right: right, said: said, rightWord: "a dry-season month")
        case .difference:
            let wet = GeoClimateMath.wettest(rain).first ?? 1
            let dry = GeoClimateMath.driest(rain).first ?? 1
            if month == wet || month == dry { diffTapped.insert(month) }
            if diffTapped.count >= 2 {
                reply = GeoClimateMath.difference(wet, dry, rain: rain, units: model.units)
            } else {
                reply = said + ". " + (diffTapped.isEmpty ? "Look for \(GeoClimateMath.name(wet)) and \(GeoClimateMath.name(dry))." : "Now tap the other month.")
            }
        default:
            reply = said + "."
        }
    }

    /// A right month: "Yes." and its numbers. Any other: its own numbers, then the right month glows ("Here it is.")
    /// and waits for a tap. Nothing is counted.
    private func answer(_ month: Int, right: Set<Int>, said: String, rightWord: String) {
        if right.contains(month) {
            showRight = []
            reply = "Yes. " + said + "."
        } else {
            showRight = right
            reply = "That is " + said + ". Here it is: " + rightWord + " glows. Tap it."
        }
    }

    private func next() {
        reply = ""
        showRight = []
        diffTapped = []
        if prompt + 1 < prompts.count {
            prompt += 1
            if current == .why { reply = whyLine }
        } else {
            finished = true
            store.markSeen("climate", in: country.iso2, need: country.stamp?.need ?? 5)
        }
    }

    /// One "Why?" line from the climate facts: the last fact shown at this band.
    private var whyLine: String {
        guard let fact = (climate?.facts ?? []).last(where: { $0.shows(band) }) else { return "" }
        return fact.text.text(band)
    }
}

/// The graph itself: bars for rain (left axis), a line with dots for temperature (right axis), month letters along
/// the bottom, and one VoiceOver button per month.
struct GeoClimateChart: View {
    let months: GeoMonths
    let units: Units
    var picked: Int?
    var glow: Set<Int> = []
    /// Today's temperature at the child's place, already in `units`, or nil.
    var youToday: Double?
    var both = false
    var onTap: (Int) -> Void = { _ in }

    /// Exactly twelve finite numbers (missing or broken months read as 0), so no index below can ever fall off the
    /// end and no axis is worked out from a value that is not a number.
    static func twelve(_ list: [Double]) -> [Double] {
        let finite = list.prefix(12).map { $0.isFinite ? $0 : 0 }
        return finite + Array(repeating: 0, count: 12 - finite.count)
    }

    var body: some View {
        let rainMm = Self.twelve(months.rainMm), tempC = Self.twelve(months.tempC)
        let rain = rainMm.map { max(0, GeoClimateMath.rain($0, units: units)) }
        let temps = tempC.map { GeoClimateMath.temperature($0, units: units) }
        let youToday: Double? = self.youToday.flatMap { (value: Double) -> Double? in value.isFinite ? value : nil }
        let rainTop = GeoClimateMath.niceTop(rain.max() ?? 1)
        let all = temps + (youToday.map { [$0] } ?? [])
        let tLow = floor(((all.min() ?? 0) - 3) / 5) * 5
        let tHigh = ceil(((all.max() ?? 30) + 3) / 5) * 5
        let unitWord = units == .imperial ? "in" : "mm"
        let degWord = units == .imperial ? "°F" : "°C"

        VStack(spacing: 4) {
            HStack {
                Text("Rain (\(unitWord))").font(.caption2.weight(.semibold)).foregroundStyle(.blue)
                Spacer()
                Text("Temperature (\(degWord))").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
            }
            .accessibilityHidden(true)
            // The bars grow and the temperature line draws in once, the first time the graph is shown (at once with
            // Reduce Motion). The month buttons work from the start.
            GeoDrawIn(duration: 0.8) { grow in
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let inset: CGFloat = 30
                let plotW = max(1, w - inset * 2)
                let slot = plotW / 12
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, _ in
                        // Axes.
                        var axes = Path()
                        axes.move(to: CGPoint(x: inset, y: 0)); axes.addLine(to: CGPoint(x: inset, y: h))
                        axes.addLine(to: CGPoint(x: w - inset, y: h)); axes.addLine(to: CGPoint(x: w - inset, y: 0))
                        ctx.stroke(axes, with: .color(.secondary), lineWidth: 1)
                        // Rain bars.
                        for i in 0..<12 {
                            let bh = h * CGFloat(rain[i] / rainTop) * grow
                            let rect = CGRect(x: inset + slot * CGFloat(i) + slot * 0.15, y: h - bh, width: slot * 0.7, height: bh)
                            let lit = picked == i + 1 || glow.contains(i + 1)
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(.blue.opacity(lit ? 0.95 : 0.55)))
                            if glow.contains(i + 1) {
                                ctx.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 5), with: .color(.yellow), lineWidth: 3)
                            }
                        }
                        // Temperature line and dots.
                        func y(_ t: Double) -> CGFloat { h - h * CGFloat((t - tLow) / max(1, tHigh - tLow)) }
                        var line = Path()
                        for i in 0..<12 {
                            let p = CGPoint(x: inset + slot * (CGFloat(i) + 0.5), y: y(temps[i]))
                            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                        }
                        ctx.stroke(grow < 1 ? line.trimmedPath(from: 0, to: grow) : line, with: .color(.orange), lineWidth: 2.5)
                        for i in 0..<12 where CGFloat(i) / 11 <= grow + 0.001 {
                            let p = CGPoint(x: inset + slot * (CGFloat(i) + 0.5), y: y(temps[i]))
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.orange))
                        }
                        // "You, today" on the temperature axis.
                        if let you = youToday {
                            var mark = Path()
                            mark.move(to: CGPoint(x: inset, y: y(you))); mark.addLine(to: CGPoint(x: w - inset, y: y(you)))
                            ctx.stroke(mark, with: .color(.green), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                    }
                    // Axis numbers.
                    Text("\(Self.number(rainTop))").font(.caption2).position(x: inset / 2, y: 8)
                    Text("0").font(.caption2).position(x: inset / 2, y: h - 6)
                    Text("\(Int(tHigh))").font(.caption2).position(x: w - inset / 2, y: 8)
                    Text("\(Int(tLow))").font(.caption2).position(x: w - inset / 2, y: h - 6)
                    if let you = youToday {
                        let yy = h - h * CGFloat((you - tLow) / max(1, tHigh - tLow))
                        Text("You, today (one day is not a climate)")
                            .font(.caption2)
                            .padding(.horizontal, 4)
                            .background(.thinMaterial, in: Capsule())
                            .position(x: w / 2, y: max(10, yy - 10))
                    }
                    // One button per month, over its slot.
                    HStack(spacing: 0) {
                        ForEach(1...12, id: \.self) { m in
                            Button { onTap(m) } label: {
                                Color.clear.frame(width: slot, height: h).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(GeoClimateMath.spoken(month: m, rainMm: rainMm[m - 1], tempC: tempC[m - 1],
                                                                      units: units, both: both))
                            .accessibilityAddTraits(picked == m ? .isSelected : [])
                        }
                    }
                    .offset(x: inset)
                }
            }
            }
            HStack(spacing: 0) {
                ForEach(0..<12, id: \.self) { i in
                    Text(GeoClimateMath.monthLetters[i]).font(.caption2).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 30)
            .accessibilityHidden(true)
        }
    }

    private static func number(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}
