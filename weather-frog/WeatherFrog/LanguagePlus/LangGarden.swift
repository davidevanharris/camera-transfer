import SwiftUI

// Language Animals "plus", feature 3: The Garden.
//
// One plant for every word the child has met (seed, sprout, bud, flower: drawn in code by LangPlant), in
// beds by word group. A plant that is ready to practise again shows a small watering can, and "Water the
// garden" asks about just those words, ten at most in one go. Tapping a plant opens its card: picture,
// word, sound guide, hear it.
//
// The garden only grows. When a word is missed its box goes down quietly in the store, but the plant keeps
// the tallest shape it has ever had (the store's `top` field, written by `noteTop`) and simply shows the
// watering can. There is no wilting, no count of missed days, no number above ten and no score.
//
// Everything goes through the context (`ctx.store`, `ctx.get`, `ctx.keys`, `ctx.say`, `ctx.picture`).

// MARK: - What the garden shows

/// One plant: a word that has been met.
struct LangGardenPlant: Identifiable, Equatable {
    let key: String
    /// The word's level now (1 seed, 2 sprout, 3 bud, 4 flower).
    let level: Int
    /// The shape that is drawn: the level now or the tallest the plant has ever been, whichever is more.
    let shape: Int
    /// Ready to practise again: the plant shows a watering can.
    let thirsty: Bool

    var id: String { key }
}

/// One bed: a word group, or the animals, the weather sentences or the "Frog says" commands.
struct LangGardenBed: Identifiable, Equatable {
    let id: String
    /// The bed's name in the language being learned; empty when the file has none.
    let title: String
    /// The bed's name in English.
    let en: String
    /// Every key that could grow here, in the content's order.
    var keys: [String] = []
    /// The words met so far.
    var plants: [LangGardenPlant] = []
}

struct LangGardenModel: Equatable {
    /// Only beds with at least one plant.
    var beds: [LangGardenBed] = []
    /// How many plants there are.
    var met = 0
    /// How many plants are drawn in each shape (index 0 is never used: a word not met is not a plant).
    var shapes = [0, 0, 0, 0, 0]
    /// How many plants are ready to water (this number itself is never shown above ten).
    var dueCount = 0
    /// The line about watering.
    var line = ""
    /// The last seven days, oldest first: true for a day with some play.
    var week: [Bool] = [false, false, false, false, false, false, false]
    /// The words "Water the garden" will ask about.
    var review: [String] = []
}

/// What the empty garden offers.
enum LangGardenStart: Equatable {
    /// Today's Hop is there: open it.
    case hop
    /// No Today's Hop: the garden introduces these first words itself.
    case meet([String])
    /// No new words are allowed today.
    case nothing
}

// MARK: - The rules (no screen)

enum LangGarden {
    /// At most this many words in one watering.
    static let reviewLimit = 10

    static let feature = LangFeature(id: "garden", title: "The Garden", icon: "wx:rainbow", order: 3,
                                     makeView: { ctx in AnyView(LangGardenView(ctx: ctx)) })

    /// The shape a plant is drawn with: its level now, or the tallest it has ever been, whichever is more (0 to 4).
    static func shapeLevel(level: Int, top: Int) -> Int {
        max(min(4, max(0, level)), min(4, max(0, top)))
    }

    /// The beds in order: one for each word group (in the file's order), one for words whose group is not
    /// listed, then the animals, the weather sentences and the "Frog says" commands. Letters and sounds are
    /// not plants. A bed with no words is left out. `plants` is empty here; `model` fills it.
    static func beds(_ ctx: LangPlusContext) -> [LangGardenBed] {
        var result: [LangGardenBed] = []
        var used = Set<String>()
        for group in ctx.content.groups where !group.id.isEmpty && !used.contains(group.id) {
            used.insert(group.id)
            result.append(LangGardenBed(id: group.id, title: group.t, en: group.en, keys: ctx.keys("w", group: group.id)))
        }
        let loose = ctx.keys("w").filter { key in
            guard let entry = ctx.get(key) else { return false }
            return !used.contains(entry.group)
        }
        result.append(LangGardenBed(id: "other", title: "", en: "More words", keys: loose))
        result.append(LangGardenBed(id: "animals", title: "", en: "Animals", keys: ctx.keys("a")))
        result.append(LangGardenBed(id: "moods", title: "", en: "Today's weather", keys: ctx.keys("m")))
        result.append(LangGardenBed(id: "commands", title: "", en: "Frog says", keys: ctx.keys("c")))
        return result.filter { !$0.keys.isEmpty }
    }

