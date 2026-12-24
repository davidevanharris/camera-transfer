import SwiftUI
import UIKit

// Geography Animals: the reward stage (spec 3.10, W8). A strip with up to three of the country's animals, drawn from
// the app's existing sprite atlases (cell 0 resting, 1 and 2 moving, 3 eating, 4 its special thing). A change of
// `cheer` plays trick `cheer % 4`: hop, special, spin, together. Nothing is counted and nothing is ever taken away.
// With the scene kept still (the Movement setting "Still") or the device asking for less motion, nothing moves:
// the animals swap to their special picture instead. The stage tells screen readers what happened in words.
//
// It shares the language stage's idea of how much may move (`LangStageMotion`) and of which bodies can jump
// (`LangStageBody`: snakes, sloths, bats and birds never jump; they bob), so the two stages behave alike.

/// The four tricks, in the order `cheer % 4` picks them.
enum GeoTrick: String, CaseIterable {
    case hop, special, spin, together

    /// The trick for a cheer number (negative numbers wrap round too).
    static func forCheer(_ n: Int) -> GeoTrick {
        let all = allCases
        return all[((n % all.count) + all.count) % all.count]
    }
}

/// The stage's rules, kept free of views so they can be tested.
enum GeoReward {
    /// At most this many animals stand on the stage.
    static let maxAnimals = 3
    /// The cells a hop steps through (the two moving pictures, alternating).
    static let hopCells = [1, 2, 1, 2]
    /// The special picture is held this long.
    static let specialSeconds = 1.5
    /// What the end card of a quiz says.
    static let finishLine = "You finished. The animals loved it."

    /// The animals for the stage: known ids only, each once, in the order given, at most three.
    static func animals(_ ids: [String], library: [Animal] = AnimalLibrary.all) -> [Animal] {
        var seen = Set<String>()
        var out: [Animal] = []
        for id in ids where !seen.contains(id) {
            seen.insert(id)
            if let animal = AnimalLibrary.animal(id: id, in: library) { out.append(animal) }
            if out.count == maxAnimals { break }
        }
        return out
    }

    /// Which animal leads a trick, so the animals take turns.
    static func hero(cheer: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((cheer % count) + count) % count
    }

    /// The first cheer number after `current` that plays `trick` (for "everyone cheers" moments).
    static func nextCheer(after current: Int, playing trick: GeoTrick) -> Int {
        var n = current + 1
        while GeoTrick.forCheer(n) != trick { n += 1 }
        return n
    }

    /// Only bodies that really jump leave the ground.
    static func jumps(_ animal: Animal) -> Bool {
        let body = LangStageBody.of(kind: animal.kind, move: animal.move)
        return body == .quad || body == .frog
    }

    /// What the stage says to a screen reader for a trick. Plain words, never a count.
    static func words(_ trick: GeoTrick, hero: Animal?, everyone: [Animal]) -> String {
        switch trick {
        case .together:
            return everyone.count > 1 ? "The animals cheer together." : words(.hop, hero: hero ?? everyone.first, everyone: [])
        case .hop:
            guard let hero else { return "" }
            return jumps(hero) ? "The \(hero.common) hops." : "The \(hero.common) bobs up and down."
        case .special:
            guard let hero else { return "" }
            if let label = hero.behaviourLabel(4) { return "The \(hero.common) shows off: \(label)." }
            return "The \(hero.common) does its special move."
        case .spin:
            guard let hero else { return "" }
            return "The \(hero.common) turns around."
        }
    }

    /// With nothing allowed to move: which picture each animal shows for a trick (the special one, cell 4).
    static func stillCells(_ trick: GeoTrick, count: Int, hero: Int) -> [Int] {
        (0..<max(0, count)).map { trick == .together || $0 == hero ? 4 : 0 }
    }

    /// What a screen reader hears for the stage itself.
    static func stageLabel(_ animals: [Animal]) -> String {
        guard !animals.isEmpty else { return "" }
        return "On the stage: " + animals.map(\.common).joined(separator: ", ") + "."
    }
}

/// The strip itself. Place it in a `.safeAreaInset(edge: .bottom)` so the tab bar never covers it.
struct GeoRewardStage: View {
    let animalIDs: [String]
    let cheer: Int

