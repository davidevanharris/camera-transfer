import Foundation

/// Same words everywhere: the web app's wording is the standard, and the iPhone copies it.
extension ForecastCards {
    /// The title of the card that lists the coming days. The web app calls it "14 days";
    /// here the number is the count of days the forecast really holds.
    static func dailyTitle(days: Int) -> String {
        if days == 1 { return "1 day" }
        if days < 1 { return title("daily") }
        return "\(days) days"
    }
}
