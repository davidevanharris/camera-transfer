import SwiftUI
import UIKit

// Language Animals, levels 3 to 6: the screens (docs/language-advanced-spec.md, sections 2, 5 and 7).
// Track, level, unit, grammar reference, reader with tap-to-gloss, drills, writing desk, the older-learner
// card and its level check, and the grown-up card. Text-first; no score, percentage, grade, timer or
// streak anywhere; nothing leaves the device; no links out.

// MARK: - The feature

extension LangAdvanced {
    /// The framework from the bundle, read once (nil when the app copy is missing).
    static let bundledFramework: LangAdvFramework? = loadFramework()

    static let feature = LangFeature(
        id: "advanced",
        title: "Study levels",
        icon: "land:panama",
        order: 20,
        available: { ctx in
            ctx.store.isOlderLearner
                && !studyLevels(band: ctx.store.learnerBand, code: ctx.code, framework: bundledFramework).isEmpty
        },
        makeView: { ctx in AnyView(LangAdvTrackView(ctx: ctx)) }
    )

    /// What the learner may say they can do, per starting point (spec 2, step 2).
    static func canLine(_ level: Int) -> String {
        switch level {
        case 3: return "I can manage everyday things"
        case 4: return "I can tell a story and give reasons"
        case 5: return "I can read articles and argue a case"
        case 6: return "I read and write for study"
        default: return "Just starting"
        }
    }

    /// The special letters offered under every typing box.
    static func letterBank(_ code: String) -> [String] {
        switch code {
        case "es": return ["á", "é", "í", "ó", "ú", "ñ", "ü", "¿", "¡"]
        case "fr": return ["à", "â", "æ", "ç", "é", "è", "ê", "ë", "î", "ï", "ô", "œ", "ù", "û", "ü", "ÿ", "«", "»"]
        case "pt": return ["á", "â", "ã", "à", "ç", "é", "ê", "í", "ó", "ô", "õ", "ú"]
        case "it": return ["à", "è", "é", "ì", "ò", "ù"]
        case "ru": return "абвгдеёжзийклмнопрстуфхцчшщъыьэюя".map { String($0) }
        case "he": return "אבגדהוזחטיכךלמםנןסעפףצץקרשת".map { String($0) } + ["־", "׳", "״"]
        default: return scriptLetterBank(code)
        }
    }

    /// Practice "Match pairs" drills made from a word list, four pairs each (used by Foundations).
    static func matchDrills<R: RandomNumberGenerator>(_ refs: [LangAdvWordRef], sets: Int, rng: inout R) -> [LangAdvDrill] {
        let usable = refs.filter { !$0.word.t.isEmpty && !$0.word.en.isEmpty }.shuffled(using: &rng)
        var out: [LangAdvDrill] = []
        var i = 0
        while out.count < sets, i + 4 <= usable.count {
            let four = Array(usable[i..<(i + 4)])
            let rights = Set(four.map { normalise($0.word.en, code: "en") })
            if rights.count == 4 {
                out.append(.match(LangAdvMatch(id: "found-\(i)", kind: "word-en", pairs: four.map { LangAdvPair(left: $0.word.t, right: $0.word.en) })))
            }
            i += 4
        }
        return out
    }
}

// MARK: - The session (shared by the screens of one visit)

final class LangAdvSession: ObservableObject {
    let ctx: LangPlusContext
    let framework: LangAdvFramework?
    let adv: LangAdvStore
    private var files: [Int: LangLevelFile] = [:]
    private var missing: Set<Int> = []
    private var indexCache: LangAdvWordIndex?

    init(ctx: LangPlusContext, framework: LangAdvFramework? = LangAdvanced.bundledFramework) {
        self.ctx = ctx
        self.framework = framework
        self.adv = LangAdvStore(code: ctx.code)
    }

    var code: String { ctx.code }
    /// True for every right-to-left language (Hebrew, Arabic, Egyptian Arabic, Urdu); the name is kept from before.
    var isHebrew: Bool { LangScript.isRightToLeft(ctx.code) }
    var hasVoice: Bool { ctx.hasVoice }

    var offered: [Int] {
        LangAdvanced.studyLevels(band: ctx.store.learnerBand, code: ctx.code, framework: framework)
    }

    /// A level's file, or nil when it is missing or not ready.
    func file(_ level: Int) -> LangLevelFile? {
        if let hit = files[level] { return hit }
        if missing.contains(level) { return nil }
        guard let loaded = LangAdvanced.loadLevel(code: ctx.code, level: level) else {
            missing.insert(level)
            return nil
        }
        files[level] = loaded
        indexCache = nil
        return loaded
    }

    /// The files of every offered level that is ready, lowest first.
    var readyFiles: [LangLevelFile] {
        offered.sorted().compactMap { file($0) }
    }

    /// Levels 1 and 2 (the children's words) as word references.
    var basics: [LangAdvWordRef] {
        ctx.content.words.map { w in
            LangAdvWordRef(level: 1, word: LangAdvWord(id: w.id, t: w.t, en: w.en, theme: w.group, say: w.say, tr: w.tr),
                           key: LangPlusContext.wordKey(w.id))
        }
    }

    var index: LangAdvWordIndex {
        if let hit = indexCache { return hit }
        let built = LangAdvanced.wordIndex(readyFiles, basics: basics)
        indexCache = built
        return built
    }

    /// Every word of a level as references.
    func words(_ level: Int, unit: String? = nil) -> [LangAdvWordRef] {
        guard let file = file(level) else { return [] }
        let units = unit.map { id in file.units.filter { $0.id == id } } ?? file.units
        return units.flatMap { u in u.words.map { LangAdvWordRef(level: level, word: $0, key: LangAdvanced.wordKey(level: level, id: $0.id)) } }
    }

    func say(_ text: String) {
        guard hasVoice, !text.isEmpty else { return }
        ctx.say(text)
    }

    /// Keeps one result in the progress store, for the word and grammar point the drill is about.
    func record(_ drill: LangAdvDrill, level: Int, result: LangAdvResult) {
        let stored = result.stored
        let skill: LangSkill
        switch drill {
        case .reorder: skill = .b
        case .dictation, .listen, .minpair, .spell: skill = .l
        default: skill = .r
        }
        if !drill.wordID.isEmpty {
            ctx.store.record(code, LangAdvanced.wordKey(level: level, id: drill.wordID), skill: skill, result: stored)
        }
        if !drill.grammarID.isEmpty {
            ctx.store.record(code, LangAdvanced.grammarKey(drill.grammarID), skill: skill, result: stored)
        }
    }
}

// MARK: - Small shared pieces

