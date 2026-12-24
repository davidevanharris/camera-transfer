import SwiftUI

// Language Animals "plus", feature 11: Chat with an Animal (question, pause, answer).
//
// A short pretend chat with today's animal. Each turn goes: the animal says something (spoken, and in a
// speech bubble), then there is a quiet gap for the child to answer out loud, then the animal says the
// answer so the child can hear how it goes. The chat is: hello; one friendly question ("How are you?" or
// "What is your name?"); two "What is it?" turns about a picture; goodbye.
//
// Two ways to answer:
//   bubbles   two answer bubbles (picture and word); the child taps one. Used for words that are not yet a
//             bud (level below 3). Saved through the store's `record`, skill "l" (listening).
//   say       the gap: three dots fill slowly over four seconds. It is not a countdown: there is no number,
//             "More time" adds four seconds, and nothing happens to the child when it ends; the animal
//             simply answers. Where the device listens for words on its own ("asr") it listens during the
//             gap and the stars go to `recordSpeak`. Everywhere else the chat asks "Did you say it?"
//             afterwards ("Yes" or "I'll say it now"); both are saved as "seen".
// The microphone is only ever reached through the context's speaking helper, which stays off until a
// grown-up turns it on. What the device thought it heard is never shown. The child's name is never asked
// for, typed, recorded or kept: in the name turn the animal gives its own name as the pattern, and the
// microphone is not used for that turn at all. Without the plus file the chat is only hello and goodbye,
// and "What is it?" becomes a picture and a wait.

/// The kinds of turn in a chat.
enum LangChatKind: String, Equatable {
    case greet, how, name, what, isit, show, bye
}

/// How the child answers a turn.
enum LangChatMode: String, Equatable {
    /// Tap one of two answer bubbles.
    case bubbles
    /// The quiet gap: say it out loud.
    case say
}

/// Something said in the chat, in the language, with its English, Latin-letter spelling and sound guide.
struct LangChatLine: Equatable {
    var t: String
    var en: String = ""
    var tr: String = ""
    var say: String = ""
}

/// One of the two answer bubbles.
struct LangChatBubble: Equatable, Identifiable {
    /// The item's key, or "yes" / "no".
    var id: String
    var line: LangChatLine
    /// A key or icon spec for its picture; empty for none.
    var picture: String = ""
}

/// One turn of the chat.
struct LangChatTurn: Equatable {
    var kind: LangChatKind
    /// The item this turn is about (its progress is saved); nil for the friendly question.
    var key: String?
    /// The item that gets the stars when the device listens; nil for yes/no answers and sentences.
    var speakKey: String?
    /// What the animal says; nil for "show" (a picture and a wait).
    var ask: LangChatLine?
    /// The key whose picture the animal holds up; nil for none.
    var picture: String?
    /// What the animal says after the gap: the answer to copy.
    var answer: LangChatLine
    /// A key said after the answer ("No." and then the word itself); nil for none.
    var then: String?
    var mode: LangChatMode = .say
    var bubbles: [LangChatBubble] = []
    /// The id of the bubble to tap.
    var right: String = ""
    /// False when the microphone must not be used for this turn (the name turn).
    var listen: Bool = true
    /// An extra line for the child in the gap; empty for none.
    var tip: String = ""
}

enum LangChat {
    /// The quiet gap, in seconds. "More time" adds this much again.
    static let gap: TimeInterval = 4
    static let title = "Chat with an animal"
    static let icon = "pic:hi"
    static let saidQuestion = "Did you say it?"
    static let understood = "The animal understood you!"
    static let heardYou = "I heard you!"
    static let nameTip = "The animal tells you its name. Then you can say yours the same way!"

    static let feature = LangFeature(
        id: "chat",
        title: LangChat.title,
        icon: LangChat.icon,
        order: 11,
        // A chat needs hello words; everything else is optional.
        available: { ctx in !LangChat.helloKeys(ctx).isEmpty },
        makeView: { ctx in AnyView(LangChatView(ctx: ctx)) })

    /// The hello words that have something to say, as keys, in file order.
    static func helloKeys(_ ctx: LangPlusContext) -> [String] {
        ctx.keys("w", group: "hello").filter { key in
            guard let entry = ctx.get(key) else { return false }
            return !entry.t.isEmpty
        }
    }

    /// The animal the child chats with: today's first animal, else the first one in the language file.
    static func animal(_ ctx: LangPlusContext) -> String? {
        if let today = ctx.animalsToday.first(where: { ctx.get(LangPlusContext.animalKey($0)) != nil }) { return today }
        guard let first = ctx.keys("a").first else { return nil }
        return LangPlusContext.itemID(of: first)
    }

