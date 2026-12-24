import SwiftUI

// Language Animals, level 2: "The animal path". Twelve units in teaching order, each with its guide animal and
// habitat: the core words, the unit's phrases (filled only with true sentences, see LangFiller), a story, a chant
// and a little conversation. The first unit is open; a unit opens when the one before has been explored, and
// what the level card or game found may open later ones. There are no scores: a unit not open yet just reads
// "Coming next".
//
// What is kept, in the shared settings: "units" { "<code>": ["u01-hello", ...] }, the units explored.

/// The parts of a unit.
enum LangUnitPart: String, CaseIterable, Identifiable {
    case words, phrases, story, chant, talk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .words: return "Words"
        case .phrases: return "Sentences"
        case .story: return "Story"
        case .chant: return "Chant"
        case .talk: return "Talk"
        }
    }

    var symbol: String {
        switch self {
        case .words: return "square.grid.2x2.fill"
        case .phrases: return "text.bubble.fill"
        case .story: return "book.fill"
        case .chant: return "music.note"
        case .talk: return "bubble.left.and.bubble.right.fill"
        }
    }
}

enum LangUnits {
    static let title = "The animal path"
    static let comingNext = "Coming next"
    static let settingName = "units"

    static let feature = LangFeature(
        id: "units",
        title: LangUnits.title,
        icon: "animal:golden:1",
        order: 20,
        available: { ctx in !(LangLevel2.load(code: ctx.code)?.units.isEmpty ?? true) },
        makeView: { ctx in AnyView(LangUnitsView(ctx: ctx)) }
    )

    // MARK: Opening (pure)

    /// How many units the level opens from the start: 1 for just starting, 4 for some words, 8 for a lot.
    static func levelOpens(_ level: LangLevel?) -> Int {
        switch level {
        case .someWords: return 4
        case .aLot: return 8
        case .starting, .none: return 1
        }
    }

    /// The ids of the units that are open: the first, every one the level opens, every explored one, and the
    /// one after each explored unit.
    static func openUnits(_ units: [LangL2Unit], explored: Set<String>, level: LangLevel?) -> Set<String> {
        var open = Set<String>()
        let fromLevel = max(1, levelOpens(level))
        for (index, unit) in units.enumerated() {
            if index < fromLevel || explored.contains(unit.id) {
                open.insert(unit.id)
            } else if index > 0, explored.contains(units[index - 1].id) {
                open.insert(unit.id)
            }
        }
        return open
    }

    /// Explored once the words have been looked at and, when the unit has a story, chant or talk, at least one of them.
    static func isExplored(visited: Set<LangUnitPart>, available: Set<LangUnitPart>) -> Bool {
        guard visited.contains(.words) || !available.contains(.words) else { return false }
        let stories: Set<LangUnitPart> = [.story, .chant, .talk]
        let offered = available.intersection(stories)
        return offered.isEmpty || !visited.intersection(offered).isEmpty
    }

    // MARK: Keeping

    static func explored(_ store: LangProgressStore, code: String) -> Set<String> {
        guard case .object(let all)? = store.setting(settingName), case .array(let list)? = all[code] else { return [] }
        return Set(list.compactMap { $0.stringValue })
    }

    static func markExplored(_ store: LangProgressStore, code: String, unit: String) {
        var all: [String: LangJSON] = [:]
        if case .object(let saved)? = store.setting(settingName) { all = saved }
        var list: [LangJSON] = []
        if case .array(let saved)? = all[code] { list = saved }
        guard !list.contains(.string(unit)) else { return }
        list.append(.string(unit))
        all[code] = .array(list)
        store.setSetting(settingName, .object(all))
    }

    // MARK: What a unit shows (only what this language really has)

