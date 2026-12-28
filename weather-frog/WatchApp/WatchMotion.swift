import SwiftUI
import WatchKit

// Shared pieces for everything that moves on the watch.
//
// Rules every moving picture follows:
// - It moves only while its page is on screen, the app is active (scene phase), the screen is not dimmed
//   (always on) and Reduce Motion is off. Otherwise it shows one still frame.
// - Positions are worked out from the clock with fixed "random" numbers, never stored and stepped, so nothing
//   grows over time and a paused picture costs nothing.
// - Frame rates are capped (about 20 to 24 frames a second).

enum WatchMotion {
    /// A repeatable "random" number in 0..<1 for an index and a salt. The same inputs always give the same number.
    static func seeded(_ index: Int, _ salt: Int) -> Double {
        let n = Double((index &* 127 &+ salt &* 311) % 1_000_003)
        let x = sin(n * 12.9898) * 43758.5453
        return x - x.rounded(.down)
    }

    /// Seconds for the motion formulas, kept below a day so `sin` stays precise.
    static func clock(_ date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86_400) + 1
    }

    /// A small number that is always the same for the same words (Swift's own hash changes on each launch).
    static func stableSeed(_ text: String) -> Int {
        var hash = 5381
        for scalar in text.unicodeScalars {
            hash = (hash &* 33 &+ Int(scalar.value)) & 0x7FFF_FFFF
        }
        return hash
    }

    /// True when a picture may move right now.
    static func allowsMotion(_ requested: Bool, reduceMotion: Bool, dimmed: Bool, phase: ScenePhase) -> Bool {
        requested && !reduceMotion && !dimmed && phase == .active
    }

    /// 0 at the start, 1 at the end, eased at both ends.
    static func smoothstep(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }

    /// A soft bump: 0 at 0 and at 1, 1 in the middle.
    static func bump(_ value: Double) -> Double {
        guard value > 0, value < 1 else { return 0 }
        return sin(value * .pi)
    }

    // MARK: Lightning

    private static let lightningPeriod = 5.0

    /// Seconds since the latest lightning flash began, when it began less than 1.5 seconds ago.
    /// The same moment always gives the same answer, so the sky, the animal and the frog flash together.
    static func secondsSinceLightning(at time: Double) -> Double? {
        let slot = Int((time / lightningPeriod).rounded(.down))
        for back in 0...1 {
            let s = slot - back
            guard seeded(s, 41) < 0.55 else { continue }
            let start = Double(s) * lightningPeriod + 0.5 + seeded(s, 42) * (lightningPeriod - 1.5)
            let elapsed = time - start
            if elapsed >= 0, elapsed < 1.5 { return elapsed }
        }
        return nil
    }

    /// The lightning slot (for the shape of the bolt) at a moment.
    static func lightningSlot(at time: Double) -> Int {
        Int((time / lightningPeriod).rounded(.down))
    }

    /// How bright the lightning is, 0 to 1: two quick flashes and a short fading glow.
    static func lightning(at time: Double) -> Double {
        guard let e = secondsSinceLightning(at: time) else { return 0 }
        if e < 0.08 { return 1 }
        if e < 0.15 { return 0.15 }
        if e < 0.24 { return 0.8 }
        if e < 0.85 { return 0.3 * (1 - (e - 0.24) / 0.61) }
        return 0
    }

    // MARK: Haptics

    /// A light tap on the wrist. It stays on the device.
    static func tapHaptic() {
        WKInterfaceDevice.current().play(.click)
    }
}

// MARK: - How the animals and the frog react to the weather

/// What the weather makes the animal and the frog do. Worked out from the forecast and the units.
enum AnimalReaction: Equatable {
    case calm, cold, hot, rainy, stormy, snowy, windy

