import SwiftUI

// Language Animals "plus", feature 1: Today's Hop (the daily path).
//
// One big button gives a short guided sitting with today's animal: up to three new words are met, then the
// child is asked about them and about older words that are ready, and the garden grows. One hop per tap,
// any number of hops a day. When today's new words are used up a hop is review only; when nothing is ready
// either it is offered as "extra practice" (the store itself keeps a word from moving up twice in a day).
//
// The choosing is plain logic (`pool`, `session`, `plan`) with no screen, so it is unit-tested. Rounds from
// other features (Fill the gap, Build a sentence, Say it) are asked for through the registry only; when a
// feature is not there the stated fallback is used.

enum LangHop {
    /// How many items one hop asks about, and how many of them may be new.
    static let size = 8
    static let maxNew = 3

    /// One line for the registry: `features.append(LangHop.feature)`.
    static let feature = LangFeature(
        id: "hop",
        title: "Today's hop",
        icon: "animal:glass-manduriacu:1",
        order: 1,
        available: { ctx in !ctx.keys("w").isEmpty },
        makeView: { ctx in AnyView(LangHopView(ctx: ctx)) }
    )

    // MARK: What fits today

    /// The word for each kind of weather: a mood id from the app to a word id in the language file.
    static let weatherWords: [String: String] = [
        "sunny": "sun", "clearNight": "moon", "cloudy": "cloud", "foggy": "fog", "rainy": "rain",
        "stormy": "storm", "snowy": "snow", "windy": "wind", "hot": "heat", "cold": "coldness",
    ]

    /// The word id for what the animals wear in this weather, or nil when they wear nothing.
    static func outfitWord(mood: String) -> String? {
        guard let accessory = FrogMood(rawValue: mood)?.accessory else { return nil }
        switch accessory {
        case .sunHat: return "sunhat"
        case .leaf: return "leafumbrella"
        case .scarf: return "scarf"
        case .nightcap: return "nightcap"
        }
    }

    /// The picture cell today's animals rest in (0 when they wear nothing).
    static func restingCell(mood: String) -> Int {
        FrogMood(rawValue: mood)?.restingCell ?? 0
    }

    /// The words that fit today: the word for today's weather and what today's animals are wearing.
    static func relevantToday(_ ctx: LangPlusContext) -> [String] {
        var result: [String] = []
        if let id = weatherWords[ctx.weather.mood] {
            let key = LangPlusContext.wordKey(id)
            if ctx.get(key) != nil { result.append(key) }
        }
        if let id = outfitWord(mood: ctx.weather.mood) {
            let key = LangPlusContext.wordKey(id)
            if ctx.get(key) != nil, !result.contains(key) { result.append(key) }
        }
        return result
    }

    /// Everything a hop may ask about, most fitting first: today's words, the other words of their groups
    /// (file order), today's animals, the rest of the words (file order), the rest of the animals. No key twice.
    static func pool(_ ctx: LangPlusContext) -> [String] {
        let words = ctx.keys("w")
        let today = relevantToday(ctx)
        let groups = Set(today.compactMap { ctx.get($0)?.group }.filter { !$0.isEmpty })
        let near = words.filter { key in
            guard let group = ctx.get(key)?.group else { return false }
            return groups.contains(group)
        }
        let mine = ctx.animalsToday.map { LangPlusContext.animalKey($0) }.filter { ctx.get($0) != nil }
        var result: [String] = []
        var used = Set<String>()
        for key in today + near + mine + words + ctx.keys("a") where !used.contains(key) {
            used.insert(key)
            result.append(key)
        }
        return result
    }

    // MARK: One hop's items

    enum Mode: String, Equatable {
        /// There are new words to meet.
        case learn
        /// Only words that are ready to practise.
        case review
        /// Nothing is ready and no new word is allowed today: practice for fun.
        case extra
        /// Nothing to ask at all.
        case empty
    }

    struct Session: Equatable {
        var keys: [String] = []
        var newKeys: [String] = []
        var dueKeys: [String] = []
        var mode: Mode = .empty
    }

