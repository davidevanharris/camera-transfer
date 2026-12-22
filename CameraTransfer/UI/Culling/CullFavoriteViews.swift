import SwiftUI
import UIKit

/// The heart on a frame: one tap favourites (and keeps) it, another tap removes the Favorite.
/// Apple Photos sources change the real Favorite right away; card shots become Favorites when imported.
struct CullHeartButton: View {
    let model: CullSessionModel
    let id: CullContentID
    var size: CGFloat = 44

    var body: some View {
        let on = model.isFavorite(id)
        Button {
            model.toggleFavorite(id)
            CullHeartFeedback.tapped(on: !on)
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(on ? Color.pink : Color.white)
                .frame(width: size, height: size)
                .overPhotoBackground(Circle())
                // A smaller circle (3- and 4-pane compare) still takes a 44 pt touch.
                .frame(width: max(size, 44), height: max(size, 44))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Remove Favorite" : "Favorite")
        .accessibilityHint(model.sourceKind == .photos ? "Changes the Favorite in Apple Photos. Favoriting also keeps the photo."
                                                       : "The photo becomes a Favorite when it is imported. Favoriting also keeps it.")
    }
}

/// "Favorite" / "Remove Favorite" for context menus.
struct CullFavoriteMenuButton: View {
    let model: CullSessionModel
    let id: CullContentID

    var body: some View {
        let on = model.isFavorite(id)
        Button {
            model.toggleFavorite(id)
            CullHeartFeedback.tapped(on: !on)
        } label: {
            Label(on ? "Remove Favorite" : "Favorite", systemImage: on ? "heart.slash" : "heart")
        }
    }
}

/// Small filled heart for thumbnails of favourite shots.
struct CullHeartBadge: View {
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.pink)
            .padding(2)
            .background(.black.opacity(0.55), in: Circle())
            .accessibilityLabel("Favorite")
    }
}

enum CullHeartFeedback {
    @MainActor
    static func tapped(on: Bool) {
        // A decision haptic (design spec v2: five kinds).
        CullHaptics.favorite(on: on)
    }
}