    static func line(_ ctx: LangPlusContext, key: String) -> LangChatLine? {
        guard let entry = ctx.get(key), !entry.t.isEmpty else { return nil }
        return LangChatLine(t: entry.t, en: entry.en, tr: entry.tr, say: entry.say)
    }

    /// A plain line of the plus file's prompts, or nil when the language has none.
    static func prompt(_ ctx: LangPlusContext, _ name: String) -> LangChatLine? {
        guard let found = ctx.plus?.prompt(name), !found.t.isEmpty else { return nil }
        return LangChatLine(t: found.t, en: found.en, tr: found.tr, say: found.say)
    }

    /// A prompt with a gap in it ("Is it {word}?"), or nil when it is missing or has no such gap.
    private static func pattern(_ ctx: LangPlusContext, _ name: String, gap: String) -> LangPlusLine? {
        guard let found = ctx.plus?.prompt(name), found.t.contains("{\(gap)}") else { return nil }
        return found
    }

    /// English without a leading "the", "a" or "an", with a capital letter: "the golden frog" gives "Golden frog".
    static func englishName(_ text: String) -> String {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for article in ["the ", "an ", "a "] where name.lowercased().hasPrefix(article) && name.count > article.count {
            name = String(name.dropFirst(article.count))
            break
        }
        return LangPicker.capitalised(name)
    }

