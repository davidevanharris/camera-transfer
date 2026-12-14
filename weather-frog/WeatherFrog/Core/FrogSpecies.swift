import SwiftUI

/// The frogs that star in the app: real Central American species, drawn as simple cartoons.
struct FrogSpecies: Identifiable, Equatable {
    enum Pattern { case plain, spots, blotches, stripes, hourglass }
    enum Pupil { case round, vertical, horizontal }

    let id: String
    let common: String
    let latin: String
    let skin: Color
    let legs: Color
    let belly: Color
    let toes: Color
    let iris: Color
    let mark: Color
    let flank: [Color]
    let pattern: Pattern
    let pupil: Pupil
    let mouth: Color

    static let all: [FrogSpecies] = [
        FrogSpecies(id: "red-eyed", common: "Red-eyed tree frog", latin: "Agalychnis callidryas",
                    skin: Color(hex: 0x5CBF40), legs: Color(hex: 0x3F9C36), belly: Color(hex: 0xFBF4D6),
                    toes: Color(hex: 0xFF8C26), iris: Color(hex: 0xD91A1A), mark: .clear,
                    flank: [Color(hex: 0x3358D9), Color(hex: 0xFAE066)], pattern: .plain, pupil: .vertical,
                    mouth: Color(hex: 0x256B22)),
        FrogSpecies(id: "strawberry", common: "Strawberry poison frog", latin: "Oophaga pumilio",
                    skin: Color(hex: 0xE02420), legs: Color(hex: 0x3350BF), belly: Color(hex: 0xF25A4D),
                    toes: Color(hex: 0x7A8FE8), iris: Color(hex: 0x2A1D1A), mark: Color(hex: 0x1A1414),
                    flank: [], pattern: .spots, pupil: .round, mouth: Color(hex: 0x7D0F0D)),
        FrogSpecies(id: "green-black", common: "Green-and-black poison frog", latin: "Dendrobates auratus",
                    skin: Color(hex: 0x4DD99A), legs: Color(hex: 0x1A1A1A), belly: Color(hex: 0x7BE8B8),
                    toes: Color(hex: 0x4DD99A), iris: Color(hex: 0x2A1D1A), mark: Color(hex: 0x141414),
                    flank: [], pattern: .blotches, pupil: .round, mouth: Color(hex: 0x0F5C3C)),
        FrogSpecies(id: "golden", common: "Panamanian golden frog", latin: "Atelopus zeteki",
                    skin: Color(hex: 0xFBCC1A), legs: Color(hex: 0xEAB30D), belly: Color(hex: 0xFDE98A),
                    toes: Color(hex: 0xD99A00), iris: Color(hex: 0xB9A933), mark: Color(hex: 0x1A1A1A),
                    flank: [], pattern: .blotches, pupil: .horizontal, mouth: Color(hex: 0x8A6400)),
        FrogSpecies(id: "glass", common: "Fleischmann's glass frog", latin: "Hyalinobatrachium fleischmanni",
                    skin: Color(hex: 0xA8DB5C), legs: Color(hex: 0xBFE680), belly: Color(hex: 0xEEF7E0),
                    toes: Color(hex: 0xD4E86B), iris: Color(hex: 0xE6BF40), mark: Color(hex: 0xF2F08C),
                    flank: [], pattern: .spots, pupil: .horizontal, mouth: Color(hex: 0x5C8A26)),
        FrogSpecies(id: "blue-sided", common: "Blue-sided leaf frog", latin: "Agalychnis annae",
                    skin: Color(hex: 0x4DB359), legs: Color(hex: 0x6680D9), belly: Color(hex: 0xFBE6C4),
                    toes: Color(hex: 0xFFA833), iris: Color(hex: 0xFBB31A), mark: .clear,
                    flank: [Color(hex: 0x5966D9), Color(hex: 0x8C73D9)], pattern: .plain, pupil: .vertical,
                    mouth: Color(hex: 0x1F6B2C)),
        FrogSpecies(id: "hourglass", common: "Hourglass tree frog", latin: "Dendropsophus ebraccatus",
                    skin: Color(hex: 0xF7D95A), legs: Color(hex: 0xF2C240), belly: Color(hex: 0xFDF3B8),
                    toes: Color(hex: 0xF29A33), iris: Color(hex: 0xB37333), mark: Color(hex: 0x804D26),
                    flank: [], pattern: .hourglass, pupil: .horizontal, mouth: Color(hex: 0x6B3D14)),
        FrogSpecies(id: "golfodulcean", common: "Golfodulcean poison frog", latin: "Phyllobates vittatus",
                    skin: Color(hex: 0x1C1C21), legs: Color(hex: 0x33A6A6), belly: Color(hex: 0x40737D),
                    toes: Color(hex: 0x7AD9D4), iris: Color(hex: 0x2A1D1A), mark: Color(hex: 0xFB801A),
                    flank: [], pattern: .stripes, pupil: .round, mouth: Color(hex: 0xC9C9D1)),
    ]

    /// The frog of the day: changes at local midnight and cycles through every species.
    static func daily(on date: Date, calendar: Calendar = .current) -> FrogSpecies {
        let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return all[day % all.count]
    }

    static func named(_ id: String) -> FrogSpecies? {
        all.first { $0.id == id }
    }

    func next() -> FrogSpecies {
        let index = FrogSpecies.all.firstIndex(of: self) ?? 0
        return FrogSpecies.all[(index + 1) % FrogSpecies.all.count]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
