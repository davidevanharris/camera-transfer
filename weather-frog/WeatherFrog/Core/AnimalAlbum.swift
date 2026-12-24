import Foundation

/// The Animal album and the secret spot map: the words and the small rules behind them.
/// The album shows every animal (the ones that have visited with picture and both names, the others as grey shapes
/// with the wild place they live in) and every wild place with four dots, one for each secret spot found there.
/// Everything is kept on the device only. Nothing is counted or scored, and nothing is ever taken away.
/// The web app has the same words and rules in web/js/album.js.
enum AnimalAlbum {
    /// Where the secret spots found so far are kept (UserDefaults): landscape id to spot numbers.
    static let spotsKey = "albumSpots"
    /// Every wild place has four secret spots.
    static let spotCount = 4

    static let title = "Animal album"
    static let intro = "Every animal that visits is kept here. The album stays on this device."
    static let animalsHeading = "Animals"
    static let unmet = "Not met yet"
    static let mapHeading = "Secret spot map"
    static let mapIntro = "Each wild place has four secret spots. A dot fills in when you find one."
    static let noneFound = "Four secret spots are hiding here."

    /// "Lives in: Cloud forest, Ecuador": the line under an animal that has not visited yet.
    static func livesIn(_ landscape: Landscape?) -> String {
        "Lives in: \(landscape?.title ?? "")"
    }

    /// The wild place an animal lives in.
    static func home(of animal: Animal, in landscapes: [Landscape] = AnimalLibrary.landscapes) -> Landscape? {
        landscapes.first { $0.id == animal.landscape }
    }

    /// A saved list with unknown places dropped, and only real spot numbers, once each, in order.
    static func cleaned(_ saved: [String: [Int]], landscapes: [Landscape] = AnimalLibrary.landscapes) -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        for land in landscapes {
            let kept = Set((saved[land.id] ?? []).filter { $0 >= 0 && $0 < spotCount }).sorted()
            if !kept.isEmpty { result[land.id] = kept }
        }
        return result
    }

    /// The saved list with these spots added for one wild place. Spots are only ever added.
    static func adding(_ found: [Int], landscape: String, to saved: [String: [Int]],
                       landscapes: [Landscape] = AnimalLibrary.landscapes) -> [String: [Int]] {
        guard landscapes.contains(where: { $0.id == landscape }) else { return saved }
        let merged = Set(saved[landscape] ?? []).union(found.filter { $0 >= 0 && $0 < spotCount }).sorted()
        guard !merged.isEmpty, merged != saved[landscape] else { return saved }
        var result = saved
        result[landscape] = merged
        return result
    }

    /// Four dots for a wild place, left to right as the spots sit in the picture: true where the spot was found.
    static func dots(for landscape: Landscape, in saved: [String: [Int]]) -> [Bool] {
        let found = Set(saved[landscape.id] ?? [])
        return (0..<spotCount).map { found.contains($0) }
    }

    /// The words under a wild place: the spots found there by name, never a number.
    static func foundLine(for landscape: Landscape, in saved: [String: [Int]]) -> String {
        let found = Set(saved[landscape.id] ?? [])
        let names = landscape.spots.enumerated().filter { found.contains($0.offset) }.map { $0.element.name }
        return names.isEmpty ? noneFound : "Found: \(names.joined(separator: ", "))."
    }

    /// One animal and the wild place it lives in.
    struct Page: Identifiable, Equatable {
        var animal: Animal
        var landscape: Landscape
        var id: String { animal.id }
    }

    /// Every animal with its wild place, in the album's order: place by place, as the places list them.
    static func pages(landscapes: [Landscape] = AnimalLibrary.landscapes, library: [Animal] = AnimalLibrary.all) -> [Page] {
        var result: [Page] = []
        for land in landscapes {
            for animal in AnimalLibrary.members(of: land, in: library) where !result.contains(where: { $0.id == animal.id }) {
                result.append(Page(animal: animal, landscape: land))
            }
        }
        return result
    }

    // MARK: Keeping it on the device

    static func load(from defaults: UserDefaults, landscapes: [Landscape] = AnimalLibrary.landscapes) -> [String: [Int]] {
        guard let data = defaults.data(forKey: spotsKey),
              let saved = try? JSONDecoder().decode([String: [Int]].self, from: data) else { return [:] }
        return cleaned(saved, landscapes: landscapes)
    }

    static func save(_ spots: [String: [Int]], to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(spots) {
            defaults.set(data, forKey: spotsKey)
        }
    }
}