private struct LangAdvCardStyle: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    fileprivate func advCard() -> some View { modifier(LangAdvCardStyle()) }

    /// Right-to-left for Hebrew text containers only.
    fileprivate func advDir(_ rtl: Bool) -> some View {
        environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

private struct LangAdvButton: View {
    var title: String
    var prominent = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .frame(maxWidth: prominent ? .infinity : nil)
                .background(Color.white.opacity(prominent ? 0.3 : 0.18), in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

/// A screen body: scrolling, padded, white text on the sheet colour, with room under it.
private struct LangAdvScreen<Content: View>: View {
    var title: String
    @ViewBuilder var content: () -> Content
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(16)
            .padding(.bottom, 40)
            .foregroundStyle(.white)
        }
        .background(palette.sheet.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(palette.sheet, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

private struct LangAdvNotChecked: View {
    var languageName: String

    var body: some View {
        Text("These \(languageName) levels have not been checked by speakers of the language yet. Some lines may be a little off.")
            .font(.footnote)
            .opacity(0.85)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Buttons that type the language's special letters into whatever box is being typed in.
private struct LangAdvLetterBank: View {
    var code: String
    var add: (String) -> Void

    var body: some View {
        let letters = LangAdvanced.letterBank(code)
        if !letters.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(letters, id: \.self) { letter in
                        Button {
                            add(LangAdvanced.bankInsert(letter))
                        } label: {
                            Text(letter)
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Type \(letter)")
                    }
                }
                .advDir(LangScript.isRightToLeft(code))
            }
            .accessibilityLabel("Letters")
        }
    }
}

/// Lines laid out left to right (right to left in Hebrew), wrapping like text.
struct LangAdvFlowLayout: Layout {
    var spacing: CGFloat = 0
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            widest = max(widest, x)
            line = max(line, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - 1. Track

struct LangAdvTrackView: View {
    @StateObject private var session: LangAdvSession
    @ObservedObject private var store: LangProgressStore

    init(ctx: LangPlusContext) {
        _session = StateObject(wrappedValue: LangAdvSession(ctx: ctx))
        _store = ObservedObject(wrappedValue: ctx.store)
    }

    var body: some View {
        NavigationStack {
            LangAdvScreen(title: "Study levels") {
                header
                ForEach(session.offered, id: \.self) { level in
                    levelCard(level)
                }
                foundationsCard
                if LangAdvanced.stopAtFour.contains(session.code) && session.offered.contains(4) {
                    Text(LangAdvanced.stopAtFourLine(session.code))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .advCard()
                }
                aboutCard
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(session.ctx.languageName): study levels")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Age group: \(LangAdvanced.bandName(store.learnerBand, framework: session.framework)).")
                .font(.subheadline)
            NavigationLink {
                LangAdvOlderCard(store: store, code: session.code, languageName: session.ctx.languageName,
                                 framework: session.framework, onDone: nil)
            } label: {
                Text("Change age group or level").font(.headline).frame(minHeight: 44)
            }
            if let start = store.advChoice(session.code)?.level, session.offered.contains(start) {
                Text("Starting point: Level \(start). Every level and unit can be opened.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LangAdvNotChecked(languageName: session.ctx.languageName)
        }
        .advCard()
    }

    private func levelCard(_ level: Int) -> some View {
        let plan = session.framework?.level(level)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Level \(level)").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text(LangAdvanced.plain(level, framework: session.framework)).font(.headline)
            if let plan = plan, !plan.cando.isEmpty {
                DisclosureGroup("What will I be able to do?") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.cando) { item in
                            Text("• " + item.en).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 6)
                }
                .tint(.white)
            }
            if session.file(level) != nil {
                NavigationLink {
                    LangAdvLevelView(session: session, level: level)
                } label: {
                    Text("Open Level \(level)")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(Color.white.opacity(0.25), in: Capsule())
                }
                Text("Kept on this phone: it works without the internet.").font(.footnote).opacity(0.85)
            } else {
                Text("This level is not ready yet.").font(.subheadline)
            }
        }
        .advCard()
    }

    private var foundationsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Foundations").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text("The \(session.basics.count) words of levels 1 and 2, as a word list you can search and practise.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                LangAdvWordListView(session: session, title: "Foundations", refs: session.basics, level: 1, practice: true)
            } label: {
                Text("Open Foundations").font(.headline).frame(minHeight: 44)
            }
        }
        .advCard()
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                LangAdvAboutView(session: session)
            } label: {
                Text("About these levels").font(.headline).frame(minHeight: 44)
            }
            NavigationLink {
                LangAdvMyWordsView(session: session)
            } label: {
                Text("My words").font(.headline).frame(minHeight: 44)
            }
        }
        .advCard()
    }
}

// MARK: - About

struct LangAdvAboutView: View {
    @ObservedObject var session: LangAdvSession
    @ObservedObject private var adv: LangAdvStore
    @State private var confirmClear = false

    init(session: LangAdvSession) {
        self.session = session
        _adv = ObservedObject(wrappedValue: session.adv)
    }

    private var lines: [String] {
        if let honesty = session.framework?.honesty, !honesty.isEmpty { return honesty }
        return [
            "The level names are a guide to the kind of task, not a certificate. The app never tells you which level you \"are\".",
            "Levels 5 and 6 mean harder tasks inside the app's own subjects (nature, climate, geography), not general fluency.",
            "No piece of writing is marked as good or bad. Drills have right answers; writing has a checklist and a model answer.",
            "Every level stays marked as not yet checked until a fluent speaker has read it.",
        ]
    }

    var body: some View {
        LangAdvScreen(title: "About these levels") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(lines, id: \.self) { line in
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
                if LangAdvanced.stopAtFour.contains(session.code), let why = session.framework?.languages[session.code]?.why, !why.isEmpty {
                    Text(why).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(session.readyFiles, id: \.level) { file in
                    if !file.about.isEmpty {
                        Text("Level \(file.level): \(file.about)").font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .advCard()
            VStack(alignment: .leading, spacing: 10) {
                Text("Your writing").font(.headline)
                Text("Drafts are kept only on this phone. Nothing is sent anywhere.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if !adv.record.drafts.isEmpty {
                    LangAdvButton(title: "Clear my writing") { confirmClear = true }
                }
            }
            .advCard()
        }
        .confirmationDialog("Delete every draft on this phone? This cannot be undone.", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete all drafts", role: .destructive) { adv.clearDrafts() }
            Button("Keep them", role: .cancel) {}
        }
    }
}

// MARK: - 2. Level

struct LangAdvLevelView: View {
    @ObservedObject var session: LangAdvSession
    var level: Int
    @ObservedObject private var adv: LangAdvStore

    init(session: LangAdvSession, level: Int) {
        self.session = session
        self.level = level
        _adv = ObservedObject(wrappedValue: session.adv)
    }

    var body: some View {
        LangAdvScreen(title: "Level \(level)") {
            if let file = session.file(level) {
                Text(LangAdvanced.plain(level, framework: session.framework)).font(.title3.bold())
                HStack(spacing: 10) {
                    NavigationLink {
                        LangAdvGrammarView(session: session)
                    } label: {
                        Text("Grammar reference").font(.headline).padding(.horizontal, 14).frame(minHeight: 48)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    NavigationLink {
                        LangAdvWordListView(session: session, title: "Level \(level) words", refs: session.words(level), level: level, practice: false)
                    } label: {
                        Text("Word list").font(.headline).padding(.horizontal, 14).frame(minHeight: 48)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                }
                ForEach(file.units) { unit in
                    NavigationLink {
                        LangAdvUnitView(session: session, level: level, unitID: unit.id)
                    } label: {
                        unitCard(unit)
                    }
                    .buttonStyle(.plain)
                }
                if !file.reviewed { LangAdvNotChecked(languageName: session.ctx.languageName) }
            } else {
                Text("This level is not ready yet.").advCard()
            }
        }
    }

    private func unitCard(_ unit: LangAdvUnit) -> some View {
        let state = adv.unit(unit.id)
        let place = AnimalLibrary.landscapes.first(where: { $0.id == unit.habitat })?.title ?? ""
        return HStack(alignment: .top, spacing: 12) {
            session.ctx.picture("animal:\(unit.animal)", size: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(unit.title.en).font(.headline).fixedSize(horizontal: false, vertical: true)
                if unit.title.t != unit.title.en && !unit.title.t.isEmpty {
                    Text(unit.title.t).font(.subheadline).advDir(session.isHebrew).fixedSize(horizontal: false, vertical: true)
                }
                if !place.isEmpty { Text(place).font(.footnote).opacity(0.85) }
                HStack(spacing: 10) {
                    tick("Read", on: !state.read.isEmpty)
                    tick("Practised", on: state.sets > 0)
                    tick("Wrote", on: !state.wrote.isEmpty)
                }
                .font(.footnote)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .advCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func tick(_ word: String, on: Bool) -> some View {
        if on {
            Label(word, systemImage: "checkmark")
        }
    }
}

// MARK: - 3. Unit

struct LangAdvUnitView: View {
    @ObservedObject var session: LangAdvSession
    var level: Int
    var unitID: String
    @State private var tab = 0
    @State private var set: [LangAdvDrill] = []
    @State private var practising = false

    var body: some View {
        let unit = session.file(level)?.unit(unitID)
        LangAdvScreen(title: unit?.title.en ?? "Unit") {
            if let unit = unit {
                Picker("Part", selection: $tab) {
                    Text("Read").tag(0)
                    Text("Grammar").tag(1)
                    Text("Practise").tag(2)
                    Text("Write").tag(3)
                }
                .pickerStyle(.segmented)
                switch tab {
                case 0: readTab(unit)
                case 1: grammarTab(unit)
                case 2: practiseTab(unit)
                default: writeTab(unit)
                }
            } else {
                Text("This unit is not ready yet.").advCard()
            }
        }
        .navigationDestination(isPresented: $practising) {
            LangAdvDrillView(session: session, level: level, unitID: unitID, title: "Practise", drills: set, again: {
                // A fresh set, opened again once this one has closed.
                newSet()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { practising = !set.isEmpty }
            })
        }
    }

    private func readTab(_ unit: LangAdvUnit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if unit.texts.isEmpty { Text("No texts in this unit yet.") }
            ForEach(unit.texts) { text in
                NavigationLink {
                    LangAdvReaderView(session: session, level: level, unitID: unitID, text: text)
                } label: {
                    row(text.title.en.isEmpty ? text.title.t : text.title.en, sub: text.title.t == text.title.en ? "" : text.title.t,
                        done: session.adv.unit(unitID).read.contains(text.id))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func grammarTab(_ unit: LangAdvUnit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if unit.grammar.isEmpty { Text("No grammar points in this unit yet.") }
            ForEach(unit.grammar) { entry in
                NavigationLink {
                    LangAdvGrammarPointView(session: session, level: level, entry: entry)
                } label: {
                    row(entry.title.en, sub: entry.title.t == entry.title.en ? "" : entry.title.t, done: false)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func practiseTab(_ unit: LangAdvUnit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A set has 10 items of different kinds. Items you miss come back once later in the set.")
                .fixedSize(horizontal: false, vertical: true)
            if !session.hasVoice {
                Text("This phone has no \(session.ctx.languageName) voice, so listening items are shown as reading items.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LangAdvButton(title: "Start a set", prominent: true) {
                newSet()
                practising = !set.isEmpty
            }
            NavigationLink {
                LangAdvWordListView(session: session, title: "Unit words", refs: session.words(level, unit: unitID), level: level, practice: false)
            } label: {
                Text("Words in this unit").font(.headline).frame(minHeight: 44)
            }
        }
        .advCard()
    }

    private func writeTab(_ unit: LangAdvUnit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if unit.writing.isEmpty { Text("No writing tasks in this unit yet.") }
            ForEach(unit.writing) { task in
                NavigationLink {
                    LangAdvWritingView(session: session, level: level, unitID: unitID, writing: task)
                } label: {
                    row(task.prompt.en, sub: "", done: session.adv.draft(task.id) != nil)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ title: String, sub: String, done: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if !sub.isEmpty {
                    Text(sub).font(.subheadline).advDir(session.isHebrew).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if done { Image(systemName: "checkmark").accessibilityLabel("Opened before") }
            Image(systemName: "chevron.right").accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .advCard()
    }

    private func newSet() {
        guard let unit = session.file(level)?.unit(unitID) else { return }
        var rng = SystemRandomNumberGenerator()
        set = LangAdvanced.buildSet(unit, size: 10, hasVoice: session.hasVoice, code: session.code,
                                    framework: session.framework, rng: &rng)
    }
}

// MARK: - 4. Grammar reference

struct LangAdvGrammarView: View {
    @ObservedObject var session: LangAdvSession
    @State private var query = ""

    var body: some View {
        let hits = LangAdvanced.searchGrammar(session.readyFiles, framework: session.framework, query: query, code: session.code)
        let levels = Array(Set(hits.map { $0.level })).sorted()
        LangAdvScreen(title: "Grammar reference") {
            if hits.isEmpty {
                Text(query.isEmpty ? "No grammar points yet." : "Nothing found for “\(query)”.").advCard()
            }
            ForEach(levels, id: \.self) { level in
                Text("Level \(level)").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                ForEach(hits.filter { $0.level == level }) { hit in
                    NavigationLink {
                        LangAdvGrammarPointView(session: session, level: hit.level, entry: hit.entry,
                                                fallbackTitle: hit.title.en, fallbackNote: hit.note)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hit.title.en).font(.headline).multilineTextAlignment(.leading)
                            if !hit.title.t.isEmpty && hit.title.t != hit.title.en {
                                Text(hit.title.t).font(.subheadline).advDir(session.isHebrew)
                            }
                        }
                        .foregroundStyle(.white)
                        .advCard()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .searchable(text: $query, prompt: "Search grammar")
    }
}

struct LangAdvGrammarPointView: View {
    @ObservedObject var session: LangAdvSession
    var level: Int
    var entry: LangAdvGrammarEntry?
    var fallbackTitle: String = ""
    var fallbackNote: String = ""
    @State private var drills: [LangAdvDrill] = []
    @State private var practising = false

    var body: some View {
        LangAdvScreen(title: entry?.title.en ?? fallbackTitle) {
            if let entry = entry {
                content(entry)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(fallbackTitle).font(.title3.bold())
                    if !fallbackNote.isEmpty { Text(fallbackNote).fixedSize(horizontal: false, vertical: true) }
                    Text("The full explanation for this point is not ready yet.").font(.subheadline)
                }
                .advCard()
            }
        }
        .navigationDestination(isPresented: $practising) {
            LangAdvDrillView(session: session, level: level, unitID: nil, title: "Practise this", drills: drills, again: nil)
        }
    }

    @ViewBuilder
    private func content(_ entry: LangAdvGrammarEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.title.en).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if !entry.title.t.isEmpty && entry.title.t != entry.title.en {
                Text(entry.title.t).font(.headline).advDir(session.isHebrew)
            }
            if !entry.explain.en.isEmpty { Text(entry.explain.en).fixedSize(horizontal: false, vertical: true) }
            if !entry.explain.t.isEmpty && entry.explain.t != entry.explain.en {
                Text(entry.explain.t).fixedSize(horizontal: false, vertical: true).advDir(session.isHebrew)
            }
        }
        .advCard()
        if let table = entry.table, !table.rows.isEmpty {
            LangAdvTableView(table: table, rtl: session.isHebrew, hidden: [], answers: .constant([]))
                .advCard()
        }
        if !entry.examples.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Examples").font(.headline)
                ForEach(entry.examples, id: \.self) { ex in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .top) {
                            Text(highlighted(ex.t, ex.hl)).advDir(session.isHebrew).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if session.hasVoice {
                                Button { session.say(ex.t) } label: { Image(systemName: "speaker.wave.2.fill").frame(width: 44, height: 44) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Hear it")
                            }
                        }
                        if !ex.tr.isEmpty { Text(ex.tr).font(.footnote).italic() }
                        if !ex.en.isEmpty && ex.en != ex.t { Text(ex.en).font(.subheadline).opacity(0.85) }
                    }
                }
            }
            .advCard()
        }
        if let src = session.file(level)?.source(entry.src) {
            Text("Source: \(src.what)\(src.year.isEmpty ? "" : " (\(src.year))")").font(.footnote).opacity(0.85)
        }
        if entry.hasTable {
            LangAdvButton(title: "Practise this", prominent: true) {
                var rng = SystemRandomNumberGenerator()
                drills = LangAdvanced.tableDrills(entry, count: 3, rng: &rng)
                practising = !drills.isEmpty
            }
        }
    }

    private func highlighted(_ text: String, _ words: [String]) -> AttributedString {
        var out = AttributedString(text)
        for word in words where !word.isEmpty {
            if let range = out.range(of: word) {
                out[range].font = .body.bold()
                out[range].underlineStyle = .single
            }
        }
        return out
    }
}

/// A grammar table. Hidden cells become boxes to type in (`answers`, in the order of `hidden`).
struct LangAdvTableView: View {
    var table: LangAdvTable
    var rtl: Bool
    var hidden: [[Int]]
    @Binding var answers: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !table.caption.en.isEmpty { Text(table.caption.en).font(.subheadline.bold()) }
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    if !table.cols.isEmpty {
                        GridRow {
                            Text("")
                            ForEach(Array(table.cols.enumerated()), id: \.offset) { _, col in
                                Text(col).font(.footnote.bold())
                            }
                        }
                    }
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { r, row in
                        GridRow {
                            Text(row.h).font(.footnote.bold())
                            ForEach(Array(row.cells.enumerated()), id: \.offset) { c, cell in
                                cellView(r, c, cell)
                            }
                        }
                    }
                }
                .advDir(rtl)
            }
        }
    }

    @ViewBuilder
    private func cellView(_ r: Int, _ c: Int, _ cell: LangAdvCell) -> some View {
        if let slot = hidden.firstIndex(where: { $0.count >= 2 && $0[0] == r && $0[1] == c }) {
            TextField("?", text: Binding(
                get: { slot < answers.count ? answers[slot] : "" },
                set: { value in
                    while answers.count <= slot { answers.append("") }
                    answers[slot] = value
                }))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(6)
                .frame(minWidth: 90, minHeight: 44)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("Missing: \(row(r)), \(col(c))")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(cell.t)
                if !cell.tr.isEmpty { Text(cell.tr).font(.caption2).italic() }
            }
        }
    }

    private func row(_ r: Int) -> String { table.rows.indices.contains(r) ? table.rows[r].h : "" }
    private func col(_ c: Int) -> String { table.cols.indices.contains(c) ? table.cols[c] : "" }
}

// MARK: - 5. Reader

private struct LangAdvRun: Identifiable {
    var id: Int
    var text: String
    var start: Int
    var isWord: Bool
}

private struct LangAdvGlossCard: Identifiable {
    let id = UUID()
    var hit: LangAdvGlossHit
}

struct LangAdvReaderView: View {
    @ObservedObject var session: LangAdvSession
    var level: Int
    var unitID: String
    var text: LangAdvText
    @State private var card: LangAdvGlossCard?
    @State private var showEnglish = false
    @State private var marked: Int?

    var body: some View {
        ScrollViewReader { proxy in
            LangAdvScreen(title: text.title.en.isEmpty ? "Read" : text.title.en) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(text.title.t.isEmpty ? text.title.en : text.title.t).font(.title3.bold()).advDir(session.isHebrew)
                    if text.invented {
                        Text("A practice text written for this app").font(.footnote).italic()
                    }
                    Text("Tap any word to see what it means.").font(.footnote).opacity(0.85)
                }
                ForEach(Array(text.body.enumerated()), id: \.offset) { i, paragraph in
                    paragraphView(i, paragraph)
                        .id("p\(i)")
                }
                if let table = text.table, !table.rows.isEmpty {
                    LangAdvTableView(table: table, rtl: session.isHebrew, hidden: [], answers: .constant([])).advCard()
                }
                if !text.questions.isEmpty {
                    Text("Questions").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(text.questions) { q in
                        LangAdvQuestionView(session: session, question: q) {
                            guard let at = q.whereAt else { return }
                            let target = min(max(0, at), max(0, text.body.count - 1))
                            marked = target
                            withAnimation(session.ctx.reduceMotion ? nil : .default) { proxy.scrollTo("p\(target)", anchor: .top) }
                        }
                    }
                }
                factsView
            }
        }
        .onAppear { session.adv.markRead(unit: unitID, text: text.id) }
        .sheet(item: $card) { card in
            glossSheet(card.hit)
                .presentationDetents([.medium])
        }
    }

    private func runs(_ paragraph: String) -> [LangAdvRun] {
        if LangScript.noSpaces(session.code), let i = text.body.firstIndex(of: paragraph) {
            return LangAdvanced.readerPieces(text, paragraph: i, index: session.index, code: session.code).enumerated().map { n, piece in
                LangAdvRun(id: n, text: piece.text, start: piece.start, isWord: piece.isWord)
            }
        }
        var out: [LangAdvRun] = []
        var current = ""
        var start = 0
        var word = false
        for (i, ch) in paragraph.enumerated() {
            let isWord = ch.isLetter || ch.isNumber || ch == "'" || ch == "’" || ch == "־" || ch == "-"
                || ch.unicodeScalars.allSatisfy { $0.properties.generalCategory == .nonspacingMark }
            if current.isEmpty {
                start = i
                word = isWord
            } else if isWord != word {
                out.append(LangAdvRun(id: out.count, text: current, start: start, isWord: word))
                current = ""
                start = i
                word = isWord
            }
            current.append(ch)
        }
        if !current.isEmpty { out.append(LangAdvRun(id: out.count, text: current, start: start, isWord: word)) }
        return out
    }

    private func paragraphView(_ i: Int, _ paragraph: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                LangAdvFlowLayout(lineSpacing: LangAdvanced.markedScripts.contains(session.code) || session.code == "vi" ? 10 : 4) {
                    ForEach(runs(paragraph)) { run in
                        if run.isWord {
                            Text(run.text)
                                .font(.title3)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(i, run) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint("Shows the meaning")
                        } else {
                            Text(run.text).font(.title3).padding(.vertical, 3)
                        }
                    }
                }
                .advDir(session.isHebrew)
                if session.hasVoice {
                    Button { session.say(paragraph) } label: {
                        Image(systemName: "speaker.wave.2.fill").frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hear this paragraph")
                }
            }
            if text.kana.indices.contains(i) { Text(text.kana[i]).font(.footnote) }
            if text.tr.indices.contains(i) { Text(text.tr[i]).font(.footnote).italic() }
        }
        .advCard()
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white, lineWidth: marked == i ? 3 : 0))
        .accessibilityElement(children: .contain)
    }

    private func tap(_ paragraph: Int, _ run: LangAdvRun) {
        if let hit = LangAdvanced.glossAt(text, paragraph: paragraph, offset: run.start, index: session.index, code: session.code) {
            card = LangAdvGlossCard(hit: hit)
        } else {
            card = LangAdvGlossCard(hit: LangAdvGlossHit(surface: run.text, en: ""))
        }
    }

    private func glossSheet(_ hit: LangAdvGlossHit) -> some View {
        LangAdvGlossSheet(session: session, hit: hit)
    }

    @ViewBuilder
    private var factsView: some View {
        let file = session.file(level)
        if !text.facts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Facts in this text").font(.headline)
                ForEach(Array(text.facts.enumerated()), id: \.offset) { _, fact in
                    let src = file?.source(fact.src)
                    let year = fact.year.isEmpty ? (src?.year ?? "") : fact.year
                    Text("• \(fact.claim)" + (src == nil ? "" : " — \(src!.what)") + (year.isEmpty ? "" : " (\(year))"))
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .advCard()
        }
    }
}

private struct LangAdvGlossSheet: View {
    @ObservedObject var session: LangAdvSession
    var hit: LangAdvGlossHit
    @ObservedObject private var adv: LangAdvStore
    @Environment(\.palette) private var palette

    init(session: LangAdvSession, hit: LangAdvGlossHit) {
        self.session = session
        self.hit = hit
        _adv = ObservedObject(wrappedValue: session.adv)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(hit.surface).font(.title.bold()).advDir(session.isHebrew)
                if hit.en.isEmpty {
                    Text("This word is not in the word lists yet.")
                } else {
                    Text(hit.en).font(.title3).fixedSize(horizontal: false, vertical: true)
                }
                if !hit.base.isEmpty && LangAdvanced.normalise(hit.base, code: session.code) != LangAdvanced.normalise(hit.surface, code: session.code) {
                    Text("Dictionary form: \(hit.base)").advDir(session.isHebrew)
                }
                if !hit.note.isEmpty { Text(hit.note).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                if !hit.say.isEmpty { Text("Sounds like: \(hit.say)").font(.subheadline) }
                HStack(spacing: 10) {
                    if session.hasVoice {
                        LangAdvButton(title: "Hear it") { session.say(hit.surface) }
                    }
                    if let key = hit.wordKey {
                        if adv.record.mine.contains(key) {
                            Text("In my words").font(.headline)
                        } else {
                            LangAdvButton(title: "Add to my words") {
                                adv.addMine(key)
                                session.ctx.store.record(session.code, key, skill: .r, result: .seen)
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
        }
        .background(palette.sheet.ignoresSafeArea())
    }
}

/// One reading question. Answers are checked on the phone; nothing is counted.
private struct LangAdvQuestionView: View {
    @ObservedObject var session: LangAdvSession
    var question: LangAdvQuestion
    var showWhere: () -> Void
    @State private var typed = ""
    @State private var order: [Int] = []
    @State private var check: LangAdvCheck?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.q.en).font(.headline).fixedSize(horizontal: false, vertical: true)
            if !question.q.t.isEmpty && question.q.t != question.q.en {
                Text(question.q.t).font(.subheadline).advDir(session.isHebrew).fixedSize(horizontal: false, vertical: true)
            }
            answerArea
            if let check = check { LangAdvResultLine(check: check, judged: nil) }
            if question.whereAt != nil {
                Button("Show me where", action: showWhere).font(.headline).frame(minHeight: 44)
            }
        }
        .advCard()
    }

    @ViewBuilder
    private var answerArea: some View {
        switch question.type {
        case "choice":
            ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                LangAdvButton(title: option) { check = LangAdvanced.checkQuestion(question, given: .index(i), code: session.code) }
            }
        case "truefalse":
            HStack(spacing: 10) {
                LangAdvButton(title: "True") { check = LangAdvanced.checkQuestion(question, given: .index(1), code: session.code) }
                LangAdvButton(title: "False") { check = LangAdvanced.checkQuestion(question, given: .index(0), code: session.code) }
            }
        case "order":
            Text("Tap them in order.").font(.subheadline)
            ForEach(Array(question.items.enumerated()), id: \.offset) { i, item in
                Button {
                    if let at = order.firstIndex(of: i) { order.remove(at: at) } else { order.append(i) }
                    if order.count == question.items.count {
                        check = LangAdvanced.checkQuestion(question, given: .order(order), code: session.code)
                    } else {
                        check = nil
                    }
                } label: {
                    HStack {
                        Text(order.firstIndex(of: i).map { "\($0 + 1)." } ?? "–").frame(width: 28)
                        Text(item).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 10)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        default:
            TextField("Your answer", text: $typed)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(.black)
                .advDir(session.isHebrew)
            LangAdvLetterBank(code: session.code) { typed += $0 }
            LangAdvButton(title: "Check") { check = LangAdvanced.checkQuestion(question, given: .text(typed), code: session.code) }
        }
    }
}

/// What a check found, in words. Never a score.
private struct LangAdvResultLine: View {
    var check: LangAdvCheck
    /// For a judged answer: nil until the learner has chosen.
    var judged: LangAdvResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(headline).font(.headline)
            if !check.show.isEmpty && check.result != .right {
                Text(check.result == .judge ? "Compare with yours:" : "The answer:").font(.subheadline)
                Text(check.show).fixedSize(horizontal: false, vertical: true)
            }
            if let at = check.firstDifference, check.result == .wrong {
                Text("The first difference is at letter \(at + 1).").font(.subheadline)
            }
            if !check.note.isEmpty { Text(check.note).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { AccessibilityNotification.Announcement(headline).post() }
    }

    private var headline: String {
        switch judged ?? check.result {
        case .right: return "Right."
        case .helped: return LangAdvanced.helpedNotes.contains(check.note) ? "Right. \(check.note)." : "Nearly: see the note."
        case .wrong: return "Not this time. It will come back later."
        case .judge: return "This answer is not on the list. Does yours mean the same?"
        }
    }
}

// MARK: - 6. Drills

struct LangAdvDrillView: View {
    @ObservedObject var session: LangAdvSession
    var level: Int
    var unitID: String?
    var title: String
    var again: (() -> Void)?
    @State private var queue: [LangAdvDrill]
    @State private var at = 0
    @State private var cameBack: Set<String> = []
    @State private var toSeeAgain: [String] = []
    @State private var check: LangAdvCheck?
    @State private var judged: LangAdvResult?
    @State private var finished = false
    // Answers being made.
    @State private var texts: [String] = []
    @State private var order: [Int] = []
    @State private var pairs: [Int] = []
    @State private var rights: [Int] = []
    @State private var covered = false
    @State private var focus = 0
    @Environment(\.dismiss) private var dismiss

    init(session: LangAdvSession, level: Int, unitID: String?, title: String, drills: [LangAdvDrill], again: (() -> Void)?) {
        self.session = session
        self.level = level
        self.unitID = unitID
        self.title = title
        self.again = again
        _queue = State(initialValue: drills)
    }

    var body: some View {
        LangAdvScreen(title: title) {
            if finished || queue.isEmpty {
                finishedView
            } else {
                let drill = queue[min(at, queue.count - 1)]
                Text("Item \(at + 1)").font(.footnote).opacity(0.0).accessibilityHidden(true)
                LangAdvDrillItem(code: session.code, say: { text, slow in session.ctx.say(text, slow: slow) }, drill: drill,
                                 texts: $texts, order: $order, pairs: $pairs, rights: rights,
                                 covered: $covered, focus: $focus, locked: check != nil)
                    .id(drill.id + "#\(at)")
                if let check = check {
                    LangAdvResultLine(check: check, judged: judged)
                    if check.result == .judge && judged == nil {
                        HStack(spacing: 10) {
                            LangAdvButton(title: "Mine means the same") { judge(.helped, drill) }
                            LangAdvButton(title: "I missed it") { judge(.wrong, drill) }
                        }
                    } else {
                        LangAdvButton(title: "Next", prominent: true) { next() }
                    }
                } else {
                    HStack(spacing: 10) {
                        LangAdvButton(title: "Check", prominent: true) { checkNow(drill) }
                        LangAdvButton(title: "I don't know") { dontKnow(drill) }
                    }
                }
            }
        }
        .onAppear { reset(for: queue.first) }
    }

    private var finishedView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Set finished").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if toSeeAgain.isEmpty {
                Text("Nothing to see again from this set.")
            } else {
                Text("To see again:").font(.headline)
                ForEach(toSeeAgain, id: \.self) { line in
                    Text("• " + line).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let again = again {
                LangAdvButton(title: "Another set", prominent: true) {
                    again()
                    dismiss()
                }
            }
            LangAdvButton(title: "Done") { dismiss() }
        }
        .advCard()
        .onAppear {
            if let unitID = unitID { session.adv.finishedSet(unit: unitID) }
        }
    }

    private func reset(for drill: LangAdvDrill?) {
        check = nil
        judged = nil
        covered = false
        focus = 0
        order = []
        guard let drill = drill else { return }
        switch drill {
        case .cloze(let d): texts = Array(repeating: "", count: max(1, d.answers.count))
        case .table(let d): texts = Array(repeating: "", count: d.hide.count)
        case .forms(let d): texts = Array(repeating: "", count: d.ask.count)
        case .fix(let d): texts = [d.t]
        case .match(let d):
            pairs = Array(repeating: -1, count: d.pairs.count)
            rights = Array(d.pairs.indices).shuffled()
            texts = []
        default: texts = [""]
        }
    }

    private func answer(for drill: LangAdvDrill) -> LangAdvAnswer {
        switch drill {
        case .reorder: return .order(order)
        case .match: return .pairs(pairs)
        case .minpair, .listen: return .index(order.first ?? -1)
        case .cloze(let d) where !d.options.isEmpty && d.answers.count == 1: return .index(order.first ?? -1)
        default: return texts.count == 1 ? .text(texts[0]) : .texts(texts)
        }
    }

    private func checkNow(_ drill: LangAdvDrill) {
        let result = LangAdvanced.checkAnswer(drill, given: answer(for: drill), code: session.code)
        check = result
        if result.result != .judge { settle(result.result, drill) }
    }

    private func dontKnow(_ drill: LangAdvDrill) {
        var result = LangAdvanced.checkAnswer(drill, given: .text(""), code: session.code)
        result.result = .wrong
        if result.show.isEmpty, case .match(let d) = drill { result.show = d.pairs.map { "\($0.left) = \($0.right)" }.joined(separator: "\n") }
        check = result
        settle(.wrong, drill)
    }

    private func judge(_ result: LangAdvResult, _ drill: LangAdvDrill) {
        judged = result
        settle(result, drill)
    }

    private func settle(_ result: LangAdvResult, _ drill: LangAdvDrill) {
        session.record(drill, level: level, result: result)
        guard result == .wrong else { return }
        if !cameBack.contains(drill.id) {
            cameBack.insert(drill.id)
            queue.append(drill)
        }
        let line = LangAdvDrillItem.promptLine(drill)
        if !line.isEmpty && !toSeeAgain.contains(line) { toSeeAgain.append(line) }
    }

    private func next() {
        if at + 1 < queue.count {
            at += 1
            reset(for: queue[at])
        } else {
            finished = true
        }
    }
}

/// The body of one drill: what is asked and the controls to answer.
private struct LangAdvDrillItem: View {
    var code: String
    /// Says a text in the language; the flag asks for slow speech.
    var say: (String, Bool) -> Void
    var drill: LangAdvDrill
    @Binding var texts: [String]
    @Binding var order: [Int]
    @Binding var pairs: [Int]
    var rights: [Int]
    @Binding var covered: Bool
    @Binding var focus: Int
    var locked: Bool
    @FocusState private var focused: Int?

    /// A short line naming the item, for "To see again".
    static func promptLine(_ drill: LangAdvDrill) -> String {
        switch drill {
        case .cloze(let d): return d.t
        case .reorder(let d): return d.en.isEmpty ? d.tokens.joined(separator: " ") : d.en
        case .match(let d): return d.pairs.map { $0.left }.joined(separator: ", ")
        case .table(let d): return d.title.en
        case .forms(let d): return d.resolved?.t ?? d.word
        case .translate(let d), .rephrase(let d), .transform(let d): return d.prompt
        case .fix(let d): return d.t
        case .dictation(let d), .lookcover(let d): return d.t
        case .minpair(let d): return "\(d.a.t) / \(d.b.t)"
        case .listen(let d): return d.q.en.isEmpty ? d.t : d.q.en
        case .spell(let d): return d.resolved?.t ?? d.word
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kindName).font(.footnote.bold()).opacity(0.85)
            content
        }
        .advCard()
        .disabled(locked)
    }

    private var kindName: String {
        switch drill {
        case .cloze: return "Fill the gap"
        case .reorder: return "Put the words in order"
        case .match: return "Match the pairs"
        case .table: return "Fill the table"
        case .forms: return "Give the form"
        case .translate: return "Translate"
        case .rephrase: return "Say it another way"
        case .transform: return "Change the sentence"
        case .fix: return "Find and mend the slip"
        case .dictation: return "Listen and write"
        case .lookcover: return "Look, cover, write"
        case .minpair: return "Which one did you hear?"
        case .listen(let d): return d.asText ? "Read and choose" : "Listen and choose"
        case .spell: return "Spell it"
        }
    }

    private var rtl: Bool { LangScript.isRightToLeft(code) }

    @ViewBuilder
    private var content: some View {
        switch drill {
        case .cloze(let d): cloze(d)
        case .reorder(let d): reorder(d)
        case .match(let d): match(d)
        case .table(let d):
            if let table = d.table {
                Text(d.title.en).font(.headline)
                LangAdvTableView(table: table, rtl: rtl, hidden: d.hide, answers: $texts)
                bank
            }
        case .forms(let d): forms(d)
        case .translate(let d), .rephrase(let d), .transform(let d): translate(d)
        case .fix(let d):
            Text(d.t).font(.title3).advDir(rtl).fixedSize(horizontal: false, vertical: true)
            Text("Mend the one slip and write the whole sentence.").font(.subheadline)
            field(0, "The mended sentence", long: true)
            bank
        case .dictation(let d):
            hear(d.t)
            field(0, "Write what you hear", long: true)
            bank
        case .lookcover(let d): lookcover(d)
        case .minpair(let d):
            hear(d.spoken == 1 ? d.b.t : d.a.t)
            choices([d.a.t, d.b.t])
        case .listen(let d):
            if d.asText {
                Text(d.t).font(.title3).advDir(rtl).fixedSize(horizontal: false, vertical: true)
            } else {
                hear(d.t)
            }
            if !d.q.en.isEmpty { Text(d.q.en).font(.headline) }
            if !d.q.t.isEmpty && d.q.t != d.q.en { Text(d.q.t).font(.subheadline).advDir(rtl) }
            choices(d.options)
        case .spell(let d):
            hear(d.resolved?.t ?? "")
            if let en = d.resolved?.en, !en.isEmpty { Text("Meaning: \(en)").font(.subheadline) }
            field(0, "Spell the word", long: false)
        }
    }

    private var bank: some View {
        LangAdvLetterBank(code: code) { letter in
            let slot = max(0, focus)
            while texts.count <= slot { texts.append("") }
            texts[slot] += letter
        }
    }

    private func field(_ slot: Int, _ prompt: String, long: Bool) -> some View {
        TextField(prompt, text: Binding(
            get: { slot < texts.count ? texts[slot] : "" },
            set: { value in
                while texts.count <= slot { texts.append("") }
                texts[slot] = value
            }), axis: long ? .vertical : .horizontal)
            .lineLimit(long ? 1...5 : 1...1)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(10)
            .frame(minHeight: 48)
            .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.black)
            .advDir(rtl)
            .focused($focused, equals: slot)
            .onChange(of: focused) { _, value in if let value = value { focus = value } }
    }

    private func hear(_ text: String) -> some View {
        HStack(spacing: 10) {
            LangAdvButton(title: "Hear it") { say(text, false) }
            LangAdvButton(title: "Slower") { say(text, true) }
        }
    }

    private func choices(_ options: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, option in
                Button {
                    order = [i]
                } label: {
                    HStack {
                        Text(option).multilineTextAlignment(.leading).advDir(rtl)
                        Spacer(minLength: 0)
                        if order.first == i { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .background(Color.white.opacity(order.first == i ? 0.3 : 0.14), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(order.first == i ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func cloze(_ d: LangAdvCloze) -> some View {
        Text(d.t).font(.title3).advDir(rtl).fixedSize(horizontal: false, vertical: true)
        if !d.en.isEmpty { Text(d.en).font(.subheadline).opacity(0.85) }
        if !d.options.isEmpty && d.answers.count == 1 {
            choices(d.options)
        } else {
            ForEach(0..<max(1, d.answers.count), id: \.self) { i in
                field(i, d.answers.count > 1 ? "Gap \(i + 1)" : "The missing word", long: false)
            }
            bank
        }
    }

    @ViewBuilder
    private func reorder(_ d: LangAdvReorder) -> some View {
        if !d.en.isEmpty { Text(d.en).font(.subheadline) }
        Text(order.map { d.tokens.indices.contains($0) ? d.tokens[$0] : "" }.joined(separator: " "))
            .font(.title3)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(8)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .advDir(rtl)
            .accessibilityLabel("Your sentence")
        LangAdvFlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(Array(d.tokens.enumerated()), id: \.offset) { i, token in
                let used = order.contains(i)
                Button {
                    if let at = order.firstIndex(of: i) { order.remove(at: at) } else { order.append(i) }
                } label: {
                    Text(token)
                        .font(.title3)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(used ? 0.06 : 0.22), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(used ? 0.3 : 0), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(used ? "\(token), placed" : token)
            }
        }
        .advDir(rtl)
        if !order.isEmpty { Button("Start again") { order = [] }.frame(minHeight: 44) }
    }

    @ViewBuilder
    private func match(_ d: LangAdvMatch) -> some View {
        Text("For each one, choose its partner.").font(.subheadline)
        ForEach(Array(d.pairs.enumerated()), id: \.offset) { i, pair in
            HStack(spacing: 8) {
                Text(pair.left).font(.headline).advDir(rtl).frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    ForEach(rights, id: \.self) { r in
                        if d.pairs.indices.contains(r) {
                            Button(d.pairs[r].right) { if i < pairs.count { pairs[i] = r } }
                        }
                    }
                } label: {
                    let chosen = i < pairs.count && d.pairs.indices.contains(pairs[i]) ? d.pairs[pairs[i]].right : "Choose"
                    Text(chosen)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.white)
                }
            }
        }
    }

    @ViewBuilder
    private func forms(_ d: LangAdvFormsDrill) -> some View {
        if let word = d.resolved {
            Text(word.t).font(.title2.bold()).advDir(rtl)
            if !word.en.isEmpty { Text(word.en).font(.subheadline) }
            ForEach(Array(d.ask.enumerated()), id: \.offset) { i, key in
                Text(LangAdvanced.formLabel(key)).font(.subheadline.bold())
                field(i, LangAdvanced.formLabel(key), long: false)
            }
            bank
        }
    }

    @ViewBuilder
    private func translate(_ d: LangAdvTranslate) -> some View {
        if !d.instruction.en.isEmpty { Text(d.instruction.en).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true) }
        if !d.instruction.t.isEmpty && d.instruction.t != d.instruction.en {
            Text(d.instruction.t).font(.subheadline).advDir(rtl).fixedSize(horizontal: false, vertical: true)
        }
        Text(d.prompt).font(.title3).advDir(rtl && d.from != "en").fixedSize(horizontal: false, vertical: true)
        field(0, "Your answer", long: true)
        bank
    }

    @ViewBuilder
    private func lookcover(_ d: LangAdvDictation) -> some View {
        if covered {
            Text("Now write it from memory.").font(.subheadline)
            field(0, "Write the sentence", long: true)
            bank
        } else {
            Text(d.t).font(.title3).advDir(rtl).fixedSize(horizontal: false, vertical: true)
            if !d.en.isEmpty { Text(d.en).font(.subheadline).opacity(0.85) }
            LangAdvButton(title: "Hide it and write") { covered = true }
        }
    }
}

// MARK: - 7. Writing desk

struct LangAdvWritingView: View {
    @ObservedObject var session: LangAdvSession
    var level: Int
    var unitID: String
    var writing: LangAdvWriting
    @State private var text = ""
    @State private var ticks: [Bool] = []
    @State private var mirror: LangAdvMirror?
    @State private var showModel = false
    @State private var copied = false
    @State private var confirmDelete = false
    @State private var loaded = false

    var body: some View {
        LangAdvScreen(title: "Write") {
            promptCard
            VStack(alignment: .leading, spacing: 8) {
                Text("Your draft").font(.headline)
                TextEditor(text: $text)
                    .frame(minHeight: 200)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.black)
                    .advDir(session.isHebrew)
                    .accessibilityLabel("Your draft")
                LangAdvLetterBank(code: session.code) { text += $0 }
                Text("Saved on this phone as you type.").font(.footnote).opacity(0.85)
                HStack(spacing: 10) {
                    LangAdvButton(title: "Check my draft") { mirror = LangAdvanced.mirror(text, writing: writing, code: session.code) }
                    LangAdvButton(title: copied ? "Copied" : "Copy my text") {
                        UIPasteboard.general.string = text
                        copied = true
                    }
                }
            }
            .advCard()
            if let mirror = mirror { mirrorCard(mirror) }
            checklistCard
            modelCard
            if session.adv.draft(writing.id) != nil {
                LangAdvButton(title: "Delete this draft") { confirmDelete = true }
            }
        }
        .onAppear(perform: load)
        .onChange(of: text) { _, _ in save() }
        .onChange(of: ticks) { _, _ in save() }
        .confirmationDialog("Delete this draft? This cannot be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete the draft", role: .destructive) {
                session.adv.deleteDraft(writing.id)
                text = ""
                ticks = Array(repeating: false, count: writing.checklist.count)
                mirror = nil
            }
            Button("Keep it", role: .cancel) {}
        }
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(writing.prompt.en).font(.headline).fixedSize(horizontal: false, vertical: true)
            if !writing.prompt.t.isEmpty && writing.prompt.t != writing.prompt.en {
                Text(writing.prompt.t).advDir(session.isHebrew).fixedSize(horizontal: false, vertical: true)
            }
            if LangScript.noSpaces(session.code) && writing.chars.count == 2 {
                Text("Length: \(writing.chars[0]) to \(writing.chars[1]) characters.").font(.subheadline)
            } else if writing.words.count == 2 {
                Text("Length: \(writing.words[0]) to \(writing.words[1]) words.").font(.subheadline)
            }
            if !writing.useful.isEmpty {
                Text("Useful phrases").font(.subheadline.bold())
                ForEach(writing.useful, id: \.self) { line in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(line.t).advDir(session.isHebrew)
                        if !line.en.isEmpty && line.en != line.t { Text(line.en).font(.footnote).opacity(0.85) }
                    }
                }
            }
            NavigationLink {
                LangAdvWordListView(session: session, title: "Unit words", refs: session.words(level, unit: unitID), level: level, practice: false)
            } label: {
                Text("Words in this unit").font(.headline).frame(minHeight: 44)
            }
        }
        .advCard()
    }

    private func mirrorCard(_ m: LangAdvMirror) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your draft, counted").font(.headline)
            let unitName = m.unit == "chars" ? "Characters" : "Words"
            Text(m.range.count == 2 ? "\(unitName): \(m.words). Wanted: \(m.range[0]) to \(m.range[1])." : "\(unitName): \(m.words).")
            if !m.used.isEmpty { Text("You used: " + m.used.joined(separator: ", ")).fixedSize(horizontal: false, vertical: true) }
            if !m.longest.isEmpty {
                Text("Your longest sentences:").font(.subheadline.bold())
                ForEach(m.longest, id: \.self) { s in Text("• " + s).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
            }
            if !m.repeated.isEmpty {
                Text("Words used four times or more: " + m.repeated.joined(separator: ", ")).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
        }
        .advCard()
    }

    private var checklistCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !writing.checklist.isEmpty {
                Text("Checklist").font(.headline)
                Text("Tick each line yourself when your draft does it.").font(.footnote).opacity(0.85)
                ForEach(Array(writing.checklist.enumerated()), id: \.offset) { i, line in
                    Toggle(isOn: Binding(
                        get: { i < ticks.count ? ticks[i] : false },
                        set: { value in
                            while ticks.count <= i { ticks.append(false) }
                            ticks[i] = value
                        })) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(line.en).fixedSize(horizontal: false, vertical: true)
                            if !line.t.isEmpty && line.t != line.en { Text(line.t).font(.footnote).advDir(session.isHebrew) }
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(.white.opacity(0.6))
                }
            }
        }
        .advCard()
    }

    @ViewBuilder
    private var modelCard: some View {
        if !writing.model.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button(showModel ? "Hide the model answer" : "Show a model answer") { showModel.toggle() }
                    .font(.headline)
                    .frame(minHeight: 44)
                if showModel {
                    Text("One way to write it. Yours can be different.").font(.subheadline.italic())
                    Text(writing.model.t).advDir(session.isHebrew).fixedSize(horizontal: false, vertical: true)
                    if !writing.model.en.isEmpty && writing.model.en != writing.model.t {
                        Text(writing.model.en).font(.subheadline).opacity(0.85).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .advCard()
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let draft = session.adv.draft(writing.id)
        text = draft?.text ?? ""
        var kept = draft?.ticks ?? []
        while kept.count < writing.checklist.count { kept.append(false) }
        ticks = kept
    }

    private func save() {
        guard loaded else { return }
        copied = false
        if text.isEmpty && !ticks.contains(true) && session.adv.draft(writing.id) == nil { return }
        session.adv.saveDraft(writing.id, unit: unitID, text: text, ticks: ticks, at: session.ctx.store.nowMs)
    }
}

// MARK: - Word lists

struct LangAdvWordListView: View {
    @ObservedObject var session: LangAdvSession
    var title: String
    var refs: [LangAdvWordRef]
    var level: Int
    /// True for Foundations: offers matching sets made from the list.
    var practice: Bool
    @State private var query = ""
    @State private var drills: [LangAdvDrill] = []
    @State private var practising = false
    @ObservedObject private var adv: LangAdvStore

    init(session: LangAdvSession, title: String, refs: [LangAdvWordRef], level: Int, practice: Bool) {
        self.session = session
        self.title = title
        self.refs = refs
        self.level = level
        self.practice = practice
        _adv = ObservedObject(wrappedValue: session.adv)
    }

    var body: some View {
        let q = LangAdvanced.fold(LangAdvanced.normalise(query, code: session.code), code: session.code)
        let shown = q.isEmpty ? refs : refs.filter { ref in
            LangAdvanced.fold(LangAdvanced.normalise(ref.word.t, code: session.code), code: session.code).contains(q)
                || LangAdvanced.fold(ref.word.en.lowercased()).contains(q)
        }
        LangAdvScreen(title: title) {
            if practice && refs.count >= 4 {
                LangAdvButton(title: "Practise these words", prominent: true) {
                    var rng = SystemRandomNumberGenerator()
                    drills = LangAdvanced.matchDrills(refs, sets: 10, rng: &rng)
                    practising = !drills.isEmpty
                }
            }
            if shown.isEmpty { Text(refs.isEmpty ? "No words here yet." : "Nothing found.").advCard() }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(shown, id: \.key) { ref in
                    row(ref)
                }
            }
        }
        .searchable(text: $query, prompt: "Search words")
        .navigationDestination(isPresented: $practising) {
            LangAdvDrillView(session: session, level: level, unitID: nil, title: "Practise", drills: drills, again: nil)
        }
    }

    private func row(_ ref: LangAdvWordRef) -> some View {
        let mine = adv.record.mine.contains(ref.key)
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.word.t).font(.headline).advDir(session.isHebrew)
                if !ref.word.tr.isEmpty { Text(ref.word.tr).font(.footnote).italic() }
                Text(ref.word.en).font(.subheadline)
                if !ref.word.say.isEmpty && !session.hasVoice { Text("Sounds like: \(ref.word.say)").font(.footnote) }
            }
            Spacer(minLength: 0)
            if session.hasVoice {
                Button { session.say(ref.word.t) } label: { Image(systemName: "speaker.wave.2.fill").frame(width: 44, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hear \(ref.word.t)")
            }
            Button {
                if mine { adv.removeMine(ref.key) } else {
                    adv.addMine(ref.key)
                    session.ctx.store.record(session.code, ref.key, skill: .r, result: .seen)
                }
            } label: {
                Image(systemName: mine ? "star.fill" : "star").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mine ? "Remove from my words" : "Add to my words")
        }
        .foregroundStyle(.white)
        .advCard()
    }
}

