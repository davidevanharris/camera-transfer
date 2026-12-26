import SwiftUI
import UIKit

/// Screenshot mode (`-SampleScreen nearby-photos` and `nearby-viewer`): Photos Near This One on made-up
/// items with generated pictures (`SampleImages`). Nothing is read from or written to Photos; the heart
/// changes only these sample values.
@MainActor
final class NearbySampleLibrary: NearbyPhotosLibrary {
    static let count = 36
    static let targetIndex = 16
    static func identifier(_ index: Int) -> String { "sample-nearby-\(index)" }
    static var target: String { identifier(targetIndex) }

    private var items: [String: NearbyItemInfo] = [:]
    private var order: [String] = []
    private var handler: (@MainActor () -> Void)?

    init() {
        // A made-up afternoon: a photo every few minutes, a short burst, two videos and some Favorites.
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        for index in 0..<Self.count {
            let id = Self.identifier(index)
            order.append(id)
            var info = NearbyItemInfo()
            info.date = base.addingTimeInterval(Double(index) * 190)
            info.modified = info.date
            info.isFavorite = [3, 9, 16, 22, 30].contains(index)
            info.isBurst = (12...14).contains(index)
            if index == 7 || index == 25 {
                info.isVideo = true
                info.duration = index == 7 ? 15 : 74
            }
            items[id] = info
        }
    }

    func identifiers(around identifier: String) async -> [String]? {
        items[identifier] == nil ? nil : order
    }

    func info(for identifiers: [String]) -> [String: NearbyItemInfo] {
        items.filter { identifiers.contains($0.key) }
    }

    private func index(_ identifier: String) -> Int {
        order.firstIndex(of: identifier) ?? 0
    }

    func thumbnail(_ identifier: String, side: CGFloat) async -> UIImage? {
        SampleImages.image(index: index(identifier), size: CGSize(width: side * 1.5, height: side))
    }

    func fullImage(_ identifier: String, maxPixelSize: Int) async -> NearbyFullImage {
        let image = SampleImages.image(index: index(identifier), size: CGSize(width: 1800, height: 1200))
        // One item stands for a photo whose original is only in iCloud (a small preview and a note).
        if index(identifier) == Self.targetIndex + 2 {
            return NearbyFullImage(image: image, note: NearbyImageNote.smallPreview)
        }
        return NearbyFullImage(image: image)
    }

    func setFavorite(_ value: Bool, identifier: String) async throws {
        items[identifier]?.isFavorite = value
        handler?()
    }

    var favoriteAccess: NearbyFavoriteAccess { .allowed }
    var opensEditor: Bool { true }

    func observeChanges(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }
}

@MainActor
enum NearbyPhotosSamples {
    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        let target = NearbyPhotosTarget(assetIdentifier: NearbySampleLibrary.target)
        switch screen {
        case .nearbyViewer:
            NearbyPhotosView(target: target, library: NearbySampleLibrary(), openViewerOn: NearbySampleLibrary.target)
        default:
            NearbyPhotosView(target: target, library: NearbySampleLibrary())
        }
    }
}
