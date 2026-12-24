import SwiftUI
import UIKit

// Language Animals: the stage. A short strip of the animated scene sits at the top of every quiz, and right answers
// make today's animals do things. The ladder is the same as on the web (web/js/stage-tricks.js):
//   1 right: the animal hops and its name tag sparkles     2 in a row: a flip (a turn its body can really do)
//   3: its own special move                                4: a friend runs in and they jump together
//   5, and the end of a set: the party                     6 and on: a conga, then special, friend, party again
// A wrong answer never punishes: the animals look toward the right answer and the ladder quietly starts again.
// With the scene kept still, or the device set to reduce motion, nothing moves: a row of stars is shown instead.
//
// The moving is done by the scene page itself (SceneWebView, the same page as the forecast scene, at a short height):
// this file only tells it what happened, with `window.WFScene.stage({...})` (web/js/stage-page.js). When the page is
// not in the app, the fallback below shows the animals' pictures with a hop or a turn drawn in code.

/// How much the stage may move.
enum LangStageMotion: String, Equatable {
    /// The whole ladder.
    case full
    /// Hops only.
    case gentle
    /// Nothing moves; stars are shown.
    case still

    /// Still when the scene is kept still (the switch, or speed 0) or the device asks for less motion.
    /// "Gentle" is only ever asked for outright: the Movement setting called Gentle is the app's usual speed,
    /// so it gets the whole ladder. This is the one place to change that.
    static func from(calm: Bool, speed: Double, reduceMotion: Bool, hopsOnly: Bool = false) -> LangStageMotion {
        if calm || reduceMotion || !(speed > 0) { return .still }
        return hopsOnly ? .gentle : .full
    }
}

/// The kind of body an animal has, for choosing a move it could really do.
enum LangStageBody: String, Equatable, CaseIterable {
    case quad, frog, sloth, snake, bird, bat

    /// From the animal's kind in animals.json ("Glass frog", "Sloth", "Snake", "Bat", "Koala", "Panda", "Capybara",
    /// "Wildcard") and, for a wildcard, how it travels: the flying ones are birds, the rest are frogs and toads.
    static func of(kind: String, move: String = "") -> LangStageBody {
        switch kind.lowercased() {
        case "bat": return .bat
        case "snake": return .snake
        case "sloth": return .sloth
        case "glass frog", "frog", "toad": return .frog
        case "wildcard": return move.lowercased() == "fly" ? .bird : .frog
        default: return move.lowercased() == "fly" ? .bird : .quad
        }
    }
}

/// What the stage does for an answer.
enum LangStageTrick: String, Equatable {
    case hop, flip, special, duet, party, conga, bow
    /// Kept still: a row of stars and no movement.
    case stars
    /// A wrong answer: the animals look toward the right one. Nothing else.
    case look
}

/// One reward: what happens on the stage for a run of right answers.
struct LangStageReward: Equatable {
    /// 0 (nothing yet) to 6, as on the web.
    var level: Int
    var trick: LangStageTrick
    /// What that body does for the trick, in plain words ("jump and turn", "coil and sway", ...).
    var move: String
    /// How many stars to show (only when the stage is still).
    var stars: Int
    /// The name tag sparkles.
    var sparkle: Bool
    /// The animal calls out (its recorded voice), from the third step up.
    var callOut: Bool
}

enum LangStage {
    /// The trick for each level; level 0 is "nothing yet".
    static let levels: [LangStageTrick?] = [nil, .hop, .flip, .special, .duet, .party, .conga]
    /// After the party the ladder goes round these, so a long run keeps being fun.
    static let encore = [6, 3, 4, 5]
    /// The tricks that are new with the stage (the others were in the scene already).
    static let newTricks: [LangStageTrick] = [.flip, .duet, .conga, .bow]

    /// The level for a run of right answers: 1 to 5 in order, then round the encore.
    static func level(streak: Int) -> Int {
        if streak <= 0 { return 0 }
        if streak <= 5 { return streak }
        return encore[(streak - 6) % encore.count]
    }

    /// What a body does for a trick. Nothing here is something the animal could not do: snakes and flyers never jump.
    static func move(_ trick: LangStageTrick, body: LangStageBody) -> String {
        switch trick {
        case .hop:
            return body == .quad || body == .frog ? "hop" : "bob"
        case .flip:
            switch body {
            case .quad, .frog: return "jump and turn"
            case .sloth: return "slow turn"
            case .snake: return "coil and sway"
            case .bird: return "loop the loop"
            case .bat: return "loop"
            }
        case .duet:
            switch body {
            case .quad: return "jump together"
            case .frog: return "high jump and splash"
            case .sloth: return "arm wave"
            case .snake: return "rear up"
            case .bird, .bat: return "bob together"
            }
        case .conga:
            switch body {
            case .quad, .frog: return "wave hop"
            case .sloth: return "arm wave"
            case .snake: return "sway"
            case .bird, .bat: return "bob"
            }
        case .special, .party, .bow, .stars, .look:
            return trick.rawValue
        }
    }

