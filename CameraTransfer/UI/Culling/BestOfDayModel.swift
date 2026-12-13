import SwiftUI
import UIKit
import Observation

/// "Best of the day": runs a culling session over one day (or a range, or one import) with single
/// photos included, then ranks the day's photos for favouriting (see `BestOfDay`). Hearts go through the
/// session, so they behave exactly like the hearts in the culling review (Photos Favorite right away;
/// card shots become Favorites when imported). Nothing is rejected here.
@MainActor
@Observable
final class BestOfDayModel {
    let session: CullSessionModel
    private(set) var suggestions: [BestSuggestion] = []
    /// "Not this one": taken off the list (nothing else happens to the photo).
    private(set) var dismissed: Set<CullContentID> = []
    private(set) var excluded: [BestExclusion: Int] = [:]
    private(set) var candidateCount = 0
    private(set) var hasResults = false
    var settings = BestOfDaySettings.load()

    @ObservationIgnored private var photosInfo: [String: CullPhotosUserInfo] = [:]
    @ObservationIgnored let assessors: [PhotoAssessor] = [OnDeviceSignalsAssessor()]
    @ObservationIgnored private let feedImages = NSCache<NSString, UIImage>()
    static let feedImageSize = 1400

    init(session: CullSessionModel? = nil) {
        let session = session ?? CullSessionModel()
        self.session = session
        session.forceShowSingles = true
        session.skipCameraChooser = true
        feedImages.countLimit = 60
    }

    var visible: [BestSuggestion] {
        suggestions.filter { !dismissed.contains($0.id) }
    }

    /// Suggestions not hearted yet (for "Favorite top N").
    var notYetFavorite: [BestSuggestion] {
        visible.filter { !session.isFavorite($0.id) }
    }

    var isRunning: Bool { session.isRunning }

    // MARK: Starting

    func start(photos scope: CullPhotosScope) {
        reset()
        session.itemFilter = nil
        session.start(PhotosCullSource(scope: scope, excludeFavorites: false))
    }

    /// A card or folder; `day` keeps only that calendar day (camera clock).
    func start(folder: URL, day: Date?) {
        reset()
        if let day {
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: day)
            session.itemFilter = { item in
                guard let date = item.captureDate else { return false }
                return calendar.isDate(date, inSameDayAs: start)
            }
        } else {
            session.itemFilter = nil
        }
        session.start(FileCullSource(folder: folder))
    }

    func close() {
        session.close()
        reset()
    }

    private func reset() {
        suggestions = []
        dismissed = []
        excluded = [:]
        candidateCount = 0
        hasResults = false
        photosInfo = [:]
        feedImages.removeAllObjects()
    }

    // MARK: Ranking

    /// Ranks what is analysed so far (call again when the analysis finishes or settings change).
    func rank() async {
        let items = session.items
        if session.sourceKind == .photos, photosInfo.isEmpty, !items.isEmpty {
            let identifiers = items.compactMap(\.assetIdentifier)
            photosInfo = await Task.detached(priority: .userInitiated) {
                CullPhotosUserState.fetch(identifiers)
            }.value
        }
        var users: [CullContentID: BestUserState] = [:]
        var dates: [CullContentID: Date] = [:]
        for item in items {
            var user = BestUserState()
            if let identifier = item.assetIdentifier, let info = photosInfo[identifier] {
                user.stars = info.stars
                user.edited = info.edited
                user.screenshot = info.screenshot
            }
            user.favorite = session.isFavorite(item.id)
            user.rejected = session.decision(item.id) == .reject
            users[item.id] = user
            if let date = item.captureDate { dates[item.id] = date }
        }
        let groups = session.bursts.map { burst in
            BestGroup(frameIDs: burst.frameIDs, bestID: burst.bestID, isSimilarShots: burst.isSimilarShots, ranks: burst.ranks)
        }
        let built = BestOfDay.candidates(groups: groups, analyses: session.analyses, users: users, dates: dates,
                                         assessors: assessors, config: session.config)
        excluded = built.excluded
        candidateCount = built.candidates.count
        suggestions = BestOfDay.suggestions(built.candidates, settings: settings)
        hasResults = true
        session.appendLog("Best of the day: \(built.candidates.count) candidates, \(suggestions.count) listed (\(assessors.map(\.name).joined(separator: ", ")))")
    }

    func updateSettings(_ new: BestOfDaySettings) {
        settings = new
        new.save()
        if hasResults { Task { await rank() } }
    }

    // MARK: Actions

    func dismiss(_ id: CullContentID) {
        dismissed.insert(id)
    }

    func restoreDismissed() {
        dismissed = []
    }

    /// Hearts the first `count` suggestions not hearted yet (one undoable step).
    func favoriteTop(_ count: Int) {
        let ids = notYetFavorite.prefix(count).map(\.id)
        session.setFavorite(true, for: ids)
        CullHeartFeedback.tapped(on: true)
    }

    /// Hearted photos in the list, in list order (for sharing).
    var favoritesInList: [CullContentID] {
        visible.map(\.id).filter { session.isFavorite($0) }
    }

    var excludedSummary: String? {
        let parts = BestExclusion.allCases.compactMap { reason -> String? in
            guard let count = excluded[reason], count > 0 else { return nil }
            return "\(count) \(reason.label)"
        }
        return parts.isEmpty ? nil : "Left out: " + parts.joined(separator: ", ") + "."
    }

    // MARK: Images

    func cachedImage(_ id: CullContentID) -> UIImage? {
        feedImages.object(forKey: id.rawValue as NSString)
    }

    func image(_ id: CullContentID) async -> UIImage? {
        if let cached = cachedImage(id) { return cached }
        guard let item = session.item(id), let source = session.source else { return nil }
        guard let loaded = try? await source.image(for: item, maxPixelSize: BestOfDayModel.feedImageSize, purpose: .analysis) else {
            return nil
        }
        let image = UIImage(cgImage: loaded.image)
        feedImages.setObject(image, forKey: id.rawValue as NSString)
        return image
    }
}
