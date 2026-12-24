import Foundation

/// "Review Bursts" on the import's Done notification: a button that opens the Just Imported cull straight
/// away. A plain tap on the notification still just opens the app. Pure (identifiers, the offer, the
/// route), so it is unit-tested (`ImportReviewNotificationTests`); the UI side is
/// `ImportReviewNotificationCenter` and `ImportReviewRouteModifier`.
enum ImportReviewNotification {
    /// The notification category that carries the button.
    static let categoryID = "import.done.review"
    /// The button's action identifier.
    static let reviewActionID = "import.done.review-bursts"
    /// The button's title.
    static let actionTitle = "Review Bursts"
    /// userInfo key: the import session the notification is about.
    static let sessionKey = "importSessionID"

    /// What a Done notification can offer: the photos the import added to Photos, kept until the next
    /// import's notification replaces it. Only identifiers; nothing is shown on the Lock Screen.
    struct Offer: Codable, Equatable, Sendable {
        var sessionID: String
        /// Photos identifiers of what the import added, in import order.
        var assetIDs: [String]
        /// Bursts among them (two or more frames in a quick run), by capture time and frame counter.
        var burstCount: Int
    }

    /// The offer for a finished import, or nil when there is no button: the import did not end Done,
    /// nothing went to Photos, or no two photos form a burst.
    static func offer(state: ImportSessionState, isDone: Bool, config: CullConfig = CullConfig()) -> Offer? {
        guard isDone else { return nil }
        let units = state.unitIDs
        let dates = state.header.unitCaptureDates
        var assetIDs: [String] = []
        var frames: [BurstFrame] = []
        for (index, unitID) in units.enumerated() {
            guard case .done(let asset?) = state.status(of: unitID) else { continue }
            assetIDs.append(asset)
            // File ids can be a device's own ids, so the file name comes from the unit's name ("A.JPG + A.ORF",
            // primary first); an older record without names falls back to the id.
            let name = index < state.header.unitNames.count ? state.header.unitNames[index] : unitID
            let primary = name.components(separatedBy: " + ").first ?? name
            // Videos are never part of a burst.
            guard CardFileKind.classify(primary) != .video else { continue }
            let date = dates.flatMap { index < $0.count ? $0[index] : nil }
            frames.append(BurstFrame(id: CullContentID(rawValue: asset),
                                     time: date?.timeIntervalSince1970,
                                     hasSubsecond: false,
                                     frameNumber: CullMetadataReader.frameNumber(fromFilename: primary),
                                     name: name))
        }
        let bursts = burstCount(frames, config: config)
        guard !assetIDs.isEmpty, bursts > 0 else { return nil }
        return Offer(sessionID: state.header.sessionID, assetIDs: assetIDs, burstCount: bursts)
    }

    /// Runs of two or more frames by capture time and frame counter. No image analysis: the cull may
    /// still join slower similar shots later, so this is a floor, which is all the button needs.
    static func burstCount(_ frames: [BurstFrame], config: CullConfig = CullConfig()) -> Int {
        BurstGrouper.timeRuns(frames, config: config).filter { $0.count > 1 }.count
    }

    /// What a response to an import notification does.
    enum Route: Equatable, Sendable {
        /// Open the Just Imported cull of this import.
        case reviewBursts(sessionID: String)
    }

    /// The route for a notification response, or nil when the app should behave as before (a plain tap,
    /// dismissing, another notification, or a button whose import is unknown).
    static func route(actionIdentifier: String, categoryIdentifier: String, userInfo: [AnyHashable: Any]) -> Route? {
        guard categoryIdentifier == categoryID, actionIdentifier == reviewActionID,
              let session = userInfo[sessionKey] as? String, !session.isEmpty else { return nil }
        return .reviewBursts(sessionID: session)
    }

    /// The assets to open for a route: the kept offer when it is for that import, otherwise none (the
    /// Cull tab opens instead).
    static func assetIDs(for route: Route, offer: Offer?) -> [String]? {
        switch route {
        case .reviewBursts(let session):
            guard let offer, offer.sessionID == session, !offer.assetIDs.isEmpty else { return nil }
            return offer.assetIDs
        }
    }
}
