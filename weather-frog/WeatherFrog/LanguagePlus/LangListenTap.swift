import SwiftUI

// Language Animals "plus", feature 2: Listen and Tap (free practice by group).
//
// The child picks a group (weather, clothes, colours ...) or "animals", hears a word and taps its picture.
// As a word grows the game changes: three pictures instead of two, then "see the picture, find the speaker
// that says it", then written words for readers. Nothing is timed or counted against the child: the shared
// round runner gives the kind feedback and saves each answer as it is given.
//
// How a word is asked, by its box (see `LangListenTap.mode`):
//   box 0-1   hear -> picture, 2 choices        box 3     picture -> speaker tiles, 3 choices
//   box 2     hear -> picture, 3 choices        box 4-5   hear -> written words, 4 choices
// A word with no picture is only ever asked with written words, and only once it is a sprout (box 2 or
// more): reading comes after listening. Where the device has no voice for the language (Belize Kriol),
// every round is picture -> written words with the sound guide under each word, and words with no picture
// are left out. Nothing is ever read with another language's voice.

/// How one word is asked: what the child is given, what the choices are, and how many of them.
struct LangListenTapMode: Equatable {
    var prompt: LangPromptKind
    var answers: LangAnswerKind
    var count: Int
}

/// One group on the chooser: a word group from the language file, or the animals.
struct LangListenTapGroup: Identifiable, Equatable {
    var id: String
    /// The group's name in the language; empty for the animals.
    var t: String
    var tr: String
    var say: String
    var en: String
    /// Every item of the group, in the file's order.
    var keys: [String]
    /// The items that can be asked right now.
    var askable: [String]
    /// The item whose picture stands for the group.
    var icon: String
}

/// One Listen and Tap round: a shared choice round, with "Where is ...?" said first when the language's
/// plus file has that line.
struct LangListenTapRound: LangRound {
    let inner: LangChoiceRound
    let mode: LangListenTapMode
    /// "Where is the sun?" in the language, or nil.
    let lead: String?

    var key: String { inner.key }
    var skill: LangSkill { inner.skill }

    func body(api: LangRoundAPI) -> AnyView {
        guard let lead = lead, inner.prompt == .hear else { return inner.body(api: api) }
        return AnyView(
            inner.body(api: api)
                .onAppear {
                    // The shared round says the bare word as it appears; a moment later the whole question
                    // takes its place. Hear-again and the words after a miss stay the bare word.
                    DispatchQueue.main.async {
                        if api.result == nil { api.say(lead) }
                    }
                }
        )
    }
}

enum LangListenTap {
    /// The id of the extra group that holds the animals.
    static let animalsGroup = "animals"
    /// Rounds in one sitting, at most.
    static let size = 8
    /// New words in one sitting, at most.
    static let maxNew = 2
    static let title = "Listen and tap"

    // MARK: Rules

    /// The way to ask a word in this box, or nil when it cannot be asked here yet.
    static func mode(box: Int, hasPicture: Bool = true, hasVoice: Bool = true) -> LangListenTapMode? {
        let b = min(5, max(0, box))
        let byBox = LangProgressStore.choiceCount(box: b)
        if !hasVoice {
            return hasPicture ? LangListenTapMode(prompt: .picture, answers: .text, count: byBox) : nil
        }
        if !hasPicture {
            return b >= 2 ? LangListenTapMode(prompt: .hear, answers: .text, count: byBox) : nil
        }
        if b <= 1 { return LangListenTapMode(prompt: .hear, answers: .picture, count: 2) }
        if b == 2 { return LangListenTapMode(prompt: .hear, answers: .picture, count: 3) }
        if b == 3 { return LangListenTapMode(prompt: .picture, answers: .sound, count: 3) }
        return LangListenTapMode(prompt: .hear, answers: .text, count: 4)
    }

    /// The way to ask this item as it stands now, or nil.
    static func plan(_ ctx: LangPlusContext, _ key: String) -> LangListenTapMode? {
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        return mode(box: ctx.store.item(ctx.code, key).b, hasPicture: entry.hasPicture, hasVoice: ctx.hasVoice)
    }

