import SwiftUI
import UIKit

// Geography Animals: the gentle quiz at the end of a part (spec 3.10, W8). Items come from `country.quiz[part]`,
// filtered by band, at most four a sitting. Kinds: "choice" (2 to 4 buttons), "find" (tap a place on the map, with
// the same places as buttons under it), "month" (tap a month; b3 and up).
// A right answer glows, its `why` line shows and an animal on the stage does a trick. Any other answer: that button
// dims quietly, the right one glows with "Here it is." and its `why`, and the child taps it to go on.
// No counting, no "wrong", no timer. Every word shown comes from the data or is a plain instruction.

enum GeoQuiz {
    static let hereItIs = "Here it is."
    static let endTitle = GeoReward.finishLine
    static let emptyLine = "There are no questions here yet."
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                             "August", "September", "October", "November", "December"]

    /// The part titles used when the country file gives none (the same as the spec's parts table).
    static let defaultTitles: [String: String] = [
        "where": "Where is it?", "map": "Map", "land": "Land and water", "climate": "Weather and climate",
        "animals": "Animals", "people": "People and places", "landuse": "How people use the land",
        "history": "A little history", "flag": "Flag", "words": "Words"
    ]

    /// The quiz items for one part and band: those that show at this band and can really be asked, at most `max`.
    /// Items written for this band (the highest `minBand` that still shows) are chosen first, so an older child
    /// does not only meet the youngest band's questions; the chosen ones keep the file's order.
    static func items(_ country: GeoCountry, part: String, band: GeoBand, max: Int = 4) -> [GeoQuizItem] {
        let all = country.quiz[part] ?? []
        let usableItems = Array(all.filter { usable($0, band: band, country: country) }.enumerated())
        let chosen = usableItems
            .sorted { ($0.element.minBand ?? 1, -$0.offset) > ($1.element.minBand ?? 1, -$1.offset) }
            .prefix(Swift.max(0, max))
        return chosen.sorted { $0.offset < $1.offset }.map(\.element)
    }

    /// An item can be asked when it shows at the band and has what its kind needs.
    static func usable(_ item: GeoQuizItem, band: GeoBand, country: GeoCountry) -> Bool {
        guard item.shows(band) else { return false }
        switch item.kind {
        case "choice":
            guard case .choice(let id)? = item.answer else { return false }
            let shown = choices(item, band: band)
            return shown.count >= 2 && shown.contains { $0.id == id }
        case "find":
            return findTarget(item, country: country) != nil
        case "month":
            guard band >= .b3, case .month(let m)? = item.answer else { return false }
            return (1...12).contains(m)
        default:
            return false
        }
    }

    /// How many buttons a choice question has at most: b1 two, b2 and b3 three, b4 four.
    static func maxChoices(_ band: GeoBand) -> Int {
        switch band {
        case .b1: return 2
        case .b2, .b3: return 3
        case .b4: return 4
        }
    }

    /// The choices shown: those for the band, the answer always kept, trimmed to the band's number, and turned
    /// round by a fixed amount for each item so the answer is not always first (the same order every time).
    static func choices(_ item: GeoQuizItem, band: GeoBand) -> [GeoQuizChoice] {
        let answerID: String? = { if case .choice(let id)? = item.answer { return id } else { return nil } }()
        // One button per id: two choices with the same id in a file would confuse the list of buttons (SwiftUI
        // needs each id once) and both would count as the answer.
        var ids: Set<String> = []
        var shown = item.choices.filter { $0.shows(band) && ids.insert($0.id).inserted }
        let limit = maxChoices(band)
        while shown.count > limit, let drop = shown.lastIndex(where: { $0.id != answerID }) {
            shown.remove(at: drop)
        }
        guard shown.count > 1 else { return shown }
        let turn = stableNumber(item.id) % shown.count
        return Array(shown[turn...] + shown[..<turn])
    }

    /// A small steady number from an id (not Swift's hash, which changes between launches).
    static func stableNumber(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    }

    static func isRight(_ item: GeoQuizItem, choice id: String) -> Bool {
        if case .choice(let answer)? = item.answer { return answer == id }
        return false
    }

    static func isRight(_ item: GeoQuizItem, month: Int) -> Bool {
        if case .month(let answer)? = item.answer { return answer == month }
        return false
    }

    /// The place or region a "find" item asks for: (layer, id, name), or nil when the country has no such thing.
    static func findTarget(_ item: GeoQuizItem, country: GeoCountry) -> (layer: String, id: String, name: String)? {
        guard let target = item.target else { return nil }
        switch target.layer {
        case "places":
            guard let place = country.map.places.first(where: { $0.id == target.id }) else { return nil }
            return ("places", place.id, place.name)
        case "regions":
            guard let region = country.map.regions.first(where: { $0.id == target.id }) else { return nil }
            return ("regions", region.id, region.name)
        default:
            return nil
        }
    }

    /// The buttons under the map for a "find" item: the target and up to two others of the same layer
    /// (places that show at the band), in a fixed order. A map is never the only way to answer.
    static func findChoices(_ item: GeoQuizItem, country: GeoCountry, band: GeoBand) -> [(id: String, name: String)] {
        guard let target = findTarget(item, country: country) else { return [] }
        let others: [(id: String, name: String)]
        if target.layer == "places" {
            others = country.map.places.filter { $0.id != target.id && $0.shows(band) }.map { ($0.id, $0.name) }
        } else {
            others = country.map.regions.filter { $0.id != target.id }.map { ($0.id, $0.name) }
        }
        // Each id once (SwiftUI needs that for the buttons), and never a second button for the target.
        var ids: Set<String> = [target.id]
        let distinct = others.filter { !$0.id.isEmpty && ids.insert($0.id).inserted }
        var list = [(id: target.id, name: target.name)] + Array(distinct.prefix(band == .b1 ? 1 : 2))
        guard list.count > 1 else { return list }
        let turn = stableNumber(item.id) % list.count
        list = Array(list[turn...] + list[..<turn])
        return list
    }

    /// The title of a part, from the country file when it has one.
    static func partTitle(_ country: GeoCountry, _ part: String) -> String {
        let p = country.parts
        let given: String?
        switch part {
        case "where": given = p.where_?.title
        case "land": given = p.land?.title
        case "climate": given = p.climate?.title
        case "animals": given = p.animals?.title
        case "people": given = p.people?.title
        case "landuse": given = p.landuse?.title
        case "history": given = p.history?.title
        case "flag": given = p.flag?.title
        case "words": given = p.words?.title
        default: given = nil
        }
        if let given, !given.isEmpty { return given }
        return defaultTitles[part] ?? part.capitalized
    }

    /// The month name for 1...12.
    static func monthName(_ month: Int) -> String {
        (1...12).contains(month) ? monthNames[month - 1] : ""
    }

    /// Rain for a month in the child's units, for the month buttons ("330 mm", "13 in").
    static func rainText(_ mm: Double, units: Units) -> String {
        units == .imperial ? "\(Int((mm / 25.4).rounded())) in" : "\(Int(mm.rounded())) mm"
    }

    /// The animals for the stage: the country's own, at most three.
    static func stageAnimals(_ country: GeoCountry) -> [String] {
        (country.parts.animals?.list ?? []).map(\.animal)
    }
}