    static func from(_ weather: Weather?, units: Units) -> AnimalReaction {
        guard let weather else { return .calm }
        let now = weather.current
        let feelsC = units == .imperial ? (now.feelsLike - 32) * 5 / 9 : now.feelsLike
        let windKmh = units == .imperial ? now.windSpeed * 1.609 : now.windSpeed
        switch now.condition.kind {
        case .storm:
            return .stormy
        case .snow:
            return .snowy
        case .rain, .drizzle:
            return feelsC <= 2 ? .cold : .rainy
        default:
            break
        }
        if feelsC <= 3 { return .cold }
        if feelsC >= 30 { return .hot }
        if windKmh >= 30 { return .windy }
        return .calm
    }
}

// MARK: - The animal's pose

/// Where the animal picture is at one moment. All numbers are small: scales near 1, angles in degrees,
/// moves as a share of the picture's size.
struct AnimalPose {
    var scaleX: Double = 1
    var scaleY: Double = 1
    /// Degrees, around the feet.
    var tilt: Double = 0
    /// Degrees, a turn towards you and away (around the up-down axis).
    var turn: Double = 0
    /// Sideways, as a share of the size.
    var dx: Double = 0
    /// Upwards, as a share of the size.
    var lift: Double = 0

    static let still = AnimalPose()

    /// The pose at a moment. `seed` keeps animals out of step with each other; `sinceTap` is the seconds since
    /// the last tap (a big number when there was none).
    static func at(_ t: Double, reaction: AnimalReaction, seed: Int, sinceTap: Double) -> AnimalPose {
        var pose = AnimalPose()
        let offset = Double(seed % 1000) / 1000 * 2 * Double.pi
        let twoPi = 2 * Double.pi

        // Breathing: slow and deep normally, quick and shallow panting in the heat.
        let breathPeriod = reaction == .hot ? 1.0 : 3.4
        let breathDepth = reaction == .hot ? 0.022 : 0.018
        let breath = sin(t * twoPi / breathPeriod + offset)
        pose.scaleX = 1 - breath * breathDepth * 0.45
        pose.scaleY = 1 + breath * breathDepth

        // A slow look left and right, and a gentle sway.
        let look = sin(t * twoPi / 7.0 + offset)
        pose.turn = look * 10
        pose.tilt = look * 1.5
        pose.lift = max(0, sin(t * twoPi / 3.4 + offset + 0.6)) * 0.03

        switch reaction {
        case .hot:
            // Drooping a little in the heat: lower, slower to lift.
            pose.scaleY *= 0.985
            pose.lift *= 0.4
            pose.tilt += sin(t * twoPi / 9.0 + offset) * 1.5
        case .windy:
            // Leaning into the wind, pushed by the gusts.
            let gust = max(0, sin(t * twoPi / 4.3 + offset))
            pose.tilt += 2.5 + gust * 3.5 + sin(t * twoPi / 1.1) * gust * 1.2
        case .cold, .snowy:
            // Shivering in short bursts.
            let cycle = reaction == .cold ? 3.2 : 4.4
            let local = (t + offset).truncatingRemainder(dividingBy: cycle)
            if local < 0.9 {
                let strength = WatchMotion.bump(local / 0.9) * (reaction == .cold ? 0.014 : 0.009)
                pose.dx += sin(t * 55) * strength
                pose.scaleY *= 1 - strength * 0.8
            }
        case .stormy:
            // A flinch when the lightning flashes: duck down and lean back, then relax.
            if let e = WatchMotion.secondsSinceLightning(at: t) {
                let flinch = e < 0.08 ? e / 0.08 : exp(-(e - 0.08) * 3.5)
                pose.scaleY *= 1 - 0.09 * flinch
                pose.scaleX *= 1 + 0.04 * flinch
                pose.dx -= 0.025 * flinch
                pose.tilt -= 4 * flinch
                pose.lift = 0
            }
        case .rainy, .calm:
            break
        }

        // Now and then: a blink-like squash, or a little hop (puddle hops when it rains).
        let cycle = reaction == .rainy ? 3.6 : 6.5
        let shifted = t + offset * 3
        let slot = Int((shifted / cycle).rounded(.down))
        let start = 0.8 + WatchMotion.seeded(slot, 17 + seed % 89) * (cycle - 2.2)
        let e = shifted - Double(slot) * cycle - start
        let hops = reaction == .rainy || WatchMotion.seeded(slot, 23 + seed % 53) < 0.4
        if hops && reaction != .stormy && reaction != .hot {
            pose.applyHop(e, height: reaction == .rainy ? 0.09 : 0.06)
        } else if e >= 0, e < 0.28 {
            let squash = WatchMotion.bump(e / 0.28) * 0.07
            pose.scaleY *= 1 - squash
            pose.scaleX *= 1 + squash * 0.5
        }

        // A tap: crouch, jump, land with a squash.
        pose.applyHop(sinceTap, height: 0.17)
        return pose
    }