    /// Every key that can be a plant, in bed order, each once.
    static func keys(_ ctx: LangPlusContext) -> [String] {
        var result: [String] = []
        var used = Set<String>()
        for bed in beds(ctx) {
            for key in bed.keys where !used.contains(key) && ctx.get(key) != nil {
                used.insert(key)
                result.append(key)
            }
        }
        return result
    }

    /// How a word is asked about, by its box (the same table as Listen and Tap). Boxes 0 to 2: hear it,
    /// tap the picture. Box 3: see the picture, choose the speaker that says it. Boxes 4 and 5: hear it,
    /// tap the written word. A word with no picture is only ever asked with written answers. With no
    /// voice for the language: see the picture, tap the written word.
    static func mode(box: Int, hasPicture: Bool, hasVoice: Bool) -> (prompt: LangPromptKind, answers: LangAnswerKind) {
        if !hasVoice { return (.picture, .text) }
        if !hasPicture { return (.hear, .text) }
        if box <= 2 { return (.hear, .picture) }
        if box == 3 { return (.picture, .sound) }
        return (.hear, .text)
    }

    static func mode(_ ctx: LangPlusContext, _ key: String) -> (prompt: LangPromptKind, answers: LangAnswerKind)? {
        guard let entry = ctx.get(key) else { return nil }
        return mode(box: ctx.store.item(ctx.code, key).b, hasPicture: entry.hasPicture, hasVoice: ctx.hasVoice)
    }

    /// The words to water now: the store's due list over every plant, the longest-waiting first, ten at most.
    static func reviewKeys(_ ctx: LangPlusContext) -> [String] {
        ctx.store.due(ctx.code, keys: keys(ctx), limit: reviewLimit)
    }

    /// The same words, mixed so that two neighbours are not from the same bed where that can be helped.
    static func reviewOrder(_ ctx: LangPlusContext) -> [String] {
        LangPicker.spread(reviewKeys(ctx), group: { key in ctx.get(key)?.group ?? "" })
    }

    /// One choice round for each word to water. A word nothing else can be offered beside is shown as a
    /// "meet it again" card instead.
    static func reviewRounds(_ ctx: LangPlusContext) -> [any LangRound] {
        var rounds: [any LangRound] = []
        for key in reviewOrder(ctx) {
            if let kinds = mode(ctx, key),
               let round = LangRounds.choice(ctx, key, prompt: kinds.prompt, answers: kinds.answers) {
                rounds.append(round)
            } else if let round = LangRounds.meet(ctx, key) {
                rounds.append(round)
            }
        }
        return rounds
    }

    /// The line about watering. Never a number above ten, and nothing about days missed.
    static func thirstyLine(_ dueCount: Int, met: Int = 1) -> String {
        if dueCount > reviewLimit { return "Some plants are thirsty." }
        if dueCount > 1 { return "\(dueCount) plants are ready to water." }
        if dueCount == 1 { return "1 plant is ready to water." }
        return met > 0 ? "Every plant has had a drink." : ""
    }

    /// What VoiceOver says after the word: ", flower" or ", flower, ready to water".
    static func plantLabel(shape: Int, thirsty: Bool) -> String {
        ", " + LangProgressStore.levelName(shapeLevel(level: shape, top: 0)) + (thirsty ? ", ready to water" : "")
    }

