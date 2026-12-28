import Foundation

// "Cull and import" must never leave photos on the card without saying so. Before the import the
// person sees what is in each group and chooses; after it, the app says how many photos on the card
// were not imported and why. Pure, so every count is tested.

/// What "Import" takes from a culled card.
enum CullImportChoice: String, CaseIterable, Identifiable, Sendable {
    /// Default: everything except the photos marked Reject (kept, not reviewed, single photos).
    case allButRejects
    /// Only the photos marked Keep (or Favorite).
    case keptOnly

    var id: String { rawValue }
}

/// Every shot of a culled card, by what the person did with it.
struct CullImportPlan: Equatable, Sendable {
    /// Marked Keep (Favorites are kept too).
    var kept: [CullContentID] = []
    var rejected: [CullContentID] = []
    /// No decision, in a burst shown in the review.
    var notReviewed: [CullContentID] = []
    /// No decision, and not shown in the review (single photos are hidden by default).
    var hiddenSingles: [CullContentID] = []
    /// From cameras the person left out of culling.
    var otherCameras: [CullContentID] = []

    var total: Int { kept.count + rejected.count + notReviewed.count + hiddenSingles.count + otherCameras.count }

    /// - Parameters:
    ///   - items: every shot on the card, in order.
    ///   - inScope: shots of the cameras chosen for culling.
    ///   - shown: shots in the bursts the review shows.
    static func make(items: [CullContentID], inScope: Set<CullContentID>, shown: Set<CullContentID>,
                     decisions: [CullContentID: CullDecision]) -> CullImportPlan {
        var plan = CullImportPlan()
        for id in items {
            guard inScope.contains(id) else {
                plan.otherCameras.append(id)
                continue
            }
            switch decisions[id] ?? .undecided {
            case .keep: plan.kept.append(id)
            case .reject: plan.rejected.append(id)
            case .undecided:
                if shown.contains(id) { plan.notReviewed.append(id) } else { plan.hiddenSingles.append(id) }
            }
        }
        return plan
    }

    /// The shots to import, in card order.
    func toImport(_ choice: CullImportChoice, includeOtherCameras: Bool) -> [CullContentID] {
        var ids = kept
        if choice == .allButRejects { ids += notReviewed + hiddenSingles }
        if includeOtherCameras { ids += otherCameras }
        return ids
    }

    /// What stays on the card, by reason.
    func leftOnCard(_ choice: CullImportChoice, includeOtherCameras: Bool) -> CullNotImported {
        CullNotImported(rejected: rejected.count,
                        notReviewed: choice == .keptOnly ? notReviewed.count : 0,
                        hiddenSingles: choice == .keptOnly ? hiddenSingles.count : 0,
                        otherCameras: includeOtherCameras ? 0 : otherCameras.count)
    }
}

/// Photos on the card that an import did not bring into Photos, by reason.
struct CullNotImported: Equatable, Sendable {
    var rejected = 0
    var notReviewed = 0
    var hiddenSingles = 0
    var otherCameras = 0
    var failed = 0
    var skippedForSpace = 0
    /// The import stopped before reaching them.
    var notReached = 0

    var total: Int { rejected + notReviewed + hiddenSingles + otherCameras + failed + skippedForSpace + notReached }
    /// Photos left out that the person did not reject.
    var notRejected: Int { total - rejected }

    /// One line per reason, for example "52 single photos (not shown in the review)".
    var lines: [String] {
        var result: [String] = []
        func add(_ count: Int, _ one: String, _ many: String) {
            if count > 0 { result.append("\(count.formatted()) \(count == 1 ? one : many)") }
        }
        add(rejected, "photo you rejected", "photos you rejected")
        add(notReviewed, "photo you didn't review", "photos you didn't review")
        add(hiddenSingles, "single photo (not shown in the review)", "single photos (not shown in the review)")
        add(otherCameras, "photo from a camera you left out", "photos from cameras you left out")
        add(failed, "photo that couldn't be imported", "photos that couldn't be imported")
        add(skippedForSpace, "photo skipped for lack of space", "photos skipped for lack of space")
        add(notReached, "photo not reached before the import stopped", "photos not reached before the import stopped")
        return result
    }
}

/// The words before and after a cull-and-import.
enum CullImportWording {
    /// The Import button on the plan sheet: "Import 97 Photos".
    static func importButton(count: Int) -> String {
        count == 1 ? "Import 1 Photo" : "Import \(count.formatted()) Photos"
    }

    /// Under the choice: what stays on the card. Empty when nothing does.
    static func beforeImport(_ left: CullNotImported) -> String {
        guard left.total > 0 else { return "Every photo on the card will be imported." }
        return "Not imported, left on the card: " + left.lines.joined(separator: ", ") + "."
    }

    /// After the import, in plain words. Never says the card is safe to erase unless every photo the
    /// person didn't reject is in Photos (imported now or before).
    static func afterImport(imported: Int, alreadyInPhotos: Int, left: CullNotImported, cancelled: Bool) -> CullImportReport {
        var headline = imported == 1 ? "Imported 1 photo" : "Imported \(imported.formatted()) photos"
        if cancelled { headline = "Import stopped. " + headline }
        headline += "."
        var detail: [String] = []
        if alreadyInPhotos > 0 {
            detail.append("\(alreadyInPhotos.formatted()) \(alreadyInPhotos == 1 ? "was" : "were") already imported before, so \(alreadyInPhotos == 1 ? "it was" : "they were") skipped.")
        }
        if left.total > 0 {
            detail.append("\(left.total.formatted()) \(left.total == 1 ? "photo on the card was" : "photos on the card were") not imported: " + left.lines.joined(separator: ", ") + ".")
        }
        let cardNote: String
        if left.notRejected == 0 {
            cardNote = left.rejected > 0
                ? "Every photo you didn't reject has been imported, now or before."
                : "Every photo on the card has been imported, now or before."
        } else {
            cardNote = "Don't erase the card yet: \(left.notRejected.formatted()) \(left.notRejected == 1 ? "photo you didn't reject is" : "photos you didn't reject are") only on the card."
        }
        return CullImportReport(headline: headline, detail: detail.joined(separator: " "), cardNote: cardNote,
                                everythingIn: left.notRejected == 0)
    }
}

/// The result of a cull-and-import, in words.
struct CullImportReport: Equatable, Sendable {
    var headline: String
    var detail: String
    var cardNote: String
    /// Every photo the person didn't reject is in Photos (imported now or before).
    var everythingIn: Bool
}