    /// A hop that began `e` seconds ago: crouch (0.12 s), up and down (0.4 s), land (0.28 s).
    private mutating func applyHop(_ e: Double, height: Double) {
        guard e >= 0, e < 0.8 else { return }
        if e < 0.12 {
            let u = e / 0.12
            scaleY *= 1 - 0.1 * u
            scaleX *= 1 + 0.05 * u
        } else if e < 0.52 {
            let u = (e - 0.12) / 0.4
            lift += sin(u * Double.pi) * height
            let stretch = 0.06 * sin(u * Double.pi) * (height / 0.17)
            scaleY *= 1 + stretch
            scaleX *= 1 - stretch * 0.5
        } else {
            let u = (e - 0.52) / 0.28
            let squash = sin(u * Double.pi) * 0.09 * (1 - u)
            scaleY *= 1 - squash
            scaleX *= 1 + squash * 0.6
        }
    }
}

// MARK: - Little weather touches around the animal

/// Small things drawn over the animal's disc: rain drops, breath puffs in the cold, heat waves, wind lines.
enum ReactionPainter {
    static func paint(_ reaction: AnimalReaction, in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let s = Double(min(size.width, size.height))
        guard s > 4 else { return }
        var ctx = context
        ctx.clip(to: Path(ellipseIn: CGRect(x: 0, y: 0, width: s, height: s)))
        switch reaction {
        case .rainy:
            let drop = Color(hex: 0x3C8DD6)
            for i in 0..<4 {
                let speed = 0.55 + WatchMotion.seeded(i, 81) * 0.35          // sizes per second
                let span = 1.2
                let fall = (WatchMotion.seeded(i, 82) * span + t * speed).truncatingRemainder(dividingBy: span) - 0.1
                let x = (0.15 + WatchMotion.seeded(i, 83) * 0.7) * s
                let y = fall * s
                var line = Path()
                line.move(to: CGPoint(x: x, y: y))
                line.addLine(to: CGPoint(x: x - s * 0.015, y: y + s * 0.07))
                ctx.stroke(line, with: .color(drop.opacity(0.75)), style: StrokeStyle(lineWidth: max(1, s * 0.018), lineCap: .round))
            }
            // A ripple at the feet.
            let u = (t / 1.3).truncatingRemainder(dividingBy: 1)
            let w = s * (0.15 + u * 0.35)
            let ripple = Path(ellipseIn: CGRect(x: s * 0.5 - w / 2, y: s * 0.86 - w * 0.09, width: w, height: w * 0.18))
            ctx.stroke(ripple, with: .color(drop.opacity(0.5 * (1 - u))), lineWidth: 1)
        case .cold, .snowy:
            // Little breath clouds drifting up from the face.
            for i in 0..<2 {
                let period = 2.6
                let u = ((t + Double(i) * period / 2) / period).truncatingRemainder(dividingBy: 1)
                guard u < 0.75 else { continue }
                let k = u / 0.75
                let r = s * (0.03 + k * 0.06)
                let x = s * (0.64 + k * 0.16)
                let y = s * (0.42 - k * 0.2)
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(0.75 * (1 - k))))
            }
            if reaction == .snowy {
                for i in 0..<3 {
                    let speed = 0.12 + WatchMotion.seeded(i, 84) * 0.08
                    let fall = (WatchMotion.seeded(i, 85) + t * speed).truncatingRemainder(dividingBy: 1)
                    let x = s * (0.15 + WatchMotion.seeded(i, 86) * 0.7) + sin(t * 1.4 + Double(i)) * s * 0.03
                    let r = s * 0.022
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: fall * s - r, width: r * 2, height: r * 2)),
                             with: .color(.white.opacity(0.95)))
                }
            }
        case .hot:
            // Wavy heat lines rising above the head.
            let heat = Color(hex: 0xFF8A3D)
            for i in 0..<3 {
                let u = ((t * 0.45 + Double(i) / 3)).truncatingRemainder(dividingBy: 1)
                let x = s * (0.3 + Double(i) * 0.2)
                let top = s * (0.3 - u * 0.22)
                var wave = Path()
                wave.move(to: CGPoint(x: x, y: top + s * 0.12))
                wave.addCurve(to: CGPoint(x: x, y: top),
                              control1: CGPoint(x: x + s * 0.04, y: top + s * 0.08),
                              control2: CGPoint(x: x - s * 0.04, y: top + s * 0.04))
                ctx.stroke(wave, with: .color(heat.opacity(0.6 * WatchMotion.bump(u))),
                           style: StrokeStyle(lineWidth: max(1, s * 0.02), lineCap: .round))
            }
        case .windy:
            for i in 0..<3 {
                let speed = 0.7 + WatchMotion.seeded(i, 87) * 0.4
                let u = (WatchMotion.seeded(i, 88) + t * speed * 0.5).truncatingRemainder(dividingBy: 1)
                let x = (u * 1.4 - 0.3) * s
                let y = s * (0.25 + Double(i) * 0.22)
                var streak = Path()
                streak.move(to: CGPoint(x: x, y: y))
                streak.addQuadCurve(to: CGPoint(x: x + s * 0.28, y: y - s * 0.03),
                                    control: CGPoint(x: x + s * 0.14, y: y + s * 0.04))
                ctx.stroke(streak, with: .color(.white.opacity(0.8 * WatchMotion.bump(u))),
                           style: StrokeStyle(lineWidth: max(1, s * 0.018), lineCap: .round))
            }
        case .calm, .stormy:
            break
        }
    }
}