    /// What VoiceOver says for the seven raindrops. Nothing is said about days without play.
    static func weekLabel(_ week: [Bool]) -> String {
        let days = week.filter { $0 }.count
        if days == 0 { return "This week's raindrops" }
        return days == 1 ? "This week's raindrops: 1 day of play" : "This week's raindrops: \(days) days of play"
    }

    /// One plant, or nil for a word that has not been met. Remembers the plant's best level in the store.
    static func plant(_ ctx: LangPlusContext, _ key: String) -> LangGardenPlant? {
        guard ctx.get(key) != nil else { return nil }
        let item = ctx.store.item(ctx.code, key)
        guard item.b >= 1 else { return nil }
        let top = ctx.store.noteTop(ctx.code, key)
        return LangGardenPlant(key: key, level: item.level, shape: shapeLevel(level: item.level, top: top),
                               thirsty: item.due <= ctx.store.nowMs)
    }

    /// Everything the garden screen shows. Only words that have been met (box 1 or more) are plants.
    /// Working it out writes the store's `top` field for a plant that has grown.
    static func model(_ ctx: LangPlusContext) -> LangGardenModel {
        var result = LangGardenModel()
        for bed in beds(ctx) {
            var planted = bed
            planted.plants = bed.keys.compactMap { plant(ctx, $0) }
            guard !planted.plants.isEmpty else { continue }
            for one in planted.plants {
                result.shapes[one.shape] += 1
                result.met += 1
            }
            result.beds.append(planted)
        }
        let summary = ctx.store.summary(ctx.code, keys: keys(ctx))
        result.dueCount = summary.dueNow
        result.line = thirstyLine(summary.dueNow, met: result.met)
        result.week = summary.week
        result.review = reviewKeys(ctx)
        return result
    }

    /// What the empty garden's button does: Today's Hop when it is there; otherwise the garden itself
    /// introduces up to three first words, as many as are still allowed today.
    static func start(_ ctx: LangPlusContext) -> LangGardenStart {
        if ctx.feature("hop") != nil { return .hop }
        let allowed = min(3, ctx.store.newLeftToday(ctx.code))
        guard allowed > 0 else { return .nothing }
        let first = ctx.store.fresh(ctx.code, keys: ctx.keys("w"), limit: allowed)
        return first.isEmpty ? .nothing : .meet(first)
    }
}

// MARK: - Small drawn pieces

/// A raindrop: a point at the top and a round bottom.
struct LangRaindropShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width * 0.5, rect.height * 0.38)
        let centre = CGPoint(x: rect.midX, y: rect.maxY - radius)
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: centre.x + radius, y: centre.y))
        path.addArc(center: centre, radius: radius, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The body and spout of a small watering can.
struct LangWateringCanShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.addRoundedRect(in: CGRect(x: rect.minX + w * 0.28, y: rect.minY + h * 0.38, width: w * 0.36, height: h * 0.52),
                            cornerSize: CGSize(width: w * 0.05, height: w * 0.05))
        path.move(to: CGPoint(x: rect.minX + w * 0.64, y: rect.minY + h * 0.56))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.9, y: rect.minY + h * 0.28))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.98, y: rect.minY + h * 0.36))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.64, y: rect.minY + h * 0.74))
        path.closeSubpath()
        return path
    }
}

/// The handle of the watering can: a loop on the left.
struct LangWateringCanHandle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.46))
        path.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.8),
                          control: CGPoint(x: rect.minX + w * 0.02, y: rect.minY + h * 0.63))
        return path
    }
}

/// A watering can drawn in code. It is a shape, so "ready to water" is never told by colour alone.
struct LangWateringCan: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            LangWateringCanShape().fill(Color.white)
            LangWateringCanHandle().stroke(Color.white, style: StrokeStyle(lineWidth: max(1.5, size * 0.08), lineCap: .round))
        }
        .frame(width: size, height: size)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// Seven raindrops, oldest day first: full for a day with some play, a dotted outline otherwise.