    static func session(_ ctx: LangPlusContext) -> Session {
        // The child's level (LangLevel.swift) may lower the new words in one sitting, as on the web.
        let allowedNew = min(maxNew, LangLevelRules.maxNew(ctx.store, ctx.code))
        let keys = LangPicker.pickSession(ctx, pool: pool(ctx), size: size, maxNew: allowedNew)
        let newKeys = keys.filter { ctx.store.item(ctx.code, $0).b == 0 }
        let ready = Set(ctx.store.due(ctx.code, keys: keys))
        // A word moved up today counts as due again at once (box 2 waits 0 days) but cannot grow again until
        // tomorrow, so it is not "ready": with only such words and no new ones the hop is extra practice.
        let today = ctx.store.today
        let dueKeys = keys.filter { ready.contains($0) && ctx.store.item(ctx.code, $0).up != today }
        let mode: Mode
        if keys.isEmpty {
            mode = .empty
        } else if !newKeys.isEmpty {
            mode = .learn
        } else if !dueKeys.isEmpty {
            mode = .review
        } else {
            mode = .extra
        }
        return Session(keys: keys, newKeys: newKeys, dueKeys: dueKeys, mode: mode)
    }

    // MARK: One hop's rounds

    enum StepKind: String, Equatable {
        case meet
        case choice
        /// Borrowed from Fill the gap, Build a sentence or Say it. The raw value is that feature's id.
        case gap
        case build
        case sayit

        /// Rounds where the child makes the words (says or builds them).
        var isProduction: Bool { self == .build || self == .sayit }
    }

    struct Step {
        var key: String
        var kind: StepKind
        /// True for a making round. Two of these never come one after the other.
        var production: Bool
        var round: any LangRound
    }

    /// Asks another feature for a round: (feature id, context, key).
    typealias Lender = (String, LangPlusContext, String) -> (any LangRound)?

    static func speakingOn(_ ctx: LangPlusContext) -> Bool {
        guard let speech = ctx.speech else { return false }
        return speech.mode() != .off
    }

    private static func meetStep(_ ctx: LangPlusContext, _ key: String) -> Step? {
        guard let round = LangRounds.meet(ctx, key) else { return nil }
        return Step(key: key, kind: .meet, production: false, round: round)
    }

    private static func choiceStep(_ ctx: LangPlusContext, _ key: String, prompt: LangPromptKind, answers: LangAnswerKind,
                                   mode: LangDistractorMode = .meaning) -> Step? {
        guard let round = LangRounds.choice(ctx, key, prompt: prompt, answers: answers, mode: mode) else { return nil }
        return Step(key: key, kind: .choice, production: false, round: round)
    }

    /// Hear the word, tap its picture. (With no voice the shared round shows the picture or the written word instead.)
    private static func easyStep(_ ctx: LangPlusContext, _ key: String) -> Step? {
        choiceStep(ctx, key, prompt: .hear, answers: .picture) ?? meetStep(ctx, key)
    }

    /// What is asked when no other feature lends a round.
    private static func plainStep(_ ctx: LangPlusContext, _ key: String, box: Int) -> Step? {
        var harder: Step?
        if box >= 4 {
            harder = choiceStep(ctx, key, prompt: .hear, answers: .text, mode: .sound)
        } else if box == 3 {
            harder = choiceStep(ctx, key, prompt: .picture, answers: .text)
        }
        return harder ?? easyStep(ctx, key)
    }

    /// The question for an item the child has met, by its box.
    private static func questionStep(_ ctx: LangPlusContext, _ key: String, box: Int, borrow: @escaping Lender, production: Bool) -> Step? {
        func lend(_ kind: StepKind) -> Step? {
            if kind.isProduction && !production { return nil }
            // The child's level (LangLevel.swift); always allowed before the "How much do you know?" card.
            if !LangLevelRules.lendAllowed(ctx.store, ctx.code, feature: kind.rawValue, box: box) { return nil }
            guard let round = borrow(kind.rawValue, ctx, key) else { return nil }
            return Step(key: key, kind: kind, production: kind.isProduction, round: round)
        }
        // A child who said (and showed) they know some words reads sooner; no change before the card.
        if box <= 2 && !LangLevelRules.earlyReading(ctx.store, ctx.code, box: box) { return easyStep(ctx, key) }
        if box <= 3 { return lend(.gap) ?? lend(.build) ?? plainStep(ctx, key, box: box) }
        if speakingOn(ctx), let said = lend(.sayit) { return said }
        return lend(.build) ?? plainStep(ctx, key, box: box)
    }