// MARK: - Small modifiers

/// Numbers roll to their new value (fade under Reduce Motion).
struct NumberChange: ViewModifier {
    var value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let transition: ContentTransition = reduceMotion ? .opacity : .numericText(value: value)
        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.3) : .smooth(duration: 0.5)
        return content
            .contentTransition(transition)
            .animation(animation, value: value)
    }
}

/// Weather symbols swap with a soft replace (fade under Reduce Motion).
struct SymbolChange: ViewModifier {
    var symbol: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let transition: ContentTransition = reduceMotion ? .opacity : .symbolEffect(.replace)
        return content
            .contentTransition(transition)
            .animation(.easeInOut(duration: 0.4), value: symbol)
    }
}

/// Cards shrink and fade a little as the Digital Crown scrolls them to the edge of the screen
/// (only a fade under Reduce Motion).
struct CrownScrollEffect: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let still = reduceMotion
        return content.scrollTransition(.interactive, axis: .vertical) { effect, phase in
            effect
                .scaleEffect(still || phase.isIdentity ? 1 : 0.93)
                .opacity(phase.isIdentity ? 1 : 0.8)
        }
    }
}

/// A tap handler that is only there when asked for, so a picture inside a link still opens the link.
struct TapToBounce: ViewModifier {
    var enabled: Bool
    var action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .contentShape(Circle())
                .onTapGesture(perform: action)
        } else {
            content
        }
    }
}