/// They always run from left to right, and nothing is written about the outlined ones.
struct LangGardenWeek: View {
    var week: [Bool]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(week.enumerated()), id: \.offset) { _, played in
                if played {
                    LangRaindropShape()
                        .fill(Color.white)
                        .frame(width: 20, height: 26)
                } else {
                    LangRaindropShape()
                        .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        .frame(width: 20, height: 26)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LangGarden.weekLabel(week))
    }
}

// MARK: - The screen

struct LangGardenView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette

    private enum Screen: Equatable {
        case garden
        case card(String)
        /// The round runner, with this title.
        case rounds(String)
        case hop
    }

    @State private var screen: Screen = .garden
    @State private var model = LangGardenModel()
    @State private var rounds: [any LangRound] = []
    @State private var isReview = false
    /// Changes each time the runner is opened, so it always starts afresh.
    @State private var session = 0
    @State private var peeked = false
    @State private var showGuide = false
    @State private var loaded = false

    init(ctx: LangPlusContext) {
        self.ctx = ctx
    }

    var body: some View {
        Group {
            switch screen {
            case .garden:
                gardenScreen
            case .card(let key):
                cardScreen(key)
            case .rounds(let title):
                LangRoundRunner(ctx: ctx, rounds: rounds, title: title, again: againMaker, onDone: { backToGarden() })
                    .id(session)
            case .hop:
                if let hop = ctx.feature("hop") {
                    hop.makeView(ctx)
                } else {
                    gardenScreen
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .onAppear {
            if !loaded {
                loaded = true
                refresh()
            }
        }
    }

    // MARK: Moving about

    private func refresh() {
        model = LangGarden.model(ctx)
    }

    private func backToGarden() {
        ctx.stopSaying()
        refresh()
        screen = .garden
    }

    private func open(_ key: String) {
        peeked = false
        showGuide = false
        screen = .card(key)
        ctx.say(key)
    }

    private func water() {
        let made = LangGarden.reviewRounds(ctx)
        guard !made.isEmpty else {
            refresh()
            return
        }
        rounds = made
        isReview = true
        session += 1
        screen = .rounds("Water the garden")
    }

    private func meetFirst(_ keys: [String]) {
        var made: [any LangRound] = []
        for key in keys {
            if let round = LangRounds.meet(ctx, key) { made.append(round) }
        }
        guard !made.isEmpty else { return }
        rounds = made
        isReview = false
        session += 1
        screen = .rounds("Meet your first words")
    }

    /// "Again" after watering asks about whatever is still ready; when nothing is, the same words once more.
    private var againMaker: (() -> [any LangRound])? {
        guard isReview else { return nil }
        let ctx = self.ctx
        let current = rounds
        return {
            let fresh = LangGarden.reviewRounds(ctx)
            return fresh.isEmpty ? current : fresh
        }
    }

    // MARK: The garden

    private var gardenScreen: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("The Garden")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if model.met == 0 {
                    emptyCard
                } else {
                    LangGardenWeek(week: model.week)
                    legend
                    waterCard
                    ForEach(model.beds) { bed in
                        bedView(bed)
                    }
                }
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
    }

    /// How many plants there are of each shape: a small key to the shapes.
    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(1..<5, id: \.self) { shape in
                if model.shapes[shape] > 0 {
                    HStack(spacing: 4) {
                        LangPlant(level: shape, size: 34)
                        Text("\(model.shapes[shape])")
                            .font(.headline)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(model.shapes[shape]) \(LangProgressStore.levelName(shape))")
                }
            }
        }
    }

    private var waterCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if model.dueCount > 0 { LangWateringCan(size: 30) }
                Text(model.line)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.dueCount > 0 {
                Button {
                    water()
                } label: {
                    Text("Water the garden")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func bedView(_ bed: LangGardenBed) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if bed.title.isEmpty {
                    Text(bed.en)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LanguageTargetText(text: bed.title, pack: ctx.content, font: .title3.bold())
                    if ctx.store.settings.peekAlways, ctx.code != "en", !bed.en.isEmpty {
                        Text(bed.en)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 10)], spacing: 10) {
                ForEach(bed.plants) { plant in
                    plantButton(plant)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func plantButton(_ plant: LangGardenPlant) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let word = ctx.get(plant.key)
        return Button {
            open(plant.key)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    LangPlant(level: plant.shape, size: 64)
                    if plant.thirsty {
                        LangWateringCan(size: 26)
                            .offset(x: 16, y: -4)
                    }
                }
                if let word = word {
                    LanguageTargetText(text: word.t, pack: ctx.content, font: .headline, centered: true)
                    LanguageRomanised(text: word.tr, centered: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 128)
            .background(palette.card.opacity(0.94), in: shape)
            // A thirsty plant also has a dashed edge: a second sign that is a shape, not a colour.
            .overlay(shape.stroke(Color.white, style: StrokeStyle(lineWidth: plant.thirsty ? 2 : 0, dash: [6, 4])))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LanguagePack.attributed(word?.t ?? "", code: ctx.code))
                            + Text(LangGarden.plantLabel(shape: plant.shape, thirsty: plant.thirsty)))
    }

    // MARK: Nothing planted yet

    private var emptyCard: some View {
        let start = LangGarden.start(ctx)
        return VStack(spacing: 14) {
            LangPlant(level: 0, size: 96)
            Text("Your garden is waiting.")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if start == .nothing {
                Text("Come back tomorrow to meet some words.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button {
                    switch start {
                    case .hop:
                        screen = .hop
                    case .meet(let keys):
                        meetFirst(keys)
                    case .nothing:
                        break
                    }
                } label: {
                    Text("Meet your first words")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(palette.card)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: One plant's card

    private func cardScreen(_ key: String) -> some View {
        let word = ctx.get(key)
        // Read from what the garden already worked out, so that showing a card writes nothing.
        let plant = model.beds.flatMap { $0.plants }.first { $0.key == key }
        let english = word?.en ?? ""
        return ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 12) {
                    ctx.picture(key, size: 150)
                        .accessibilityHidden(true)
                    if let word = word {
                        LanguageTargetText(text: word.t, pack: ctx.content, font: .largeTitle.bold(), centered: true)
                        LanguageRomanised(text: word.tr, centered: true)
                        LanguageSayGuide(say: word.say, centered: true)
                    }
                    if ctx.hasVoice {
                        HStack(spacing: 12) {
                            cardButton("Hear it", symbol: "speaker.wave.2.fill") { ctx.say(key, slow: false) }
                            cardButton("Hear it slowly", symbol: "tortoise.fill") { ctx.say(key, slow: true) }
                        }
                    } else if let word = word, !word.say.isEmpty {
                        cardButton("Sound guide", symbol: "text.bubble.fill") { showGuide.toggle() }
                        if showGuide {
                            Text(word.say)
                                .font(.largeTitle.bold())
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("Sound guide: \(word.say)")
                        }
                        Text("A grown-up can read the sound guide aloud.")
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // With English as the language being learned the card is English already: no English line, no peek.
                    if !english.isEmpty, ctx.code != "en" {
                        if peeked || ctx.store.settings.peekAlways {
                            Text(english)
                                .font(.title3)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("In English: \(english)")
                        } else {
                            cardButton("Peek at the English", symbol: "eye.fill") { peeked = true }
                        }
                    }
                    if let plant = plant {
                        HStack(spacing: 10) {
                            LangPlant(level: plant.shape, size: 48)
                            Text("This plant is a \(LangProgressStore.levelName(plant.shape)).")
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            if plant.thirsty {
                                LangWateringCan(size: 28)
                                Text("Ready to water.")
                                    .font(.headline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                Button {
                    backToGarden()
                } label: {
                    Text("Back to the garden")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
    }

    private func cardButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