struct LangAdvMyWordsView: View {
    @ObservedObject var session: LangAdvSession
    @ObservedObject private var adv: LangAdvStore

    init(session: LangAdvSession) {
        self.session = session
        _adv = ObservedObject(wrappedValue: session.adv)
    }

    var body: some View {
        let index = session.index
        let refs: [LangAdvWordRef] = adv.record.mine.compactMap { key in
            let id = key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key
            return index.byID[id]
        }
        LangAdvWordListView(session: session, title: "My words", refs: refs, level: refs.first?.level ?? 3, practice: refs.count >= 4)
    }
}

// MARK: - The older-learner card and its level check

/// "I am 11 or older": plain text with no picture and no speaker, so a child who cannot read has nothing
/// to tap. Hidden when a grown-up has turned it off. Opens the older-learner card.
struct LangAdvOlderLine: View {
    var code: String
    var languageName: String
    @ObservedObject var store: LangProgressStore
    @State private var open = false
    @Environment(\.palette) private var palette

    init(code: String, languageName: String, store: LangProgressStore = .shared) {
        self.code = code
        self.languageName = languageName
        _store = ObservedObject(wrappedValue: store)
    }

    var body: some View {
        if !store.olderLineHidden {
            Button("I am 11 or older") { open = true }
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(minHeight: 44)
                .sheet(isPresented: $open) {
                    NavigationStack {
                        LangAdvOlderCard(store: store, code: code, languageName: languageName,
                                         framework: LangAdvanced.bundledFramework, onDone: { open = false })
                    }
                    .environment(\.palette, palette)
                }
        }
    }
}