    /// The reward for `streak` right answers in a row. `friends` is how many other animals are on the stage.
    /// Pure: the same values always give the same reward.
    static func reward(streak: Int, kind: String, move: String = "", motion: LangStageMotion, friends: Int = 1) -> LangStageReward {
        let lv = level(streak: streak)
        guard lv > 0, let wanted = levels[lv] else {
            return LangStageReward(level: 0, trick: .look, move: "look", stars: 0, sparkle: false, callOut: false)
        }
        let body = LangStageBody.of(kind: kind, move: move)
        switch motion {
        case .still:
            return LangStageReward(level: lv, trick: .stars, move: "stars", stars: min(5, lv), sparkle: false, callOut: false)
        case .gentle:
            return LangStageReward(level: lv, trick: .hop, move: self.move(.hop, body: body), stars: 0, sparkle: true, callOut: lv >= 3)
        case .full:
            // A conga line needs more than one animal: alone, it is a flip.
            let trick: LangStageTrick = wanted == .conga && friends <= 0 ? .flip : wanted
            return LangStageReward(level: lv, trick: trick, move: self.move(trick, body: body), stars: 0, sparkle: trick == .hop, callOut: lv >= 3)
        }
    }

    /// The end of a set: the party (then everyone bows), a hop when gentle, five stars when still.
    static func finishReward(kind: String, move: String = "", motion: LangStageMotion) -> LangStageReward {
        switch motion {
        case .still: return LangStageReward(level: 5, trick: .stars, move: "stars", stars: 5, sparkle: false, callOut: false)
        case .gentle: return LangStageReward(level: 5, trick: .hop, move: self.move(.hop, body: .of(kind: kind, move: move)), stars: 0, sparkle: true, callOut: true)
        case .full: return LangStageReward(level: 5, trick: .party, move: "party", stars: 0, sparkle: false, callOut: true)
        }
    }

    /// What the stage was last told.
    struct Event: Equatable {
        enum Act: String { case cheer, look, finish, reset }
        /// Counts up; the page acts on each number once.
        var seq: Int = 0
        var act: Act = .reset
        var streak: Int = 0
        /// Where the right answer is, 0 (left edge) to 1, for a look; nil looks straight out.
        var x: Double? = nil
    }

    /// The scene call for the strip (the forecast scene's own call, told it is a stage) followed by the event.
    /// Every value is a number or one of a few fixed words, so the result is always valid JavaScript.
    static func script(scene: String, event: Event, motion: LangStageMotion) -> String {
        var out = scene
        if out.hasSuffix("});") {
            out.removeLast(3)
            out += ",\"stage\":true,\"bottomPad\":6});"
        }
        guard event.seq > 0 else { return out }
        var fields = "\"seq\":\(event.seq),\"act\":\"\(event.act.rawValue)\",\"level\":\(level(streak: event.streak)),\"streak\":\(max(0, event.streak)),\"motion\":\"\(motion.rawValue)\""
        if let x = event.x, x.isFinite { fields += String(format: ",\"x\":%.3f", min(max(x, 0), 1)) }
        return out + " window.WFScene && window.WFScene.stage && window.WFScene.stage({\(fields)});"
    }
}

/// The stage's state for one quiz: how many right answers in a row, and what was last asked of the stage.
final class LangStageModel: ObservableObject {
    @Published private(set) var event = LangStage.Event()
    var streak: Int { event.streak }

    /// A right answer: one step up the ladder.
    func right() { send(.cheer, streak: event.streak + 1) }
    /// A wrong answer: the animals look toward the right one and the ladder quietly starts again. No words.
    func wrong(x: Double? = nil) { send(.look, streak: 0, x: x) }
    /// The end of a set of rounds: the party.
    func finish() { send(.finish, streak: event.streak) }
    /// A new set: the ladder starts again.
    func reset() { send(.reset, streak: 0) }

    /// What the round runner reports: right (or right with help) cheers, wrong looks, "seen" does nothing.
    func answered(_ result: LangResult) {
        switch result {
        case .right, .helped: right()
        case .wrong: wrong()
        case .seen: break
        }
    }

    private func send(_ act: LangStage.Event.Act, streak: Int, x: Double? = nil) {
        event = LangStage.Event(seq: event.seq + 1, act: act, streak: streak, x: x)
    }
}