    /// The animal's answer to "What is your name?": the pattern filled with the animal's own kind word
    /// ("Me llamo Rana."). The child's name is never part of it.
    static func nameLine(_ ctx: LangPlusContext, animal id: String) -> LangChatLine? {
        guard let pattern = pattern(ctx, "myNameIs", gap: "name"), let animal = ctx.content.animals[id] else { return nil }
        let kind = animal.kind.isEmpty ? animal.t : animal.kind
        let name = LangPicker.capitalised(kind.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !name.isEmpty,
              let filled = LangPicker.fill(t: pattern.t, en: "", slots: ["name": name], lookup: { _ in nil }) else { return nil }
        let english = pattern.en.replacingOccurrences(of: "{name}", with: englishName(animal.en.isEmpty ? name : animal.en))
        let latin = pattern.tr.isEmpty ? "" : pattern.tr.replacingOccurrences(of: "{name}", with: name)
        return LangChatLine(t: filled.t, en: english.contains("{") ? "" : english, tr: latin)
    }

    /// "Is it {word}?" about an item.
    static func isItLine(_ ctx: LangPlusContext, about key: String) -> LangChatLine? {
        guard let pattern = pattern(ctx, "isIt", gap: "word"), let entry = ctx.get(key),
              let filled = LangPicker.fill(t: pattern.t, en: pattern.en, slots: ["word": key], lookup: { ctx.get($0) }) else { return nil }
        let latin = pattern.tr.isEmpty ? "" : pattern.tr.replacingOccurrences(of: "{word}", with: entry.tr.isEmpty ? entry.t : entry.tr)
        return LangChatLine(t: filled.t, en: filled.en, tr: latin)
    }

    /// Up to `count` keys for the "What is it?" turns: words and animals with a picture that are a sprout or
    /// more (box 2 and up), those ready for review first (longest waiting first), then the best known. When
    /// there are not enough, items the child has met at least once fill the places. An item never met is not asked.
    static func whatKeys(_ ctx: LangPlusContext, count: Int = 2) -> [String] {
        guard count > 0 else { return [] }
        let pool = (ctx.keys("w") + ctx.keys("a")).filter { key in
            guard let entry = ctx.get(key) else { return false }
            // Only names of things: "What is it?" and "Is it walks?" read badly with an action or a greeting.
            return !entry.t.isEmpty && entry.hasPicture && entry.group != "hello" && LangPicker.isNaming(ctx, key)
        }
        var boxes: [String: Int] = [:]
        for key in pool { boxes[key] = ctx.store.item(ctx.code, key).b }
        let known = pool.filter { (boxes[$0] ?? 0) >= 2 }
        let ready = ctx.store.due(ctx.code, keys: known)
        var rest: [(key: String, box: Int, order: Int)] = []
        for (order, key) in known.enumerated() where !ready.contains(key) {
            rest.append((key, boxes[key] ?? 0, order))
        }
        rest.sort { a, b in
            if a.box != b.box { return a.box > b.box }
            return a.order < b.order
        }
        let met = pool.filter { (boxes[$0] ?? 0) == 1 }
        return Array((ready + rest.map { $0.key } + met).prefix(count))
    }

    /// The turns of one chat, in order. Empty when the language has no hello words.
    /// - Parameters:
    ///   - chance: a number from 0 up to 1 for each choice left to chance (tests pass their own).
    ///   - other: another item to offer beside one in the answer bubbles; nil means the picker's choice.
    static func script(_ ctx: LangPlusContext,
                       chance: () -> Double = { Double.random(in: 0..<1) },
                       other: ((String) -> String?)? = nil) -> [LangChatTurn] {
        let hello = helloKeys(ctx)
        guard !hello.isEmpty else { return [] }
        let hiKey = LangPlusContext.wordKey("hi")
        let byeKey = LangPlusContext.wordKey("bye")
        let seeYouKey = LangPlusContext.wordKey("seeyou")
        let hi = hello.contains(hiKey) ? hiKey : hello[0]
        var bye: String?
        if hello.contains(byeKey) {
            bye = byeKey
        } else if hello.contains(seeYouKey) {
            bye = seeYouKey
        } else {
            bye = hello.last(where: { $0 != hi })
        }

        func otherChoice(_ key: String) -> String? {
            if let other = other { return other(key) }
            return LangPicker.distractors(ctx, key, n: 1, mode: .meaning, requirePicture: true).first
        }
        func two(_ a: LangChatBubble, _ b: LangChatBubble) -> [LangChatBubble] {
            chance() < 0.5 ? [b, a] : [a, b]
        }
        func wordBubble(_ key: String) -> LangChatBubble? {
            guard let line = line(ctx, key: key) else { return nil }
            return LangChatBubble(id: key, line: line, picture: (ctx.get(key)?.hasPicture ?? false) ? key : "")
        }
        func pair(_ key: String, _ otherKey: String?) -> [LangChatBubble] {
            guard let otherKey = otherKey, let mine = wordBubble(key), let theirs = wordBubble(otherKey) else { return [] }
            return two(mine, theirs)
        }
        func withMode(_ turn: LangChatTurn) -> LangChatTurn {
            var made = turn
            if let key = turn.key, turn.bubbles.count == 2, ctx.store.level(ctx.code, key) < 3 {
                made.mode = .bubbles
            } else {
                made.mode = .say
            }
            return made
        }
        func wordTurn(_ kind: LangChatKind, _ key: String, _ otherKey: String?) -> LangChatTurn? {
            guard let said = line(ctx, key: key) else { return nil }
            return withMode(LangChatTurn(kind: kind, key: key, speakKey: key, ask: said, picture: nil, answer: said,
                                         bubbles: pair(key, otherKey), right: key))
        }

        var turns: [LangChatTurn] = []
        if let greet = wordTurn(.greet, hi, bye) { turns.append(greet) }

        // One friendly question, when the plus file has the lines for it.
        let howAreYou = prompt(ctx, "howAreYou")
        let imFine = prompt(ctx, "imFine")
        let whatsYourName = prompt(ctx, "whatsYourName")
        let who = animal(ctx)
        var social: [LangChatTurn] = []
        if let ask = howAreYou, let answer = imFine {
            social.append(LangChatTurn(kind: .how, key: nil, speakKey: nil, ask: ask, picture: nil, answer: answer))
        }
        if let ask = whatsYourName, let id = who, let answer = nameLine(ctx, animal: id) {
            social.append(LangChatTurn(kind: .name, key: nil, speakKey: nil, ask: ask, picture: nil, answer: answer,
                                       listen: false, tip: LangChat.nameTip))
        }
        if !social.isEmpty {
            let index = min(social.count - 1, max(0, Int(chance() * Double(social.count))))
            turns.append(social[index])
        }

        // Two "What is it?" turns. The second may be "Is it …?" with a yes or no answer.
        let whatIsIt = prompt(ctx, "whatIsIt")
        let yes = prompt(ctx, "yes")
        let no = prompt(ctx, "no")
        for (index, key) in whatKeys(ctx, count: 2).enumerated() {
            guard let word = line(ctx, key: key) else { continue }
            let otherKey = otherChoice(key)
            guard let ask = whatIsIt else {
                turns.append(withMode(LangChatTurn(kind: .show, key: key, speakKey: key, ask: nil, picture: key, answer: word,
                                                   bubbles: pair(key, otherKey), right: key)))
                continue
            }
            if index == 1, let yes = yes, let no = no {
                let truth = otherKey == nil || chance() < 0.5
                if let asked = isItLine(ctx, about: truth ? key : (otherKey ?? key)) {
                    func picture(_ id: String) -> String {
                        let wordKey = LangPlusContext.wordKey(id)
                        return (ctx.get(wordKey)?.hasPicture ?? false) ? wordKey : ""
                    }
                    turns.append(withMode(LangChatTurn(
                        kind: .isit, key: key, speakKey: nil, ask: asked, picture: key, answer: truth ? yes : no,
                        then: truth ? nil : key,
                        bubbles: [LangChatBubble(id: "yes", line: yes, picture: picture("yes")),
                                  LangChatBubble(id: "no", line: no, picture: picture("no"))],
                        right: truth ? "yes" : "no")))
                    continue
                }
            }
            turns.append(withMode(LangChatTurn(kind: .what, key: key, speakKey: key, ask: ask, picture: key, answer: word,
                                               bubbles: pair(key, otherKey), right: key)))
        }

        if let bye = bye, let last = wordTurn(.bye, bye, hi) { turns.append(last) }
        return turns
    }
}

// MARK: - The chat as it is played

/// A bubble that is on screen.
struct LangChatShown: Equatable, Identifiable {
    enum Side: String, Equatable {
        /// The animal speaking.
        case animal
        /// The answer to copy.
        case model
    }