    /// The rounds of one hop. First every new item is met; then come the questions about the items already
    /// met, and last the questions about the new ones (so a little time has passed since each was met).
    /// Box 1-2: hear it, tap the picture. Box 3: Fill the gap, else Build a sentence, else see the picture
    /// and choose the written word. Box 4-5: Say it (when speaking is on), else Build a sentence, else hear
    /// it and choose between written words that sound alike.
    /// `borrow` asks another feature for a round; nil asks the registry.
    static func plan(_ ctx: LangPlusContext, _ session: Session, borrow: Lender? = nil) -> [Step] {
        let ask: Lender = borrow ?? { id, context, key in LangPlusRegistry.round(id, context, key) }
        let fresh = Set(session.newKeys)
        var meets: [Step] = []
        for key in session.keys where fresh.contains(key) {
            if let step = meetStep(ctx, key) { meets.append(step) }
        }
        let met = Set(meets.map { $0.key })

        var questions: [Step] = []
        for key in session.keys where !fresh.contains(key) {
            let box = ctx.store.item(ctx.code, key).b
            if let step = questionStep(ctx, key, box: box, borrow: ask, production: true) { questions.append(step) }
        }
        for key in session.keys where met.contains(key) {
            if let step = choiceStep(ctx, key, prompt: .hear, answers: .picture) { questions.append(step) }
        }

        // No two making rounds in a row: bring a later choosing round forward, or ask the second one the plain way.
        var index = 1
        while index < questions.count {
            if questions[index].production && questions[index - 1].production {
                var later: Int?
                for candidate in (index + 1)..<questions.count where !questions[candidate].production {
                    later = candidate
                    break
                }
                if let later = later {
                    let moved = questions.remove(at: later)
                    questions.insert(moved, at: index)
                } else {
                    let key = questions[index].key
                    let box = ctx.store.item(ctx.code, key).b
                    if let plain = questionStep(ctx, key, box: box, borrow: ask, production: false) { questions[index] = plain }
                }
            }
            index += 1
        }
        return meets + questions
    }

    /// Everything for one hop.
    static func rounds(_ ctx: LangPlusContext, borrow: Lender? = nil) -> (session: Session, steps: [Step]) {
        let made = session(ctx)
        return (made, plan(ctx, made, borrow: borrow))
    }

    // MARK: Words on the start card

    static func line(for mode: Mode) -> String {
        switch mode {
        case .learn: return "New words are waiting for you."
        case .review: return "Your plants are ready for some water."
        case .extra: return "Your garden is happy today. Would you like some extra practice?"
        case .empty: return "There is nothing to practise just now."
        }
    }

    /// How many of the hop's items the child has met.
    static func metCount(_ ctx: LangPlusContext) -> Int {
        let summary = ctx.store.summary(ctx.code, keys: pool(ctx))
        return max(0, summary.total - (summary.levels.first ?? 0))
    }

    static func plantLine(_ count: Int) -> String {
        if count <= 0 { return "Your garden is waiting." }
        return count == 1 ? "1 plant in your garden" : "\(count) plants in your garden"
    }
}

// MARK: - The screen