    init(animalIDs: [String], cheer: Int) {
        self.animalIDs = animalIDs
        self.cheer = cheer
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("calmScene") private var calm = false
    @AppStorage("animationSpeed") private var speed = 1.0

    @State private var cells: [Int] = Array(repeating: 0, count: GeoReward.maxAnimals)
    @State private var lifts: [CGFloat] = Array(repeating: 0, count: GeoReward.maxAnimals)
    @State private var turns: [Double] = Array(repeating: 0, count: GeoReward.maxAnimals)
    @State private var playing: Task<Void, Never>?

    private var animals: [Animal] { GeoReward.animals(animalIDs) }
    private var still: Bool { LangStageMotion.from(calm: calm, speed: speed, reduceMotion: reduceMotion) == .still }
    private var size: CGFloat { sizeClass == .regular ? 88 : 70 }

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Color(hex: 0x9FD8F5), Color(hex: 0x9BE08A)], startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 22) {
                ForEach(Array(animals.enumerated()), id: \.element.id) { index, animal in
                    AnimalPicture(animal: animal, cell: value(cells, index, 0), size: size)
                        .rotation3DEffect(.degrees(value(turns, index, 0)), axis: (x: 0, y: 1, z: 0))
                        .offset(y: -value(lifts, index, 0))
                }
            }
            .padding(.bottom, 6)
        }
        .frame(height: size + 26)
        .frame(maxWidth: 700)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GeoReward.stageLabel(animals))
        .onChange(of: cheer) { _, now in play(now) }
        .onDisappear { playing?.cancel() }
    }

    private func value<T>(_ list: [T], _ index: Int, _ fallback: T) -> T {
        list.indices.contains(index) ? list[index] : fallback
    }

    private func set<T>(_ list: inout [T], _ index: Int, _ new: T) {
        if list.indices.contains(index) { list[index] = new }
    }

    private func play(_ n: Int) {
        let shown = animals
        guard !shown.isEmpty else { return }
        let trick = GeoTrick.forCheer(n)
        let hero = GeoReward.hero(cheer: n, count: shown.count)
        let words = GeoReward.words(trick, hero: shown[hero], everyone: shown)
        if !words.isEmpty { UIAccessibility.post(notification: .announcement, argument: words) }

        playing?.cancel()
        lifts = Array(repeating: 0, count: GeoReward.maxAnimals)

        if still {
            // Swap pictures, never move them.
            let swapped = GeoReward.stillCells(trick, count: shown.count, hero: hero)
            for i in swapped.indices { set(&cells, i, swapped[i]) }
            playing = Task { @MainActor in
                try? await Task.sleep(for: .seconds(GeoReward.specialSeconds))
                if Task.isCancelled { return }
                cells = Array(repeating: 0, count: GeoReward.maxAnimals)
            }
            return
        }

        playing = Task { @MainActor in
            switch trick {
            case .hop:
                await hop(hero, high: GeoReward.jumps(shown[hero]) ? 18 : 5)
            case .special:
                set(&cells, hero, 4)
                try? await Task.sleep(for: .seconds(GeoReward.specialSeconds))
            case .spin:
                let slow = LangStageBody.of(kind: shown[hero].kind, move: shown[hero].move) == .sloth
                set(&cells, hero, 1)
                withAnimation(.easeInOut(duration: slow ? 1.6 : 0.8)) { set(&turns, hero, value(turns, hero, 0) + 360) }
                try? await Task.sleep(for: .seconds(slow ? 1.6 : 0.8))
            case .together:
                // A wave: each animal starts a moment after the one before.
                await withTaskGroup(of: Void.self) { group in
                    for i in shown.indices {
                        let high: CGFloat = GeoReward.jumps(shown[i]) ? 22 : 6
                        group.addTask { @MainActor in
                            try? await Task.sleep(for: .milliseconds(180 * i))
                            await hop(i, high: high)
                        }
                    }
                }
            }
            if Task.isCancelled { return }
            cells = Array(repeating: 0, count: GeoReward.maxAnimals)
        }
    }

    /// The moving pictures alternate while the animal goes up and comes down.
    @MainActor
    private func hop(_ index: Int, high: CGFloat) async {
        for (step, cell) in GeoReward.hopCells.enumerated() {
            if Task.isCancelled { return }
            set(&cells, index, cell)
            let up = step % 2 == 0
            withAnimation(up ? .easeOut(duration: 0.2) : .easeIn(duration: 0.2)) { set(&lifts, index, up ? high : 0) }
            try? await Task.sleep(for: .milliseconds(210))
        }
        set(&cells, index, 0)
    }
}