    var id: Int
    var side: Side
    var line: LangChatLine?
    /// A key or icon spec; empty for none.
    var picture: String = ""
    /// The turn it belongs to.
    var turn: Int
}

/// Where the chat is, and what gets saved. It has no screen of its own, so the tests drive it directly:
/// `asked()` when the animal has finished speaking, `gapEnded()` when the quiet gap is over, `answered()`
/// when the animal has finished giving the answer.
final class LangChatModel: ObservableObject {
    enum Phase: Equatable {
        /// The animal is speaking.
        case asking
        /// Two answer bubbles are waiting for a tap.
        case bubbles
        /// The quiet gap.
        case waiting
        /// The animal is giving the answer.
        case answering
        /// "Did you say it?"
        case check
        /// "I'll say it now" was chosen: the answer is said again and the child says it.
        case sayNow
        /// The turn is over; "Next" goes on.
        case done
        /// The chat is over.
        case ended
    }

    let ctx: LangPlusContext
    let turns: [LangChatTurn]
    /// One gap's length; "More time" adds it again.
    let gap: TimeInterval

    @Published private(set) var index = 0
    @Published private(set) var phase: Phase = .asking
    @Published private(set) var shown: [LangChatShown] = []
    /// How long this turn's gap is in all, and when it started. No number from these is ever put on screen.
    @Published private(set) var gapLength: TimeInterval = 0
    @Published private(set) var gapStarted = Date()
    /// The device is listening during the gap.
    @Published private(set) var listening = false
    /// The wrong bubble that was tapped; nil when none was.
    @Published private(set) var missed: String?
    /// The English of this turn is on screen.
    @Published private(set) var showsEnglish = false
    /// Kind words in the language (a praise line, or the "almost" line); nil for none.
    @Published private(set) var kindLine: LangChatLine?
    /// Kind words in English; empty for none.
    @Published private(set) var note = ""
    /// The stars of this turn's try; -1 when the device did not listen.
    @Published private(set) var stars = -1
    /// What was saved for the bubbles of this turn; nil until the right one is tapped.
    @Published private(set) var result: LangResult?

    private let listen: (String) async -> LangSpeechAttempt
    private let modeNow: () -> LangSpeechMode
    private let now: () -> Date
    private var peeked = false
    private var heard: LangSpeechAttempt?
    private var seenSaved = false
    /// Goes up with every turn, so anything left over from an earlier turn is dropped.
    private var run = 0
    /// Goes up whenever the gap's timer is set again.
    private var timer = 0
    private var gapOver = false
    private var gone = false
    private var timeSaved = false
    private let started: Date
    private var nextID = 0

    /// - Parameters:
    ///   - mode: nil means "ask the speaking helper at each turn".
    ///   - listen: one try at a word or sentence; nil means the context's speaking helper. Tests pass their own.
    init(ctx: LangPlusContext, turns: [LangChatTurn], gap: TimeInterval = LangChat.gap, mode: LangSpeechMode? = nil,
         listen: ((String) async -> LangSpeechAttempt)? = nil, now: @escaping () -> Date = Date.init) {
        self.ctx = ctx
        self.turns = turns
        self.gap = max(0, gap)
        self.now = now
        self.started = now()
        if let mode = mode {
            self.modeNow = { mode }
        } else {
            self.modeNow = { ctx.speech?.mode() ?? .off }
        }
        if let listen = listen {
            self.listen = listen
        } else if let speech = ctx.speech {
            self.listen = { text in await speech.attempt(text) }
        } else {
            self.listen = { _ in LangSpeechAttempt(mode: .off, stars: 0, heard: "") }
        }
        if turns.isEmpty { phase = .ended }
    }