    /// "Where is {word}?" from the plus file with the word put in, or nil when the file has no such line.
    static func lead(_ ctx: LangPlusContext, _ key: String) -> String? {
        // "Can you find {word}?" only before the name of a thing; an action or a greeting is said on its own.
        guard LangPicker.isNaming(ctx, key), let line = ctx.plus?.prompt("whereIs"), line.t.contains("{word}"),
              !line.t.replacingOccurrences(of: "{word}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let filled = LangPicker.fill(t: line.t, en: line.en, slots: ["word": key], lookup: { ctx.get($0) }),
              !filled.t.isEmpty else { return nil }
        return filled.t
    }

    /// A round about one item, or nil when it cannot be asked here (no picture yet, or nothing else to
    /// choose from).
    static func listenRound(_ ctx: LangPlusContext, _ key: String) -> LangListenTapRound? {
        guard let wanted = plan(ctx, key),
              let inner = LangRounds.choice(ctx, key, prompt: wanted.prompt, answers: wanted.answers,
                                            mode: .meaning, choices: wanted.count) else { return nil }
        return LangListenTapRound(inner: inner, mode: wanted, lead: inner.prompt == .hear ? lead(ctx, key) : nil)
    }

    /// The same round as the registry and the other features see it.
    static func round(_ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        listenRound(ctx, key)
    }

    // MARK: Groups and sittings

    /// The word groups that have words, in the file's order, then the animals.
    static func groups(_ ctx: LangPlusContext) -> [LangListenTapGroup] {
        var result: [LangListenTapGroup] = []
        var used = Set<String>()
        for group in ctx.content.groups where !group.id.isEmpty && group.id != animalsGroup && !used.contains(group.id) {
            used.insert(group.id)
            let keys = ctx.keys("w", group: group.id)
            guard !keys.isEmpty else { continue }
            let icon = keys.first { ctx.get($0)?.hasPicture ?? false } ?? keys[0]
            result.append(LangListenTapGroup(id: group.id, t: group.t, tr: group.tr, say: group.say, en: group.en,
                                             keys: keys, askable: [], icon: icon))
        }
        let animals = ctx.keys("a")
        if !animals.isEmpty {
            let today = ctx.animalsToday.map { LangPlusContext.animalKey($0) }.first { animals.contains($0) }
            result.append(LangListenTapGroup(id: animalsGroup, t: "", tr: "", say: "", en: "Animals",
                                             keys: animals, askable: [], icon: today ?? animals[0]))
        }
        for index in result.indices {
            result[index].askable = result[index].keys.filter { plan(ctx, $0) != nil }
        }
        return result
    }

    /// A group gets a tile when one of its items can be asked now and there is another item to choose it from.
    static func playable(_ group: LangListenTapGroup) -> Bool {
        !group.askable.isEmpty && group.keys.count > 1
    }

    /// The items for one sitting: ready ones first, at most two new ones, at most eight in all.
    static func sessionKeys(_ ctx: LangPlusContext, group id: String) -> [String] {
        guard let group = groups(ctx).first(where: { $0.id == id }), !group.askable.isEmpty else { return [] }
        return LangPicker.pickSession(ctx, pool: group.askable, size: size, maxNew: maxNew)
    }

    /// The rounds for one sitting.
    static func listenRounds(_ ctx: LangPlusContext, group id: String) -> [LangListenTapRound] {
        sessionKeys(ctx, group: id).compactMap { listenRound(ctx, $0) }
    }

    static func rounds(_ ctx: LangPlusContext, group id: String) -> [any LangRound] {
        listenRounds(ctx, group: id).map { $0 as any LangRound }
    }

    /// How many of a group's items are new, seeds, sprouts, buds and flowers: the store's own summary.
    static func levelCounts(_ ctx: LangPlusContext, keys: [String]) -> [Int] {
        ctx.store.summary(ctx.code, keys: keys).levels
    }

    /// "2 new, 1 seed, 1 sprout": the same counts in words, for VoiceOver.
    static func levelWords(_ levels: [Int]) -> String {
        var parts: [String] = []
        for (level, count) in levels.enumerated() where count > 0 {
            parts.append("\(count) \(LangProgressStore.levelName(level))")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: The feature

    static let feature = LangFeature(
        id: "listentap",
        title: LangListenTap.title,
        icon: "wx:rainbow",
        order: 2,
        available: { ctx in LangListenTap.groups(ctx).contains { LangListenTap.playable($0) } },
        makeView: { ctx in AnyView(LangListenTapView(ctx: ctx)) },
        makeRound: { ctx, key in LangListenTap.round(ctx, key) }
    )
}

// MARK: - The screen

struct LangListenTapView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var sitting: Sitting?
    /// The group that had nothing to ask when it was tapped.
    @State private var resting: String?

    struct Sitting: Identifiable {
        let id = UUID()
        let group: String
        let rounds: [any LangRound]
    }

    init(ctx: LangPlusContext) {
        self.ctx = ctx
    }

    var body: some View {
        if let sitting = sitting {
            LangRoundRunner(ctx: ctx, rounds: sitting.rounds, title: LangListenTap.title,
                            again: {
                                // A fresh pick: what was missed comes first, with up to two more new words.
                                let fresh = LangListenTap.rounds(ctx, group: sitting.group)
                                return fresh.isEmpty ? sitting.rounds : fresh
                            },
                            onDone: { self.sitting = nil })
                .id(sitting.id)
        } else {
            chooser
        }
    }

    private var chooser: some View {
        let groups = LangListenTap.groups(ctx).filter { LangListenTap.playable($0) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(LangListenTap.title)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(groups.isEmpty ? "There are no words to listen to here yet." : "Pick a group. Listen, then tap.")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if resting != nil { restingCard }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(groups) { group in
                        tile(group)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(palette.sheet.ignoresSafeArea())
    }

    /// Nothing met in this group and no new words left today: kind words, and the other groups stay open.
    private var restingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("You have met today's new words. These ones are waiting for another day.")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                resting = nil
            } label: {
                Text("Pick another group")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(Color.white, in: Capsule())
                    .foregroundStyle(palette.card)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func tile(_ group: LangListenTapGroup) -> some View {
        let levels = LangListenTap.levelCounts(ctx, keys: group.keys)
        let counts = LangListenTap.levelWords(levels)
        let name = group.t.isEmpty ? Text(group.en) : Text(LanguagePack.attributed(group.t, code: ctx.code))
        return VStack(spacing: 8) {
            Button {
                start(group)
            } label: {
                VStack(spacing: 6) {
                    ctx.picture(group.icon, size: 72)
                        .accessibilityHidden(true)
                    if group.t.isEmpty {
                        Text(group.en)
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        LanguageTargetText(text: group.t, pack: ctx.content, font: .title3.bold(), centered: true)
                        LanguageRomanised(text: group.tr, centered: true)
                        if !ctx.hasVoice { LanguageSayGuide(say: group.say, centered: true) }
                        if ctx.store.settings.peekAlways, ctx.code != "en", !group.en.isEmpty {
                            Text(group.en)
                                .font(.subheadline)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    plants(levels)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 150)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(counts.isEmpty ? name : name + Text(". \(counts)"))
            if ctx.hasVoice && !group.t.isEmpty {
                LanguageSpeakerButton(languageName: ctx.languageName) {
                    ctx.say(group.t)
                }
            }
        }
    }

    /// The group's plants: one small drawing for each level that has words, with how many. The levels
    /// differ in shape, not only in colour. They always run from left to right.
    private func plants(_ levels: [Int]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(levels.enumerated()), id: \.offset) { level, count in
                if count > 0 {
                    HStack(spacing: 2) {
                        LangPlant(level: level, size: 24)
                        Text("\(count)")
                            .font(.footnote.bold())
                    }
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func start(_ group: LangListenTapGroup) {
        ctx.stopSaying()
        let rounds = LangListenTap.rounds(ctx, group: group.id)
        if rounds.isEmpty {
            resting = group.id
        } else {
            resting = nil
            sitting = Sitting(group: group.id, rounds: rounds)
        }
    }
}
