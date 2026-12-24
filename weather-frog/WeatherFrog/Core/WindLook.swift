import Foundation

/// Wind you can see: the Wind tile says what to look for outside (the Beaufort scale, in our own words) and
/// which way the wind is blowing, with an arrow. The same words as the web app (web/js/wind-you-can-see.js).
/// At high speeds the words say only what is seen. They never tell anyone what to do.
enum WindLook {
    /// The lowest whole speed of Beaufort levels 1 to 11, as the number the tile shows (rounded), in each unit
    /// system. Level 0 is anything below the first number.
    static let startsMph = [1, 4, 8, 13, 19, 25, 32, 39, 47, 55, 64]
    static let startsKmh = [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103]

    /// What to look for at each level, 0 (calm) to 11 (the strongest winds).
    static let looks = [
        "Smoke goes straight up and leaves stay still",
        "Smoke drifts sideways and leaves stay still",
        "Leaves rustle and you feel it on your face",
        "Leaves and small twigs keep moving and a light flag flies out",
        "Small branches move and loose paper lifts off the ground",
        "Small trees sway and little waves form on ponds",
        "Big branches move and wires overhead whistle",
        "Whole trees sway back and forth",
        "Twigs snap off trees",
        "Branches break off trees",
        "Some trees are blown over",
        "Many trees are blown over",
    ]

    /// The Beaufort level (0 to 11) for a wind speed in the app's units: mph for imperial, km/h for metric.
    /// It uses the rounded number, so the words always match the number on the tile.
    static func level(_ speed: Double, units: Units) -> Int {
        guard speed.isFinite else { return 0 }
        let shown = Int(max(0, speed).rounded())
        let starts = units == .imperial ? startsMph : startsKmh
        return starts.filter { shown >= $0 }.count
    }

    /// "Small trees sway and little waves form on ponds"
    static func look(_ speed: Double, units: Units) -> String {
        looks[level(speed, units: units)]
    }

    /// An arrow that points the way the wind is going: wind from the west blows toward the east, so it points right.
    static func arrow(_ degrees: Double) -> String {
        let arrows = ["north": "↓", "northeast": "↙", "east": "←", "southeast": "↖",
                      "south": "↑", "southwest": "↗", "west": "→", "northwest": "↘"]
        return arrows[Fmt.compassWord(degrees)] ?? ""
    }

    /// "→ Blowing from the west"
    static func from(_ degrees: Double) -> String {
        "\(arrow(degrees)) Blowing from the \(Fmt.compassWord(degrees))"
    }

    /// The whole note under the number on the Wind tile:
    /// "Leaves rustle and you feel it on your face. → Blowing from the west. Gusts 14 mph."
    /// Still air (level 0) is not blowing from anywhere, so the direction is left out then.
    static func note(speed: Double, direction: Double, gusts: Double, units: Units) -> String {
        let step = level(speed, units: units)
        var parts = [looks[step] + "."]
        if step > 0, direction.isFinite { parts.append(from(direction) + ".") }
        if gusts.isFinite { parts.append("Gusts \(Int(gusts.rounded())) \(units.windLabel).") }
        return parts.joined(separator: " ")
    }

    /// The credit Open-Meteo asks for with its air quality numbers, in the same words everywhere the app lists its data.
    static let camsCredit = "Air quality: CAMS (Copernicus Atmosphere Monitoring Service)."
}