    /// The turn in front; nil when the chat is over.
    var turn: LangChatTurn? {
        index < turns.count ? turns[index] : nil
    }

    /// The English is always on screen (a grown-up's setting), so looking at it is not "help".
    var englishAlways: Bool {
        ctx.code != "en" && ctx.store.settings.peekAlways
    }

    /// There is English to peek at.
    var canPeek: Bool {
        ctx.code != "en" && !englishAlways && phase != .ended
    }

    // MARK: The animal speaks

    /// Starts the chat (call once, when the screen appears).
    func begin() {
        guard !gone, phase == .asking, shown.isEmpty, turn != nil else { return }
        present()
    }

    private func add(_ side: LangChatShown.Side, _ line: LangChatLine?, picture: String = "") {
        shown.append(LangChatShown(id: nextID, side: side, line: line, picture: picture, turn: index))
        nextID += 1
    }

    private func present() {
        guard let turn = turn else { return }
        phase = .asking
        peeked = false
        showsEnglish = false
        heard = nil
        seenSaved = false
        missed = nil
        kindLine = nil
        note = ""
        stars = -1
        result = nil
        listening = false
        gapOver = false
        add(.animal, turn.ask, picture: turn.picture ?? "")
        let mine = run
        guard let ask = turn.ask else {
            // Nothing to say: the picture is held up and the wait begins.
            DispatchQueue.main.async { [weak self] in self?.afterAsk(mine) }
            return
        }
        ctx.say(ask.t) { [weak self] in self?.afterAsk(mine) }
    }

    private func afterAsk(_ mine: Int) {
        guard mine == run, !gone, phase == .asking else { return }
        asked()
        if listening {
            Task { @MainActor [weak self] in await self?.hear() }
        }
    }

    // MARK: The child's turn

    /// The animal has finished speaking: the answer bubbles appear, or the quiet gap begins.
    func asked() {
        guard !gone, phase == .asking, let turn = turn else { return }
        if turn.mode == .bubbles {
            phase = .bubbles
            return
        }
        phase = .waiting
        gapOver = false
        gapStarted = now()
        gapLength = gap
        listening = turn.listen && modeNow() == .asr
        setTimer()
    }

    private func setTimer() {
        timer += 1
        let mine = timer
        let left = max(0, gapLength - now().timeIntervalSince(gapStarted))
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in
            guard let self = self, self.timer == mine else { return }
            self.gapEnded()
        }
    }

    /// "More time": one more gap's worth. There is no limit to how often.
    func moreTime() {
        guard !gone, phase == .waiting, !gapOver else { return }
        gapLength += gap
        setTimer()
    }

