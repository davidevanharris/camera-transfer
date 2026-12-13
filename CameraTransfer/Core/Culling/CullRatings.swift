import Foundation

/// The star rating and Favorite a kept frame should carry in Photos.
struct CullPhotoMark: Equatable, Sendable {
    var stars: Int
    var favorite: Bool
}

/// Ratings when applying picks: the best kept frame of each burst gets 5 stars and Favorite, the other
/// kept frames 4 stars. Rejected and undecided frames get nothing. Existing higher ratings and existing
/// Favorites are never lowered or cleared.
enum CullRatingPlanner {
    static let bestStars = 5
    static let otherStars = 4

    /// Marks for the kept frames of each burst; the best kept frame is the one with the highest score.
    static func marks(bursts: [[CullContentID]],
                      scores: [CullContentID: Double],
                      decisions: [CullContentID: CullDecision]) -> [CullContentID: CullPhotoMark] {
        var result: [CullContentID: CullPhotoMark] = [:]
        for frames in bursts {
            let kept = frames.filter { decisions[$0] == .keep }
            guard !kept.isEmpty else { continue }
            let best = kept.max { lhs, rhs in
                let l = scores[lhs] ?? -.infinity
                let r = scores[rhs] ?? -.infinity
                return l != r ? l < r : lhs > rhs
            }
            for id in kept {
                result[id] = id == best ? CullPhotoMark(stars: bestStars, favorite: true)
                    : CullPhotoMark(stars: otherStars, favorite: false)
            }
        }
        return result
    }

    struct Change: Equatable, Sendable {
        /// New star rating, nil to leave it.
        var stars: Int?
        /// Set Favorite (never cleared).
        var favorite: Bool
    }

    /// What to change on one asset, nil when nothing. `canRate` is false before iOS 27 (no rating API).
    static func change(existingStars: Int, existingFavorite: Bool, target: CullPhotoMark, canRate: Bool) -> Change? {
        let stars = canRate && target.stars > existingStars ? target.stars : nil
        let favorite = target.favorite && !existingFavorite
        guard stars != nil || favorite else { return nil }
        return Change(stars: stars, favorite: favorite)
    }
}

/// What "Apply" will do with ratings, said before it happens ("12 photos become Favorites and get
/// 5 stars; 30 get 4 stars."). Counts are per photo (a RAW + JPEG shot is one photo).
enum CullApplyPreview {
    struct Counts: Equatable, Sendable {
        var favorites = 0
        var fiveStars = 0
        var fourStars = 0
    }

    static func counts(_ marks: [CullContentID: CullPhotoMark]) -> Counts {
        var counts = Counts()
        for mark in marks.values {
            if mark.favorite { counts.favorites += 1 }
            if mark.stars >= CullRatingPlanner.bestStars { counts.fiveStars += 1 } else if mark.stars > 0 { counts.fourStars += 1 }
        }
        return counts
    }

    /// One plain sentence. `rate` is the "Favorites and stars" switch; `canRate` is false before iOS 27.
    static func line(_ counts: Counts, rate: Bool, canRate: Bool) -> String {
        guard rate else { return "No Favorites or star ratings will be set." }
        guard counts.favorites + counts.fiveStars + counts.fourStars > 0 else {
            return "No kept photos yet, so no Favorites or star ratings will be set."
        }
        var parts: [String] = []
        if counts.favorites > 0 {
            let noun = counts.favorites == 1 ? "1 photo (the best of its burst) will become a Favorite"
                : "\(counts.favorites) photos (the best of each burst) will become Favorites"
            parts.append(canRate ? noun + " and get 5 stars" : noun)
        }
        if canRate && counts.fourStars > 0 {
            parts.append("\(counts.fourStars) other kept \(counts.fourStars == 1 ? "photo gets" : "photos get") 4 stars")
        }
        var text = parts.joined(separator: "; ") + "."
        if canRate { text += " Higher ratings and existing Favorites are kept." }
        return text
    }
}