struct LangAdvOlderCard: View {
    @ObservedObject var store: LangProgressStore
    var code: String
    var languageName: String
    var framework: LangAdvFramework?
    /// Called when the card is finished; nil inside a navigation stack (it then goes back).
    var onDone: (() -> Void)?
    @State private var step = 0
    @State private var band = ""
    @State private var start = 3
    @State private var fastForm = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LangAdvScreen(title: "Older learners") {
            switch step {
            case 0: bandStep
            case 1: levelStep
            default:
                LangAdvPlacementView(code: code, levels: LangAdvanced.studyLevels(band: band, code: code, framework: framework),
                                     start: start, store: store) { level in
                    if let level = level, level >= 3 {
                        store.setAdvChoice(code, LangAdvChoice(level: level, said: start, placed: true))
                    } else if level != nil {
                        // "Levels 1 and 2": the children's games in their fast form.
                        fastForm = true
                    }
                    finish()
                }
            }
        }
        .onAppear { if band.isEmpty { band = store.isOlderLearner ? store.learnerBand : "" } }
    }

    private var bandStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How old are you, or where do you study?").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ForEach(LangAdvanced.olderBands, id: \.self) { id in
                LangAdvButton(title: LangAdvanced.bandName(id, framework: framework), prominent: true) {
                    band = id
                    store.setLearnerBand(id, by: "card")
                    step = 1
                }
            }
            LangAdvButton(title: "Go back") { finish() }
        }
        .advCard()
    }

    private var levelStep: some View {
        let levels = LangAdvanced.studyLevels(band: band, code: code, framework: framework).sorted()
        return VStack(alignment: .leading, spacing: 10) {
            Text("How much \(languageName) do you know?").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            LangAdvButton(title: LangAdvanced.canLine(0), prominent: true) {
                // Older beginners: the children's games in their fast form.
                fastForm = true
                finish()
            }
            ForEach(levels, id: \.self) { level in
                LangAdvButton(title: LangAdvanced.canLine(level), prominent: true) {
                    start = level
                    store.setAdvChoice(code, LangAdvChoice(level: level, said: level, placed: false))
                    // The children's level card is passed when the card closes (see finish), so that this
                    // sheet is not closed under the learner by the card above it changing.
                    if store.learnerLevel(code) == nil { fastForm = true }
                    step = 2
                }
            }
            if levels.isEmpty {
                Text("There are no study levels for \(languageName) yet.").font(.subheadline)
            }
            LangAdvButton(title: "Go back") { step = 0 }
        }
        .advCard()
    }

    private func finish() {
        if fastForm {
            // Older learners get the "lots" plan of levels 1 and 2 (reading and building from the start).
            store.setLearnerLevel(.aLot, for: code, said: .aLot, raise: true)
        }
        if let onDone = onDone { onDone() } else { dismiss() }
    }
}