    /// The quiet gap is over. Nothing is lost and nothing is marked: the animal simply answers. While the
    /// device is still listening it is told to stop, and the answer follows as soon as it has.
    func gapEnded() {
        guard !gone, phase == .waiting else { return }
        timer += 1
        if listening {
            guard !gapOver else { return }
            gapOver = true
            if let speech = ctx.speech {
                Task { @MainActor in speech.stopListening() }
            }
            let mine = run
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self, self.run == mine, self.phase == .waiting else { return }
                self.listening = false
                self.answerNow()
            }
            return
        }
        answerNow()
    }

    /// One try with the microphone during the gap (only where the device listens for words on its own).
    /// What the device thought it heard is dropped here: only the stars are kept.
    @MainActor
    func hear() async {
        guard !gone, phase == .waiting, listening, let turn = turn else { return }
        let mine = run
        ctx.stopSaying()
        let got = await listen(turn.speakKey ?? turn.answer.t)
        guard mine == run, !gone, phase == .waiting else { return }
        listening = false
        heard = LangSpeechAttempt(mode: got.mode, stars: got.stars, heard: "")
        timer += 1
        answerNow()
    }

    /// Looks at the English. Before an answer that counts as help.
    func peek() {
        guard canPeek else { return }
        showsEnglish = true
        if phase == .asking || phase == .bubbles || phase == .waiting { peeked = true }
    }

    /// A tap on an answer bubble. A wrong tap fades, the right one is shown and said, and the child taps
    /// it to go on; that turn is saved as "wrong", once.
    func tap(_ id: String) {
        guard !gone, phase == .bubbles, let turn = turn, turn.bubbles.contains(where: { $0.id == id }) else { return }
        let rightLine = turn.bubbles.first(where: { $0.id == turn.right })?.line ?? turn.answer
        if id != turn.right {
            guard missed == nil else { return }
            missed = id
            if let key = turn.speakKey, let almost = LangPicker.almost(ctx, key) {
                kindLine = LangChatLine(t: almost.t, en: almost.en)
            } else {
                kindLine = rightLine
            }
            ctx.say(rightLine.t)
            return
        }
        let given: LangResult = missed != nil ? .wrong : (peeked ? .helped : .right)
        result = given
        if let key = turn.key { ctx.store.record(ctx.code, key, skill: .l, result: given) }
        if missed == nil {
            if let praise = ctx.praise() {
                kindLine = LangChatLine(t: praise.t, en: praise.en, tr: praise.tr, say: praise.say)
            } else {
                kindLine = nil
                note = "You listened carefully!"
            }
        } else {
            kindLine = nil
        }
        answerNow()
    }

    // MARK: The animal answers

    private func answerNow() {
        guard let turn = turn else { return }
        phase = .answering
        add(.model, turn.answer, picture: (turn.kind == .name || turn.then != nil) ? "" : (turn.picture ?? ""))
        let mine = run
        ctx.say(turn.answer.t) { [weak self] in
            guard let self = self, self.run == mine, !self.gone, self.phase == .answering else { return }
            guard let then = turn.then, let word = LangChat.line(self.ctx, key: then) else {
                self.answered()
                return
            }
            self.add(.model, word, picture: then)
            self.ctx.say(word.t) { [weak self] in
                guard let self = self, self.run == mine else { return }
                self.answered()
            }
        }
    }

    /// The animal has finished giving the answer.
    func answered() {
        guard !gone, phase == .answering, let turn = turn else { return }
        if turn.mode == .bubbles {
            phase = .done
            return
        }
        if let heard = heard, heard.mode == .asr {
            let kept = min(3, max(0, heard.stars))
            stars = kept
            if let key = turn.speakKey {
                ctx.store.recordSpeak(ctx.code, key, stars: kept)
            } else {
                saveSeen()
            }
            note = kept >= 3 ? LangChat.understood : (kept >= 1 ? LangChat.heardYou : "")
            phase = .done
            return
        }
        // The device did not listen: the child is the judge, and either answer is fine.
        phase = .check
    }

    private func saveSeen() {
        guard !seenSaved else { return }
        seenSaved = true
        if let key = turn?.key { ctx.store.record(ctx.code, key, skill: .s, result: .seen) }
    }

    /// "Yes" to "Did you say it?".
    func saidYes() {
        guard !gone, phase == .check else { return }
        saveSeen()
        advance()
    }

    /// "I'll say it now": the answer is said once more and the child says it.
    func sayNow() {
        guard !gone, phase == .check, let turn = turn else { return }
        saveSeen()
        phase = .sayNow
        ctx.say(turn.answer.t)
    }

    /// "I said it", after "I'll say it now".
    func saidIt() {
        guard !gone, phase == .sayNow else { return }
        advance()
    }

    /// "Next", when a turn is over.
    func next() {
        guard !gone, phase == .done else { return }
        advance()
    }

    private func advance() {
        run += 1
        timer += 1
        ctx.stopSaying()
        if let speech = ctx.speech {
            // Whatever was recorded for this turn is dropped.
            Task { @MainActor in speech.endRound() }
        }
        index += 1
        if index >= turns.count {
            phase = .ended
            saveTime()
            return
        }
        present()
    }

    private func saveTime() {
        guard !timeSaved else { return }
        timeSaved = true
        let seconds = min(20 * 60, Int(now().timeIntervalSince(started).rounded()))
        if seconds > 0 { ctx.store.addTime(ctx.code, seconds: seconds) }
    }

    /// The chat has left the screen. Everything is already saved.
    func leave() {
        guard !gone else { return }
        gone = true
        run += 1
        timer += 1
        ctx.stopSaying()
        if let speech = ctx.speech {
            Task { @MainActor in speech.stopEverything() }
        }
        saveTime()
    }
}

// MARK: - The screen