struct LangHopView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette

    private enum Stage {
        case start
        case running
        case garden
    }

    @State private var stage: Stage = .start
    @State private var rounds: [any LangRound] = []
    @State private var runTitle = "Today's hop"
    @State private var runNumber = 0
    @State private var showEnglish = false
    @State private var greeted = false

    init(ctx: LangPlusContext) {
        self.ctx = ctx
    }

    /// The garden feature, when it is in the app and can run here.
    private var garden: LangFeature? { ctx.feature("garden") }

    private var moodKey: String { LangPlusContext.moodKey(ctx.weather.mood) }

    var body: some View {
        Group {
            switch stage {
            case .start:
                startCard
            case .running:
                LangRoundRunner(ctx: ctx, rounds: rounds, title: runTitle, again: { nextRounds() }, onDone: { stage = .start })
                    .id(runNumber)
            case .garden:
                gardenScreen
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Start card

    private var startCard: some View {
        let session = LangHop.session(ctx)
        let met = LangHop.metCount(ctx)
        return ScrollView {
            VStack(spacing: 16) {
                Text("Today's hop")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if let animal = ctx.animalsToday.first(where: { ctx.get(LangPlusContext.animalKey($0)) != nil }),
                   let name = ctx.get(LangPlusContext.animalKey(animal)) {
                    ctx.picture("animal:\(animal):\(LangHop.restingCell(mood: ctx.weather.mood))", size: 150)
                        .accessibilityHidden(true)
                    VStack(spacing: 4) {
                        LanguageTargetText(text: name.t, pack: ctx.content, font: .title2.bold(), centered: true)
                        LanguageRomanised(text: name.tr, centered: true)
                    }
                }

                if let mood = ctx.get(moodKey) {
                    weatherLine(mood)
                }

                Text(LangHop.line(for: session.mode))
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    LangPlant(level: met > 0 ? 2 : 0, size: 32)
                    Text(LangHop.plantLine(met))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)

                if session.mode != .empty {
                    Button {
                        start()
                    } label: {
                        Text(session.mode == .extra ? "Extra practice" : "Hop!")
                            .font(.title2.bold())
                            .frame(maxWidth: 420, minHeight: 64)
                            .frame(maxWidth: .infinity)
                            .background(Color.white, in: Capsule())
                            .foregroundStyle(palette.card)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Starts a short game with today's words")
                }

                if met > 0, garden != nil {
                    gardenButton
                }
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .onAppear {
            // The opening line is said once, when the feature opens.
            guard !greeted else { return }
            greeted = true
            if ctx.get(moodKey) != nil { ctx.say(moodKey) }
        }
    }

    /// Today's weather sentence with its sign. The English shows only after a peek, unless a grown-up chose "always".
    private func weatherLine(_ mood: LangEntry) -> some View {
        // With English as the language being learned the sentence is English already: no English line, no peek.
        let learningEnglish = ctx.code == "en"
        let always = ctx.store.settings.peekAlways && !learningEnglish
        return VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                ctx.picture(mood.key, size: 56)
                    .accessibilityHidden(true)
                VStack(spacing: 4) {
                    LanguageTargetText(text: mood.t, pack: ctx.content, font: .title3.bold())
                    LanguageRomanised(text: mood.tr)
                    if !ctx.hasVoice { LanguageSayGuide(say: mood.say) }
                }
                if ctx.hasVoice {
                    LanguageSpeakerButton(languageName: ctx.languageName) { ctx.say(mood.key) }
                }
                if !always, !learningEnglish, !mood.en.isEmpty {
                    Button {
                        showEnglish.toggle()
                    } label: {
                        Image(systemName: "eye.fill")
                            .font(.title3)
                            .frame(minWidth: 48, minHeight: 48)
                            .background(showEnglish ? Color.white : Color.white.opacity(0.18), in: Circle())
                            .foregroundStyle(showEnglish ? palette.card : Color.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Peek at the English")
                    .accessibilityAddTraits(showEnglish ? .isSelected : [])
                }
            }
            if always || showEnglish, !learningEnglish, !mood.en.isEmpty {
                Text(mood.en)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("In English: \(mood.en)")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var gardenButton: some View {
        Button {
            ctx.stopSaying()
            stage = .garden
        } label: {
            Text("See your garden")
                .font(.headline)
                .frame(maxWidth: 420, minHeight: 52)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Garden

    @ViewBuilder
    private var gardenScreen: some View {
        if let garden = garden {
            VStack(spacing: 8) {
                HStack {
                    Button {
                        ctx.stopSaying()
                        stage = .start
                    } label: {
                        Label("Today's hop", systemImage: "chevron.left")
                            .font(.headline)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to Today's hop")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                garden.makeView(ctx)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            startCard
        }
    }

    // MARK: Running

    private func nextRounds() -> [any LangRound] {
        let made = LangHop.rounds(ctx)
        let next = made.steps.map { $0.round }
        // With nothing new to ask, "Again" plays the same rounds once more.
        return next.isEmpty ? rounds : next
    }

    private func start() {
        let made = LangHop.rounds(ctx)
        let next = made.steps.map { $0.round }
        guard !next.isEmpty else { return }
        ctx.stopSaying()
        rounds = next
        runTitle = made.session.mode == .extra ? "Extra practice" : "Today's hop"
        runNumber += 1
        stage = .running
    }
}