struct GeoQuizView: View {
    let country: GeoCountry
    let part: String
    let onDone: (() -> Void)?

    init(country: GeoCountry, part: String, onDone: (() -> Void)? = nil) {
        self.country = country
        self.part = part
        self.onDone = onDone
    }

    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var items: [GeoQuizItem] = []
    @State private var loaded = false
    @State private var index = 0
    /// The right answer has been tapped first time: its `why` shows and "Next" appears.
    @State private var solved = false
    /// Another answer was tapped: the right one glows and waits to be tapped.
    @State private var helped = false
    @State private var dimmed: Set<String> = []
    @State private var note: String?
    @State private var met: [String] = []
    @State private var finished = false
    @State private var cheer = 0

    private var band: GeoBand { store.band ?? .b2 }
    private var title: String { GeoQuiz.partTitle(country, part) }
    private var item: GeoQuizItem? { items.indices.contains(index) ? items[index] : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !loaded {
                    EmptyView()
                } else if finished {
                    endCard
                        .transition(stepTransition)
                } else if let item {
                    // Each question is its own view (the id), so the next one slides in fresh: nothing from the
                    // last one (a dimmed answer, a zoomed map) carries over. The ZStack keeps the old and new
                    // question on top of each other while they change, so the page does not jump.
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 18) { question(item) }
                            .id("geo-quiz-\(index)")
                            .transition(stepTransition)
                    }
                } else {
                    Text(GeoQuiz.emptyLine).font(.title3)
                    backButton
                }
            }
            .padding()
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            GeoRewardStage(animalIDs: GeoQuiz.stageAnimals(country), cheer: cheer)
                .padding(.horizontal)
                .padding(.bottom, 6)
        }
        .onAppear {
            guard !loaded else { return }
            items = GeoQuiz.items(country, part: part, band: band)
            loaded = true
        }
        // A light tap in the hand for a right answer; nothing for a wrong one (the glow shows the way instead).
        .sensoryFeedback(.success, trigger: solved) { _, now in now }
    }

    // MARK: Motion

    /// The next question comes in from the side; with Reduce Motion it simply fades.
    private var stepTransition: AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.asymmetric(insertion: AnyTransition.opacity.combined(with: .offset(x: 36)),
                                              removal: .opacity)
    }

    /// Changes made inside this animate (the glow, the dimming, the "why" card); instant with Reduce Motion.
    private func animate(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : GeoMotion.pop, change)
    }

    // MARK: One question

    @ViewBuilder
    private func question(_ item: GeoQuizItem) -> some View {
        let q = item.q.text(band)
        HStack(alignment: .top) {
            Text(q).font(band <= .b2 ? .title2.weight(.semibold) : .title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
        if band <= .b2 { GeoReadButton(id: "geo-quiz-\(item.id)", text: q) }

        switch item.kind {
        case "find": findBody(item)
        case "month": monthBody(item)
        default: choiceBody(item)
        }

        if let note {
            Text(note).font(.body).foregroundStyle(.secondary)
                .transition(.opacity)
        }
        if solved || helped, let why = item.why?.text(band), !why.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Color(hex: 0xE0A000)).accessibilityHidden(true)
                Text(why).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0xFFF4C7).opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            if band <= .b2 { GeoReadButton(id: "geo-why-\(item.id)", text: why) }
        }
        if solved {
            Button(index + 1 < items.count ? "Next" : "Finish") { advance() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(minHeight: 44)
                .transition(.opacity)
        }
    }

    private func choiceBody(_ item: GeoQuizItem) -> some View {
        let shown = GeoQuiz.choices(item, band: band)
        return VStack(spacing: 12) {
            ForEach(shown) { choice in
                let right = GeoQuiz.isRight(item, choice: choice.id)
                answerButton(key: choice.id, right: right,
                             label: choice.text?.text(band) ?? "", pic: choice.pic) {
                    tapped(choice.id, right: right, item: item)
                }
            }
        }
    }

    private func findBody(_ item: GeoQuizItem) -> some View {
        let target = GeoQuiz.findTarget(item, country: country)
        let lit: GeoMapTarget? = {
            guard let target, solved || helped else { return nil }
            return target.layer == "places" ? .place(target.id) : .region(target.id)
        }()
        return VStack(spacing: 12) {
            GeoMapView(country: country, band: band, highlight: lit) { hit in
                guard let target, !solved else { return }
                // A tap on open water or outside the country names nothing: it is not taken as an answer.
                guard hit.place != nil || hit.region != nil else { return }
                let tappedID = target.layer == "places" ? hit.place?.id : hit.region?.id
                if tappedID == target.id {
                    tapped(target.id, right: true, item: item)
                } else {
                    let name = hit.place?.name ?? hit.region?.name
                    note = name.map { "That is \($0)." }
                    tapped(tappedID ?? "map", right: false, item: item)
                }
            }
            .frame(height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            ForEach(GeoQuiz.findChoices(item, country: country, band: band), id: \.id) { choice in
                let right = choice.id == target?.id
                answerButton(key: choice.id, right: right, label: choice.name, pic: nil) {
                    note = nil
                    tapped(choice.id, right: right, item: item)
                }
            }
        }
    }

    private func monthBody(_ item: GeoQuizItem) -> some View {
        let months = country.parts.climate?.months
        let rain = (months?.rainMm.count == 12) ? months?.rainMm ?? [] : []
        let top = max(1, rain.max() ?? 1)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(1...12, id: \.self) { m in
                let right = GeoQuiz.isRight(item, month: m)
                let key = "m\(m)"
                Button { tapped(key, right: right, item: item) } label: {
                    VStack(spacing: 4) {
                        if !rain.isEmpty {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: 0x4A90D9))
                                .frame(width: 18, height: max(3, 60 * rain[m - 1] / top))
                                .frame(height: 60, alignment: .bottom)
                        }
                        Text(String(GeoQuiz.monthName(m).prefix(3))).font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 6)
                    .background(glowBackground(key: key, right: right))
                }
                .buttonStyle(.plain)
                .opacity(dimmed.contains(key) ? 0.45 : 1)
                .modifier(GeoQuizNudge(shake: dimmed.contains(key) && !reduceMotion ? 1 : 0))
                .scaleEffect(right && solved && !reduceMotion ? 1.06 : 1)
                .accessibilityLabel(rain.isEmpty ? GeoQuiz.monthName(m)
                                    : "\(GeoQuiz.monthName(m)): \(GeoQuiz.rainText(rain[m - 1], units: model.units)) of rain")
                .accessibilityHint(right && helped ? GeoQuiz.hereItIs : "")
            }
        }
    }

    private func answerButton(key: String, right: Bool, label: String, pic: String?, action: @escaping () -> Void) -> some View {
        let glowing = right && (solved || helped)
        return Button(action: action) {
            HStack(spacing: 12) {
                if let pic { GeoPic(pic, size: band == .b1 ? 64 : 40) }
                Text(label).font(band <= .b2 ? .title3.weight(.semibold) : .body.weight(.semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if glowing {
                    if helped && !solved { Text(GeoQuiz.hereItIs).font(.subheadline.weight(.semibold)) }
                    Image(systemName: "sparkles").accessibilityHidden(true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(glowBackground(key: key, right: right))
        }
        .buttonStyle(.plain)
        .opacity(dimmed.contains(key) ? 0.45 : 1)
        // A wrong answer gives a small side-to-side "no"; the right one swells a little. Neither with Reduce Motion.
        .modifier(GeoQuizNudge(shake: dimmed.contains(key) && !reduceMotion ? 1 : 0))
        .scaleEffect(glowing && solved && !reduceMotion ? 1.03 : 1)
        .accessibilityHint(glowing && helped && !solved ? GeoQuiz.hereItIs : "")
    }

    private func glowBackground(key: String, right: Bool) -> some View {
        let glowing = right && (solved || helped)
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(glowing ? Color(hex: 0xFFE57A).opacity(0.55) : Color.secondary.opacity(0.10))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(glowing ? Color(hex: 0xE0A000) : Color.secondary.opacity(0.25), lineWidth: glowing ? 3 : 1))
    }

    // MARK: Answers

    private func tapped(_ key: String, right: Bool, item: GeoQuizItem) {
        guard !solved else { return }
        if right {
            if helped {
                // The child tapped the glowing answer after help: on to the next one.
                advance()
                return
            }
            animate {
                solved = true
                note = nil
            }
            cheer += 1
            if let why = item.why?.text(band), !why.isEmpty {
                UIAccessibility.post(notification: .announcement, argument: why)
            }
        } else {
            animate {
                dimmed.insert(key)
                helped = true
            }
            let why = item.why?.text(band) ?? ""
            UIAccessibility.post(notification: .announcement, argument: ([note, GeoQuiz.hereItIs, why].compactMap { $0 }).joined(separator: " "))
        }
    }

    private func advance() {
        if let why = item?.why?.text(band), !why.isEmpty, !met.contains(why) { met.append(why) }
        let last = index + 1 >= items.count
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : GeoMotion.page) {
            solved = false
            helped = false
            dimmed = []
            note = nil
            if last {
                finished = true
            } else {
                index += 1
            }
        }
        if last {
            cheer = GeoReward.nextCheer(after: cheer, playing: .together)
            store.markSeen(part, in: country.iso2, need: country.stamp?.need ?? 5)
        }
    }

    // MARK: The end

    private var endCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(GeoQuiz.endTitle).font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if band <= .b2 { GeoReadButton(id: "geo-quiz-end-\(part)", text: GeoQuiz.endTitle) }
            ForEach(met, id: \.self) { line in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "leaf.fill").foregroundStyle(Color(hex: 0x3D9A50)).accessibilityHidden(true)
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
            }
            backButton
        }
    }

    private var backButton: some View {
        Button("Back to \(title)") {
            onDone?()
            dismiss()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .frame(minHeight: 44)
    }
}

/// A short side-to-side shake as `shake` goes from 0 to 1 (a wrong answer). It plays once; at 0 and at 1 the view
/// is where it belongs, so it never stays off to one side.
private struct GeoQuizNudge: GeometryEffect {
    var shake: CGFloat
    var animatableData: CGFloat {
        get { shake }
        set { shake = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = 7 * sin(shake * .pi * 4)
        return ProjectionTransform(CGAffineTransform(translationX: x.isFinite ? x : 0, y: 0))
    }
}
