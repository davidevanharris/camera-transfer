import Foundation

/// Which day's scene the Forecast screen shows.
/// Days take turns: on one day the animals come from the home nearest to the place on screen, on the next from a
/// home somewhere else in the world. Testing mode can ask for one animal instead.
/// The answer is always a day number, because the picture, the cards and the web scene all work from a day number.
enum SceneDay {
    /// Roughly where each home in landscapes.json is: latitude and longitude in degrees.
    static let homes: [String: (lat: Double, lon: Double)] = [
        "choco": (0.0, -78.8), "escudo": (9.1, -81.55), "atlantic": (-15.0, -39.5), "eucalypt": (-31.0, 152.0),
        "sichuan": (31.0, 103.5), "qinling": (33.7, 107.8), "himalaya": (27.5, 89.0), "patagonia": (-42.0, -68.0),
        "moleques": (-27.85, -48.43), "caribbean": (9.7, -83.0), "thai": (14.4, 101.4), "wettropics": (-17.3, 145.6),
        "antigua": (17.16, -61.73), "roundisland": (-19.85, 57.79), "sfpeninsula": (37.5, -122.4), "panama": (8.67, -80.6),
        "costarica": (9.9, -83.9), "golfodulce": (8.6, -83.3), "palmyra": (5.88, -162.08), "hawaii": (19.6, -155.5),
    ]

    /// Distance over the ground between two points, in kilometres.
    static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r = Double.pi / 180, dLat = (bLat - aLat) * r, dLon = (bLon - aLon) * r
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(aLat * r) * cos(bLat * r) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6371 * asin(min(1, sqrt(max(0, h))))
    }

    /// Index in landscapes.json of the home nearest to a place, or nil when that cannot be told.
    static func nearestIndex(latitude: Double, longitude: Double, in landscapes: [Landscape] = AnimalLibrary.landscapes) -> Int? {
        guard latitude.isFinite, longitude.isFinite else { return nil }
        var best: Int?, bestKm = Double.infinity
        for (i, land) in landscapes.enumerated() {
            guard let home = homes[land.id] else { continue }
            let km = distance(latitude, longitude, home.lat, home.lon)
            if km < bestKm { bestKm = km; best = i }
        }
        return best
    }

    /// True on the days that show the nearest home (every second day).
    static func isNearbyDay(_ real: Int) -> Bool { DailyScene.positiveModulo(real, 2) == 0 }

    /// The day number whose scene is shown on `real` for a place. With `animal`, a day on which that animal comes first.
    static func day(real: Int, latitude: Double?, longitude: Double?, animal: String? = nil,
                    in landscapes: [Landscape] = AnimalLibrary.landscapes) -> Int {
        let perm = DailyScene.perm
        guard real >= 0, !perm.isEmpty else { return real }
        if let animal, let index = landscapes.firstIndex(where: { $0.animals.contains(animal) }),
           let pos = perm.firstIndex(of: index), let member = landscapes[index].animals.firstIndex(of: animal) {
            // The animals of a home take turns every 20 days: the first turn from now on that starts with this one.
            let n = landscapes[index].animals.count
            var q = real / perm.count
            while DailyScene.positiveModulo(q, n) != member { q += 1 }
            return q * perm.count + pos
        }
        guard let latitude, let longitude, let near = nearestIndex(latitude: latitude, longitude: longitude, in: landscapes),
              let nearPos = perm.firstIndex(of: near) else { return real }
        let turn = real / 2
        if isNearbyDay(real) { return turn * perm.count + nearPos }
        // The other homes, one after another in their usual order.
        let others = perm.indices.filter { $0 != nearPos }
        guard !others.isEmpty else { return real }
        return turn * perm.count + others[turn % others.count]
    }
}
