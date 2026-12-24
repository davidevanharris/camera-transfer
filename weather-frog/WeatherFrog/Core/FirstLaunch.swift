import Foundation

/// The Forecast screen when no place is chosen yet: a welcome the first time, then a plain "No place yet".
/// The wording matches the web app's welcome card (web/js/app.js, renderWelcome).
enum FirstLaunch {
    enum State: Equatable {
        /// First run: what the app does, then the two ways to start. Shown once.
        case welcome
        /// Waiting for the device's location.
        case finding
        /// No place, and nothing is being looked for.
        case noPlace
        /// No place, and location is turned off for this app.
        case denied
    }

    /// The key the "welcomed" flag is saved under.
    static let welcomedKey = "welcomed"

    /// What to show with no forecast on screen, or nil when there is a place to show.
    static func state(hasPlace: Bool, welcomed: Bool, isFinding: Bool, locationDenied: Bool) -> State? {
        if hasPlace { return nil }
        if !welcomed { return .welcome }
        if locationDenied { return .denied }
        return isFinding ? .finding : .noPlace
    }

    /// Whether the welcome has been seen: the saved flag, or any saved place (someone who already uses the app).
    static func welcomed(saved: Bool, hasPlaces: Bool) -> Bool {
        saved || hasPlaces
    }

    struct Line: Equatable, Identifiable {
        let emoji: String
        let text: String
        var id: String { text }
    }

    static let welcomeTitle = "Welcome to Weather Frog"
    static let welcomeLines = [
        Line(emoji: "🐸", text: "The weather, in a real wild place with its animals. A new place every day."),
        Line(emoji: "🗓️", text: "The best times for things to do outside."),
        Line(emoji: "🐼", text: "Meet animals that need our help, and find out why."),
        Line(emoji: "🔒", text: "Free weather data. No accounts, ads or tracking."),
    ]
    static let welcomePrivacy = "If you use your location, it goes only to the weather services, to get your forecast. It stays on this device."

    static let useLocation = "Use my location"
    static let search = "Search for a place"

    static let noPlaceTitle = "No place yet"
    static let noPlaceText = "Use your location, or add a place to see its weather. Your location goes only to the weather services, to get the forecast. It stays on this device."
    static let deniedText = "A grown-up can turn location on in Settings, or you can search for a town."
    static let findingText = "Finding your place…"

    /// The extra line under "No place yet", when there is one.
    static func extraLine(for state: State) -> String? {
        state == .denied ? deniedText : nil
    }

    /// "Use my location" is left out when location is turned off: tapping it could do nothing.
    static func offersLocation(for state: State) -> Bool {
        state == .welcome || state == .noPlace
    }
}