    static func wordKeys(_ ids: [String], _ ctx: LangPlusContext) -> [String] {
        var seen = Set<String>()
        return ids.map { LangPlusContext.wordKey($0) }.filter { key in
            guard ctx.get(key) != nil, !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    /// A line needs every word it names to be there in this language.
    static func hasWords(_ ids: [String], _ ctx: LangPlusContext) -> Bool {
        ids.allSatisfy { ctx.get(LangPlusContext.wordKey($0)) != nil }
    }

    static func storyPages(_ unit: LangL2Unit, level2: LangLevel2, ctx: LangPlusContext) -> [LangL2Page] {
        guard let story = level2.story(unit: unit.id) else { return [] }
        return story.pages.filter { $0.text.usable && $0.text.sure != false && hasWords($0.words, ctx) }
    }

    /// A chant is shown whole or not at all.
    static func chants(_ unit: LangL2Unit, level2: LangLevel2) -> [LangL2Chant] {
        level2.chants(unit: unit.id).filter { chant in
            !chant.lines.isEmpty && chant.lines.allSatisfy { $0.usable && $0.sure != false }
        }
    }

    /// The child's name is never known here, so exchanges that need it are left out.
    static func exchanges(_ unit: LangL2Unit, level2: LangLevel2, ctx: LangPlusContext) -> [LangL2Exchange] {
        level2.conversation(unit: unit.id).filter { item in
            item.q.usable && item.a.usable && item.q.sure != false && item.a.sure != false
                && !item.q.t.contains("{") && !item.a.t.contains("{") && hasWords(item.words, ctx)
        }
    }

    static func sentences(_ unit: LangL2Unit, level2: LangLevel2, ctx: LangPlusContext) -> [(id: String, sentence: LangL2Sentence)] {
        var result: [(id: String, sentence: LangL2Sentence)] = []
        for id in unit.phrases {
            for sentence in LangFiller.examples(id, unit: unit, level2: level2, pack: ctx.content, weather: ctx.weather,
                                                noAction: ctx.plus?.noAction ?? []) {
                result.append((id: id, sentence: sentence))
            }
        }
        return result
    }
}

// MARK: - The path

struct LangUnitsView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var explored: Set<String> = []
    @State private var openUnit: LangL2Unit?

    private var level2: LangLevel2? { LangLevel2.load(code: ctx.code) }

    var body: some View {
        Group {
            if let level2 = level2 {
                if let unit = openUnit {
                    LangUnitView(ctx: ctx, level2: level2, unit: unit) {
                        LangUnits.markExplored(ctx.store, code: ctx.code, unit: unit.id)
                        explored = LangUnits.explored(ctx.store, code: ctx.code)
                    } back: {
                        ctx.stopSaying()
                        openUnit = nil
                    }
                } else {
                    path(level2)
                }
            } else {
                Text("More words are coming soon.")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .padding()
            }
        }
        .onAppear { explored = LangUnits.explored(ctx.store, code: ctx.code) }
    }

    private func path(_ level2: LangLevel2) -> some View {
        let units = level2.orderedUnits
        let open = LangUnits.openUnits(units, explored: explored, level: ctx.store.learnerLevel(ctx.code))
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(LangUnits.title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(units.enumerated()), id: \.element.id) { index, unit in
                    row(unit, number: index + 1, isOpen: open.contains(unit.id), done: explored.contains(unit.id))
                }
            }
            .padding(16)
            .padding(.bottom, 48)
        }
    }

    private func row(_ unit: LangL2Unit, number: Int, isOpen: Bool, done: Bool) -> some View {
        Button {
            guard isOpen else { return }
            openUnit = unit
        } label: {
            HStack(spacing: 12) {
                ctx.picture("animal:" + unit.animal, size: 64)
                    .opacity(isOpen ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(number). \(unit.title.en)")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if isOpen, unit.title.usable {
                        LangL2Words(text: unit.title.t, latin: unit.title.tr, rtl: ctx.isRightToLeft, font: .subheadline)
                    }
                    if !isOpen {
                        Text(LangUnits.comingNext)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.85))
                    } else if done {
                        Label("Explored", systemImage: "leaf.fill")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                Spacer(minLength: 0)
                if !unit.habitat.isEmpty {
                    ctx.picture("land:" + unit.habitat, size: 44)
                        .opacity(isOpen ? 1 : 0.45)
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .background(palette.card.opacity(isOpen ? 0.94 : 0.6), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(!isOpen)
        .accessibilityLabel(isOpen ? "\(number). \(unit.title.en)" : "\(number). \(unit.title.en). \(LangUnits.comingNext)")
    }
}

/// Words in the language with their Latin spelling underneath (Russian, Hebrew).
struct LangL2Words: View {
    var text: String
    var latin: String = ""
    var rtl: Bool
    var font: Font = .title3

    var body: some View {
        VStack(alignment: rtl ? .trailing : .leading, spacing: 2) {
            Text(text)
                .font(font.bold())
                .multilineTextAlignment(rtl ? .trailing : .leading)
                .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
            if !latin.isEmpty {
                Text(latin)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - One unit

struct LangUnitView: View {
    @ObservedObject var ctx: LangPlusContext
    var level2: LangLevel2
    var unit: LangL2Unit
    var explored: () -> Void
    var back: () -> Void
    @Environment(\.palette) private var palette
    @State private var part: LangUnitPart = .words
    @State private var visited: Set<LangUnitPart> = []
    @State private var saidExplored = false

    private let words: [String]
    private let more: [String]
    private let sentences: [(id: String, sentence: LangL2Sentence)]
    private let pages: [LangL2Page]
    private let chants: [LangL2Chant]
    private let talks: [LangL2Exchange]

    init(ctx: LangPlusContext, level2: LangLevel2, unit: LangL2Unit, explored: @escaping () -> Void, back: @escaping () -> Void) {
        self.ctx = ctx
        self.level2 = level2
        self.unit = unit
        self.explored = explored
        self.back = back
        // Worked out once: the sentences come from the filler, which checks every word.
        let core = LangUnits.wordKeys(unit.words, ctx)
        words = core
        more = LangUnits.wordKeys(unit.more, ctx).filter { !core.contains($0) }
        sentences = LangUnits.sentences(unit, level2: level2, ctx: ctx)
        pages = LangUnits.storyPages(unit, level2: level2, ctx: ctx)
        chants = LangUnits.chants(unit, level2: level2)
        talks = LangUnits.exchanges(unit, level2: level2, ctx: ctx)
    }

    private var available: [LangUnitPart] {
        var parts: [LangUnitPart] = []
        if !words.isEmpty || !more.isEmpty { parts.append(.words) }
        if !sentences.isEmpty { parts.append(.phrases) }
        if !pages.isEmpty { parts.append(.story) }
        if !chants.isEmpty { parts.append(.chant) }
        if !talks.isEmpty { parts.append(.talk) }
        return parts
    }

    var body: some View {
        let parts = available
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button(action: back) {
                    Label("The path", systemImage: "chevron.left")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("Back to the path")

                HStack(spacing: 12) {
                    ctx.picture("animal:" + unit.animal, size: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(unit.title.en)
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        if unit.title.usable {
                            LangL2Words(text: unit.title.t, latin: unit.title.tr, rtl: ctx.isRightToLeft, font: .headline)
                        }
                    }
                    Spacer(minLength: 0)
                    if !unit.habitat.isEmpty { ctx.picture("land:" + unit.habitat, size: 56).accessibilityHidden(true) }
                }
                .foregroundStyle(.white)

                if saidExplored {
                    Text("You explored this part of the path. The next one is open!")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(parts) { item in
                            Button {
                                choose(item, parts: parts)
                            } label: {
                                Label(item.title, systemImage: item.symbol)
                                    .font(.headline)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(Color.white.opacity(item == part ? 0.34 : 0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .accessibilityAddTraits(item == part ? .isSelected : [])
                        }
                    }
                }

                content(parts.contains(part) ? part : (parts.first ?? .words))
            }
            .padding(16)
            .padding(.bottom, 48)
        }
        .onAppear {
            let first = parts.first ?? .words
            part = first
            visit(first, parts: parts)
        }
    }

    private func choose(_ item: LangUnitPart, parts: [LangUnitPart]) {
        ctx.stopSaying()
        part = item
        visit(item, parts: parts)
    }

    private func visit(_ item: LangUnitPart, parts: [LangUnitPart]) {
        visited.insert(item)
        if LangUnits.isExplored(visited: visited, available: Set(parts)), !saidExplored {
            let already = LangUnits.explored(ctx.store, code: ctx.code).contains(unit.id)
            explored()
            if !already { saidExplored = true }
        }
    }

    @ViewBuilder
    private func content(_ item: LangUnitPart) -> some View {
        switch item {
        case .words:
            wordGrid(words)
            if !more.isEmpty {
                Text("More words")
                    .font(.headline)
                    .foregroundStyle(.white)
                wordGrid(more)
            }
        case .phrases:
            ForEach(Array(sentences.enumerated()), id: \.offset) { _, item in
                line(t: item.sentence.t, tr: item.sentence.tr, say: item.sentence.say, en: item.sentence.en, picture: nil)
            }
        case .story:
            if let story = level2.story(unit: unit.id), story.title.usable {
                LangL2Words(text: story.title.t, latin: story.title.tr, rtl: ctx.isRightToLeft, font: .title3)
                    .foregroundStyle(.white)
            }
            ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                line(t: page.text.t, tr: page.text.tr, say: page.text.say, en: page.text.en, picture: page.picture)
            }
        case .chant:
            ForEach(chants) { chant in
                if chant.title.usable {
                    LangL2Words(text: chant.title.t, latin: chant.title.tr, rtl: ctx.isRightToLeft, font: .title3)
                        .foregroundStyle(.white)
                }
                ForEach(Array(chant.lines.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.who == "response" ? "You say" : "The animals say")
                            .font(.caption.bold())
                            .foregroundStyle(.white.opacity(0.85))
                        line(t: row.t, tr: row.tr, say: row.say, en: row.gloss.isEmpty ? row.en : row.gloss, picture: nil)
                    }
                }
            }
        case .talk:
            ForEach(talks) { item in
                VStack(alignment: .leading, spacing: 8) {
                    line(t: item.q.t, tr: item.q.tr, say: item.q.say, en: item.q.en, picture: item.picture)
                    line(t: item.a.t, tr: item.a.tr, say: item.a.say, en: item.a.en, picture: nil)
                        .padding(.leading, 28)
                }
            }
        }
    }

    private func wordGrid(_ keys: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
            ForEach(keys, id: \.self) { key in
                if let entry = ctx.get(key) {
                    Button {
                        ctx.say(key)
                    } label: {
                        VStack(spacing: 6) {
                            ctx.picture(key, size: 56)
                            LangL2Words(text: entry.t, latin: entry.tr, rtl: ctx.isRightToLeft, font: .headline)
                            Text(entry.en)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.9))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            if !ctx.hasVoice, !entry.say.isEmpty {
                                Text(entry.say)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 140)
                        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(entry.t), \(entry.en)")
                }
            }
        }
    }

    private func line(t: String, tr: String, say: String, en: String, picture: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let picture = picture, !picture.isEmpty {
                ctx.picture(picture, size: 52)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                LangL2Words(text: t, latin: tr, rtl: ctx.isRightToLeft, font: .headline)
                Text(en)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                if !ctx.hasVoice, !say.isEmpty {
                    Text(say)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if ctx.hasVoice {
                Button {
                    ctx.say(t)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.title3)
                        .frame(width: 48, height: 48)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hear it")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .foregroundStyle(.white)
    }
}
