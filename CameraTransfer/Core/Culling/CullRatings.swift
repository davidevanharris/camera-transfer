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
