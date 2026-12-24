import Foundation

// One Best Photos, not two. Every way in opens the one Best Photos screen (BestPhotosView) on today's
// dates, except what that screen cannot read: it reads Apple Photos only, so a card or folder, and the
// days ranked overnight (BestDaysRunner), open "Ranked Days and Cards" from inside it. Pure and unit-tested.

/// A way into Best Photos.
enum BestPhotosEntry: String, CaseIterable, Sendable {
    /// The Home Screen quick action and the App Shortcut "Best of Today" (both `ShellQuickAction.bestOfToday`).
    case bestOfToday
    /// Cull > Best Photos > Collections > Best Photos.
    case cullCollections
    /// Photos still on a card or in a folder (not in Apple Photos).
    case cardOrFolder
    /// The days Best Photos ranked overnight, with their saved picks.
    case rankedDays
}

/// Where an entry lands.
enum BestPhotosDestination: Equatable, Sendable {
    /// The Best Photos screen, opening on these dates.
    case bestPhotos(BestPhotosRange.Preset)
    /// Ranked Days and Cards, opened from the Best Photos screen (it reads cards and overnight days).
    case daysAndCards
}

enum BestPhotosRouting {
    /// The dates the Best Photos screen opens on.
    static let openingPreset: BestPhotosRange.Preset = .today

    static func destination(for entry: BestPhotosEntry) -> BestPhotosDestination {
        switch entry {
        case .bestOfToday, .cullCollections: return .bestPhotos(openingPreset)
        case .cardOrFolder, .rankedDays: return .daysAndCards
        }
    }

    /// The Best Photos entry a quick action or App Shortcut is, if it is one.
    static func entry(for action: ShellQuickAction) -> BestPhotosEntry? {
        switch action {
        case .bestOfToday: return .bestOfToday
        // Not exhaustive on purpose: a new quick action is not a Best Photos entry unless added here.
        default: return nil
        }
    }

    /// The range the screen opens on for a preset; Last Trip without a known trip falls back to today.
    static func openingRange(_ preset: BestPhotosRange.Preset, now: Date, calendar: Calendar = .current) -> BestPhotosRange {
        BestPhotosRange.preset(preset, now: now, calendar: calendar)
            ?? BestPhotosRange.preset(.today, now: now, calendar: calendar)
            ?? BestPhotosRange(start: now, end: now)
    }
}

/// Words for the row in Best Photos that opens Ranked Days and Cards.
enum BestPhotosDaysAndCardsWording {
    static let title = "Ranked Days and Cards"
    static let rowDetail = "Days ranked overnight, one of this app's imports, or a card or folder."
    static let cardSectionTitle = "Card or Folder"
    static let chooseCard = "Choose a Card or Folder\u{2026}"
    static let oneDay = "Only one day"
    static let chooseAnother = "Choose Another"
    static let importSectionTitle = "An Import"
    static let findInImport = "Find the Best Photos and Videos"
    static let noAccess = "The days ranked overnight need access to Photos. A card or folder works without it."
    static let rowHint = "Opens the days ranked overnight, an import, or a card or folder."
    static let cardFooter = "The day is the camera clock's day. Photos you mark as Favorite become Favorites when you import them to Photos, and get 5 stars in XMP sidecars."
}
