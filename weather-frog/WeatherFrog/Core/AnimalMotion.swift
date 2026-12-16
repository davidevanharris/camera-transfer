import Foundation

/// How an animal moves: each kind has its own manner, each kind of weather changes it,
/// and every individual animal differs a little in timing, size of movement and direction.
/// Everything is gentle and slow on purpose, but large enough to notice at a glance. Distances are in points for a 150-point animal.
enum AnimalMotion {
    /// Where the illustration sits at one moment, relative to standing still on its feet.
    struct Pose: Equatable {
        var dx: Double = 0
        var dy: Double = 0
        /// Degrees, turning about the feet.
        var rotation: Double = 0
        var scaleX: Double = 1
        var scaleY: Double = 1
    }

    /// A kind's own manner of moving.
    struct Manner: Equatable {
        /// Rise and fall.
        var bob: Double
        /// Rocking from side to side, in degrees.
        var sway: Double
        /// Breathing: how much the body swells.
        var breathe: Double
        /// Slow drifting left and right.
        var drift: Double
        /// Seconds for one full cycle.
        var period: Double
        /// A small hop every this many cycles (0 = never).
        var hopEvery: Double = 0
        var hopHeight: Double = 0
    }

    /// What a kind of weather does to the manner.
    struct Weather: Equatable {
        var bob: Double = 1
        var sway: Double = 1
        var breathe: Double = 1
        var drift: Double = 1
        var period: Double = 1
        var hop: Double = 1
        /// A steady lean, in degrees (into the wind, or peering into fog).
        var lean: Double = 0
        /// A quick small tremble, in points.
        var shiver: Double = 0
        /// A second, uneven rocking on top of the first, as gusts do.
        var gust: Double = 0
        /// Hunkering down: how much shorter the animal makes itself.
        var crouch: Double = 0
    }

    static func manner(for kind: String) -> Manner {
        switch kind {
        case "Glass frog": return Manner(bob: 3.0, sway: 1.02, breathe: 0.033, drift: 0.0, period: 2.8, hopEvery: 4, hopHeight: 9.8)
        case "Sloth": return Manner(bob: 2.0, sway: 3.06, breathe: 0.018, drift: 0.9, period: 7.5)
        case "Koala": return Manner(bob: 2.4, sway: 2.38, breathe: 0.024, drift: 0.0, period: 5.2)
        case "Panda": return Manner(bob: 2.0, sway: 4.08, breathe: 0.027, drift: 1.44, period: 4.6)
        case "Capybara": return Manner(bob: 1.2, sway: 0.68, breathe: 0.039, drift: 0.0, period: 5.6)
        case "Bat": return Manner(bob: 6.4, sway: 2.04, breathe: 0.015, drift: 4.32, period: 3.4)
        case "Snake": return Manner(bob: 1.6, sway: 3.4, breathe: 0.012, drift: 3.6, period: 4.2)
        default: return Manner(bob: 3.6, sway: 1.7, breathe: 0.03, drift: 1.08, period: 3.2, hopEvery: 5, hopHeight: 8.4)
        }
    }

    static func weather(for mood: FrogMood) -> Weather {
        switch mood {
        case .sunny: return Weather(bob: 0.8, sway: 0.9, period: 1.2)
        case .clearNight: return Weather(bob: 0.5, sway: 0.6, breathe: 1.5, period: 1.6, hop: 0)
        case .cloudy: return Weather(bob: 0.7, sway: 0.7, period: 1.1, hop: 0.5)
        case .foggy: return Weather(bob: 0.6, sway: 0.5, drift: 1.6, period: 1.5, hop: 0, lean: 2)
        case .rainy: return Weather(bob: 1.5, sway: 1.1, period: 0.85, hop: 1.4)
        case .stormy: return Weather(bob: 0.4, sway: 0.4, breathe: 1.3, period: 0.9, hop: 0, shiver: 0.5, crouch: 0.03)
        case .snowy: return Weather(bob: 1.2, sway: 1.3, period: 1.0, hop: 0.8)
        case .windy: return Weather(bob: 0.8, sway: 1.5, drift: 1.4, period: 0.9, hop: 0.4, lean: 3, gust: 0.55)
        case .hot: return Weather(bob: 0.3, sway: 0.5, breathe: 1.9, period: 1.7, hop: 0)
        case .cold: return Weather(bob: 0.6, sway: 0.5, breathe: 1.1, period: 1.0, hop: 0.3, shiver: 0.9, crouch: 0.015)
        }
    }

    /// Three steady numbers per animal, each from 0 up to 1, so every individual differs and always the same way.
    static func traits(for id: String) -> (Double, Double, Double) {
        var hash: UInt32 = 2_166_136_261
        for unit in id.unicodeScalars {
            hash = (hash ^ unit.value) &* 16_777_619
        }
        let a = Double(hash & 0xFF) / 256
        let b = Double((hash >> 8) & 0xFF) / 256
        let c = Double((hash >> 16) & 0xFF) / 256
        return (a, b, c)
    }

    /// The pose at `time` seconds. `time` already includes the person's speed setting.
    static func pose(kind: String, id: String, mood: FrogMood, time: Double) -> Pose {
        let m = manner(for: kind)
        let w = weather(for: mood)
        let (a, b, c) = traits(for: id)
        let phase = a * 2 * Double.pi
        let rate = 0.88 + 0.24 * b
        let size = 0.88 + 0.24 * c
        let direction: Double = a < 0.5 ? 1 : -1

        let period = m.period * w.period / rate
        let angle = 2 * Double.pi * time / period + phase

        var pose = Pose()
        pose.dy = -m.bob * w.bob * size * (0.5 - 0.5 * cos(angle))
        pose.rotation = direction * m.sway * w.sway * size * sin(angle)
            + w.lean
            + w.gust * m.sway * sin(angle * 2.7 + 1)
        let swell = m.breathe * w.breathe * size * sin(angle + Double.pi / 3)
        pose.scaleY = 1 + swell - w.crouch
        pose.scaleX = 1 - swell * 0.5 + w.crouch * 0.5
        pose.dx = m.drift * w.drift * size * sin(angle * 0.5 + phase)
            + w.shiver * sin(2 * Double.pi * time * 7 + phase)

        if m.hopEvery > 0, w.hop > 0 {
            let cycle = (time / (period * m.hopEvery) + a).truncatingRemainder(dividingBy: 1)
            let length = 0.12
            if cycle < length {
                pose.dy -= m.hopHeight * w.hop * size * sin(Double.pi * cycle / length)
            }
        }
        return pose
    }
}