/// The strip at the top of a quiz: today's animals in today's weather.
struct LangStageView: View {
    @ObservedObject var stage: LangStageModel
    /// A mood id as in the language file (sunny, rainy, ...).
    var mood: String = "sunny"
    var night: Bool = false
    /// Today's animals (ids), for the fallback pictures and for choosing a move.
    var animals: [String] = []
    /// The device's Reduce Motion setting.
    var reduceMotion: Bool = false

    @AppStorage("calmScene") private var calm = false
    @AppStorage("animationSpeed") private var speed = 1.0
    @AppStorage("artStyle") private var style = ArtStyle.storybook.rawValue
    @AppStorage(AnimalSounds.defaultsKey) private var sounds = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var failed = false

    private var motion: LangStageMotion { .from(calm: calm, speed: speed, reduceMotion: reduceMotion) }
    private var height: CGFloat { sizeClass == .regular ? 170 : 150 }

    var body: some View {
        Group {
            if SceneWebView.isAvailable && !failed {
                SceneWebView(script: LangStage.script(
                                 scene: SceneScript.call(day: DailyScene.dayNumber(for: Date()), mood: mood, night: night,
                                                         speed: speed, calm: motion == .still, style: style, sounds: sounds),
                                 event: stage.event, motion: motion),
                             onFailed: { failed = true })
            } else {
                LangStageSprites(event: stage.event, animals: shown, motion: motion, night: night)
            }
        }
        .frame(maxWidth: 700)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: .infinity)
        // The stage is decoration: the words and the answer buttons say everything a screen reader needs.
        .accessibilityHidden(true)
    }

    private var shown: [Animal] {
        let listed = animals.compactMap { AnimalLibrary.animal(id: $0) }
        return Array((listed.isEmpty ? DailyScene.animals(day: DailyScene.dayNumber(for: Date())) : listed).prefix(4))
    }
}

/// The stage without the scene page: the animals' pictures in a row, with a hop or a turn drawn in code,
/// and a row of stars when nothing may move.
struct LangStageSprites: View {
    var event: LangStage.Event
    var animals: [Animal]
    var motion: LangStageMotion
    var night: Bool

    @State private var lift: CGFloat = 0
    @State private var turn: Double = 0
    @State private var friendLift: CGFloat = 0
    @State private var stars = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: night ? [Color(hex: 0x16233F), Color(hex: 0x2B4A3A)] : [Color(hex: 0x9FD8F5), Color(hex: 0x9BE08A)],
                           startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 18) {
                ForEach(Array(animals.enumerated()), id: \.element.id) { index, animal in
                    AnimalPicture(animal: animal, cell: 0, size: 84)
                        .rotation3DEffect(.degrees(index == 0 ? turn : 0), axis: (x: 0, y: 1, z: 0))
                        .offset(y: index == 0 ? -lift : -friendLift)
                }
            }
            .padding(.bottom, 10)
            if stars > 0 {
                HStack(spacing: 6) {
                    ForEach(0..<stars, id: \.self) { _ in
                        Image(systemName: "star.fill").font(.title2).foregroundStyle(Color(hex: 0xFFD54A))
                    }
                }
                .padding(8)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .onChange(of: event) { _, now in play(now) }
    }

    private func play(_ now: LangStage.Event) {
        let hero = animals.first
        let reward: LangStageReward
        switch now.act {
        case .cheer:
            reward = LangStage.reward(streak: now.streak, kind: hero?.kind ?? "", move: hero?.move ?? "", motion: motion, friends: animals.count - 1)
        case .finish:
            reward = LangStage.finishReward(kind: hero?.kind ?? "", move: hero?.move ?? "", motion: motion)
        case .look, .reset:
            stars = 0
            return
        }
        stars = reward.stars
        guard motion != .still else { return }
        // Only bodies that jump leave the ground; the others bob a little.
        let body = LangStageBody.of(kind: hero?.kind ?? "", move: hero?.move ?? "")
        let jumps = body == .quad || body == .frog
        let high: CGFloat = jumps ? (reward.trick == .hop ? 16 : 30) : 6
        hop(high) { lift = $0 }
        if reward.trick == .flip || reward.trick == .party || reward.trick == .conga {
            withAnimation(.easeInOut(duration: body == .sloth ? 1.4 : 0.7)) { turn += 360 }
        }
        if reward.trick == .duet || reward.trick == .party || reward.trick == .conga {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { hop(jumps ? 22 : 6) { friendLift = $0 } }
        }
    }

    private func hop(_ high: CGFloat, set: @escaping (CGFloat) -> Void) {
        withAnimation(.easeOut(duration: 0.22)) { set(high) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.easeIn(duration: 0.22)) { set(0) }
        }
    }
}