/// The level check (spec 2.2): short items from each level's `placement`, moving up after two right and
/// down after two misses. It ends with one line and two choices; no score, no count, no letter.
struct LangAdvPlacementView: View {
    var code: String
    var levels: [Int]
    var start: Int
    @ObservedObject var store: LangProgressStore
    /// The level to keep, or nil when the learner skipped or chose another way.
    var finished: (Int?) -> Void
    @State private var state: LangAdvPlacementState?
    @State private var pools: [Int: [LangAdvDrill]] = [:]
    @State private var used: [Int: Int] = [:]
    @State private var current: LangAdvDrill?
    @State private var texts: [String] = [""]
    @State private var order: [Int] = []
    @State private var pairs: [Int] = []
    @State private var covered = false
    @State private var focus = 0
    @State private var started = false
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = state, s.done {
                resultView(LangAdvanced.placementResult(s))
            } else if !started {
                VStack(alignment: .leading, spacing: 10) {
                    Text("A short level check").font(.title3.bold())
                    Text("A few quick questions to find a good place to start. You can skip it.").fixedSize(horizontal: false, vertical: true)
                    LangAdvButton(title: "Start the check", prominent: true) { begin() }
                    LangAdvButton(title: "Skip it") { finished(nil) }
                }
                .advCard()
            } else if let drill = current {
                LangAdvDrillItem(code: code, say: { _, _ in }, drill: drill, texts: $texts, order: $order, pairs: $pairs, rights: [],
                                 covered: $covered, focus: $focus, locked: false)
                    .id(drill.id)
                HStack(spacing: 10) {
                    LangAdvButton(title: "Next", prominent: true) { answer(drill, dontKnow: false) }
                    LangAdvButton(title: "I don't know") { answer(drill, dontKnow: true) }
                }
            } else {
                Text("The level check is not ready yet.").advCard()
                LangAdvButton(title: "Start at Level \(start)", prominent: true) { finished(start) }
            }
        }
    }

    private func resultView(_ level: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LangAdvanced.placementLine(level)).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            LangAdvButton(title: "Start here", prominent: true) { finished(level) }
            if choosing {
                ForEach(levels.sorted(), id: \.self) { other in
                    LangAdvButton(title: "Level \(other): \(LangAdvanced.canLine(other))") { finished(other) }
                }
            } else {
                LangAdvButton(title: "Choose another level") { choosing = true }
            }
        }
        .advCard()
    }

    private func begin() {
        var made: [Int: [LangAdvDrill]] = [:]
        for level in levels {
            guard let file = LangAdvanced.loadLevel(code: code, level: level) else { continue }
            let usable = file.placement.filter { drill in
                switch drill {
                case .cloze(let d): return !d.answers.isEmpty
                case .reorder(let d): return d.tokens.count >= 2 && !d.accept.isEmpty
                default: return false
                }
            }
            if !usable.isEmpty { made[level] = usable.shuffled() }
        }
        pools = made
        started = true
        let ready = Array(made.keys)
        guard !ready.isEmpty else { return }
        state = LangAdvPlacementState(levels: ready, start: start)
        pickNext()
    }

    private func pickNext() {
        guard let s = state, let pool = pools[s.level], !pool.isEmpty else {
            current = nil
            return
        }
        let n = used[s.level] ?? 0
        current = pool[n % pool.count]
        used[s.level] = n + 1
        texts = [""]
        order = []
        covered = false
        focus = 0
        if case .cloze(let d) = current!, d.options.isEmpty || d.answers.count != 1 {
            texts = Array(repeating: "", count: max(1, d.answers.count))
        }
    }

    private func answer(_ drill: LangAdvDrill, dontKnow: Bool) {
        guard let s = state else { return }
        var right = false
        if !dontKnow {
            let given: LangAdvAnswer
            switch drill {
            case .reorder: given = .order(order)
            case .cloze(let d) where !d.options.isEmpty && d.answers.count == 1: given = .index(order.first ?? -1)
            default: given = texts.count == 1 ? .text(texts[0]) : .texts(texts)
            }
            right = LangAdvanced.checkAnswer(drill, given: given, code: code).result != .wrong
        }
        state = LangAdvanced.stepPlacement(s, right: right)
        if state?.done == false { pickNext() }
    }
}

// MARK: - The grown-up card

/// For the grown-up area: the age group for this device, and the switch for the "I am 11 or older" line.
struct LangAdvGrownUpCard: View {
    @ObservedObject var store: LangProgressStore
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Older learners").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text(store.isOlderLearner
                 ? "Age group on this device: \(LangAdvanced.bandName(store.learnerBand, framework: LangAdvanced.bundledFramework)). Study levels 3 and up are shown."
                 : "No older age group is set, so only the children's levels are shown.")
                .fixedSize(horizontal: false, vertical: true)
            Picker("Age group", selection: Binding(
                get: { store.learnerBand },
                set: { value in
                    if value == "u11" { store.clearLearnerBand() } else { store.setLearnerBand(value, by: "grownup") }
                })) {
                ForEach(LangAdvanced.bandIDs, id: \.self) { id in
                    Text(LangAdvanced.bandName(id, framework: LangAdvanced.bundledFramework)).tag(id)
                }
            }
            .pickerStyle(.menu)
            .tint(.white)
            Toggle("Show “I am 11 or older” on the level card", isOn: Binding(
                get: { !store.olderLineHidden },
                set: { store.setOlderLineHidden(!$0) }))
                .tint(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