/// The feature's screen: one chat, and a fresh one after "Again".
struct LangChatView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var sitting = 0

    var body: some View {
        let turns = LangChat.script(ctx)
        Group {
            if turns.isEmpty {
                VStack(spacing: 16) {
                    Text(LangChat.title)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("The animals are learning to say hello in this language. Try another game for now!")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        ctx.close()
                    } label: {
                        Text("Back")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Color.white, in: Capsule())
                            .foregroundStyle(palette.card)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: 520)
                .padding(16)
            } else {
                LangChatSitting(ctx: ctx, turns: turns, again: { sitting += 1 })
                    .id(sitting)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.sheet.ignoresSafeArea())
        // The chat is never turned round: only the words inside a bubble follow the language's direction.
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct LangChatSitting: View {
    @ObservedObject var ctx: LangPlusContext
    var again: () -> Void
    @StateObject private var model: LangChatModel
    @Environment(\.palette) private var palette

    init(ctx: LangPlusContext, turns: [LangChatTurn], again: @escaping () -> Void) {
        self.ctx = ctx
        self.again = again
        _model = StateObject(wrappedValue: LangChatModel(ctx: ctx, turns: turns))
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let animal = LangChat.animal(ctx) {
                            ctx.picture(LangPlusContext.animalKey(animal), size: 96)
                                .accessibilityHidden(true)
                        }
                        ForEach(model.shown) { bubble in
                            LangChatBubbleView(ctx: ctx, shown: bubble,
                                               showsEnglish: model.englishAlways || (model.showsEnglish && bubble.turn == model.index),
                                               faded: bubble.turn != model.index)
                                .id(bubble.id)
                        }
                    }
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                }
                .onChange(of: model.shown.count) {
                    guard let last = model.shown.last else { return }
                    if ctx.reduceMotion {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    } else {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            panel
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .onAppear { model.begin() }
        .onDisappear { model.leave() }
        .onChange(of: model.note) { _, words in
            if !words.isEmpty { AccessibilityNotification.Announcement(words).post() }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(LangChat.title)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // Where the chat is: one dot for each turn. The one in front is bigger and has a ring (shape, not only colour).
            HStack(spacing: 6) {
                ForEach(0..<model.turns.count, id: \.self) { step in
                    Circle()
                        .fill(step < model.index || model.phase == .ended ? Color.white : Color.white.opacity(0.35))
                        .frame(width: step == model.index ? 14 : 9, height: step == model.index ? 14 : 9)
                        .overlay(Circle().stroke(Color.white, lineWidth: step == model.index && model.phase != .ended ? 2 : 0))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.phase == .ended ? "All done" : "Step \(model.index + 1) of \(model.turns.count)")
            if model.canPeek {
                Button {
                    model.peek()
                } label: {
                    Image(systemName: "eye.fill")
                        .font(.title3)
                        .frame(minWidth: 48, minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Peek at the English")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var panel: some View {
        VStack(spacing: 12) {
            switch model.phase {
            case .asking, .answering:
                EmptyView()
            case .bubbles:
                prompt("Tap your answer.")
                picks
            case .waiting:
                prompt(model.turn?.kind == .show ? "What is it? Say it out loud!" : "Your turn! Say your answer out loud.")
                if let tip = model.turn?.tip, !tip.isEmpty {
                    Text(tip)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LangChatGapDots(started: model.gapStarted, length: model.gapLength)
                if model.listening {
                    Text("Listening")
                        .font(.headline)
                }
                soft("More time") { model.moreTime() }
            case .check:
                prompt(LangChat.saidQuestion)
                HStack(spacing: 12) {
                    // Both answers are fine, so both buttons look the same.
                    soft("Yes") { model.saidYes() }
                    soft("I'll say it now") { model.sayNow() }
                }
            case .sayNow:
                prompt("Say it out loud!")
                main("I said it") { model.saidIt() }
            case .done:
                if model.turn?.mode == .bubbles { picks }
                kindWords
                main("Next") { model.next() }
            case .ended:
                Text("What a nice chat!")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("You talked with the animal. Come and chat again soon!")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    soft("Again") { again() }
                    main("Done") { ctx.close() }
                }
            }
            if model.phase == .bubbles { kindWords }
        }
    }

    @ViewBuilder
    private var kindWords: some View {
        if let line = model.kindLine {
            LanguageTargetText(text: line.t, pack: ctx.content, font: .title3.bold(), centered: true)
            if model.englishAlways, !line.en.isEmpty {
                Text(line.en)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if !model.note.isEmpty {
            Text(model.note)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The two answer bubbles.
    @ViewBuilder
    private var picks: some View {
        if let turn = model.turn {
            HStack(alignment: .top, spacing: 12) {
                ForEach(turn.bubbles) { bubble in
                    let isRight = bubble.id == turn.right
                    let over = model.phase == .done
                    let fadedOut = bubble.id == model.missed || (over && !isRight)
                    Button {
                        model.tap(bubble.id)
                    } label: {
                        VStack(spacing: 6) {
                            if !bubble.picture.isEmpty {
                                ctx.picture(bubble.picture, size: 72)
                                    .accessibilityHidden(true)
                            }
                            LangChatWords(ctx: ctx, line: bubble.line, font: .title3.bold(), centered: true)
                            if over && isRight {
                                Image(systemName: "checkmark")
                                    .font(.headline)
                                    .accessibilityLabel("This one")
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.white,
                                        style: StrokeStyle(lineWidth: (isRight && (model.missed != nil || over)) ? 4 : 0,
                                                           dash: over ? [] : [8, 6]))
                        )
                        .opacity(fadedOut ? 0.35 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(over || bubble.id == model.missed)
                }
            }
        }
    }

    private func prompt(_ words: String) -> some View {
        Text(words)
            .font(.title3.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func main(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.white, in: Capsule())
                .foregroundStyle(palette.card)
        }
        .buttonStyle(.plain)
    }

    private func soft(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The words of a line: in the language (read in that language by VoiceOver, set from the right for Hebrew),
/// in Latin letters when it has them, and the sound guide where nothing can be read aloud or the script is
/// not Latin.
struct LangChatWords: View {
    @ObservedObject var ctx: LangPlusContext
    var line: LangChatLine
    var font: Font = .title3.bold()
    var centered = false

    var body: some View {
        VStack(spacing: 4) {
            LanguageTargetText(text: line.t, pack: ctx.content, font: font, centered: centered)
            LanguageRomanised(text: line.tr, centered: centered)
            if !ctx.hasVoice || !line.tr.isEmpty {
                LanguageSayGuide(say: line.say, centered: centered)
            }
        }
        // For Hebrew the lines under the word line up on the right with it. Pictures are outside this.
        .environment(\.layoutDirection, ctx.isRightToLeft && !centered ? .rightToLeft : .leftToRight)
    }
}

/// One speech bubble in the chat. The animal's sits on the left; the answer to copy sits on the right and
/// has an outline as well (so the two differ by more than colour).
struct LangChatBubbleView: View {
    @ObservedObject var ctx: LangPlusContext
    var shown: LangChatShown
    var showsEnglish: Bool
    var faded: Bool

    var body: some View {
        HStack(spacing: 0) {
            if shown.side == .model { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 8) {
                if !shown.picture.isEmpty {
                    ctx.picture(shown.picture, size: 96)
                        .accessibilityHidden(true)
                }
                if let line = shown.line {
                    LangChatWords(ctx: ctx, line: line)
                    if ctx.hasVoice {
                        HStack(spacing: 8) {
                            LanguageSpeakerButton(languageName: ctx.languageName) { ctx.say(line.t, slow: false) }
                            if shown.side == .model {
                                Button {
                                    ctx.say(line.t, slow: true)
                                } label: {
                                    Image(systemName: "tortoise.fill")
                                        .font(.title3)
                                        .frame(minWidth: 48, minHeight: 48)
                                        .background(Color.white.opacity(0.18), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Hear it slowly in \(ctx.languageName)")
                            }
                        }
                    }
                    if showsEnglish, !line.en.isEmpty {
                        Text(line.en)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white, lineWidth: shown.side == .model ? 2 : 0)
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(shown.side == .animal ? "The animal says" : "The answer")
            if shown.side == .animal { Spacer(minLength: 40) }
        }
        .opacity(faded ? 0.7 : 1)
    }
}

/// The quiet gap: three dots that fill one by one. A full dot is solid and an empty one is a ring, so it
/// does not depend on colour. There is no number and no clock face, and nothing moves.
struct LangChatGapDots: View {
    var started: Date
    var length: TimeInterval

    /// How many of the three dots are full after `elapsed` seconds of a gap `length` seconds long.
    static func full(elapsed: TimeInterval, length: TimeInterval) -> Int {
        guard length > 0 else { return 3 }
        return min(3, max(0, Int((elapsed / length * 3).rounded(.down))))
    }

    var body: some View {
        TimelineView(.periodic(from: started, by: 0.25)) { timeline in
            let full = LangChatGapDots.full(elapsed: timeline.date.timeIntervalSince(started), length: length)
            HStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { dot in
                    Circle()
                        .fill(dot < full ? Color.white : Color.clear)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color.white, lineWidth: 3))
                }
            }
            .frame(minHeight: 48)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Waiting for you. Take your time.")
    }
}
