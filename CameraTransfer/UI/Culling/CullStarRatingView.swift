import SwiftUI

/// Five stars to tap, as in Apple Photos: tapping a star rates the photo that many stars, tapping the star it is
/// already rated clears the rating. Filled stars against outlined ones (never colour alone); one adjustable
/// element for VoiceOver ("Rating, 3 stars"; swipe up or down to change).
struct CullStarRatingView: View {
    let stars: Int
    /// Over the photo (white on the dark backing) instead of on the screen's background.
    var onPhoto = false
    /// Width of each star's tap area (its height is 44 points).
    var starWidth: CGFloat = 32
    let onSet: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...CullStarRating.maximum, id: \.self) { star in
                Button {
                    onSet(CullStarRating.afterTap(current: stars, tapped: star))
                } label: {
                    Image(systemName: star <= stars ? "star.fill" : "star")
                        .font(.body.weight(.medium))
                        .foregroundStyle(star <= stars ? (onPhoto ? Color.white : Color.primary)
                                         : (onPhoto ? Color.white.opacity(0.7) : Color.secondary))
                        .frame(width: starWidth, height: HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(CullStarRating.spoken(star))
            }
        }
        .padding(.horizontal, onPhoto ? 4 : 0)
        .background {
            if onPhoto { Capsule().fill(.black.opacity(0.45)) }
        }
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(CullStarRating.spoken(stars))
        .accessibilityHint("Swipe up or down to change the stars.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSet(CullStarRating.clamp(stars + 1))
            case .decrement: onSet(CullStarRating.clamp(stars - 1))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("cull.rating")
    }
}
