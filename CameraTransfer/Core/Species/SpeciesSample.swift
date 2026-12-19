import Foundation

/// Screenshot mode only (sample data, no model in the build): canned species lines, so screenshots and interaction
/// tests can cover the wording. Never used when a model is in the bundle.
enum SpeciesSample {
    static let animalLines = [
        "Probably a great blue heron (Ardea herodias)",
        "Possibly a bird of the genus Larus",
        "Probably a red fox (Vulpes vulpes)",
        "Possibly a member of the family Anatidae",
        "Species unclear"
    ]
    static let plantLines = [
        "Possibly a plant of the genus Rosa",
        "Probably a plant of the genus Lupinus",
        "Species unclear"
    ]
    static let birdLines = ["Probably a great blue heron (Ardea herodias)", "Possibly a bird of the genus Larus"]
    static let mammalLines = ["Probably a red fox (Vulpes vulpes)", "Possibly a mammal of the genus Canis"]

    /// A stable pick from `seed` (the same burst always shows the same line).
    static func line(kind: SubjectKind, wildlife: WildlifeKind?, seed: String) -> String {
        let number = seed.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF }
        let lines: [String]
        switch (kind, wildlife) {
        case (.plant, _): lines = plantLines
        case (_, .bird?): lines = birdLines
        case (_, .mammal?): lines = mammalLines
        default: lines = animalLines
        }
        return lines[number % lines.count]
    }
}
