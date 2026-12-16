import Foundation

/// The progress line of an analysis: never "0 of 0". While the photos are still being read (nothing
/// to count yet) it says so.
enum CullProgressWording {
    static let reading = "Reading photos\u{2026}"

    /// `readTotal` is how many photos the listing will read when that is known up front (Apple Photos).
    static func line(loading: Bool, done: Int, total: Int, readSoFar: Int = 0, readTotal: Int = 0) -> String {
        guard !loading, total > 0 else {
            if readSoFar > 0, readTotal >= readSoFar { return "Reading photos\u{2026} \(readSoFar.formatted()) of \(readTotal.formatted())" }
            return readSoFar > 0 ? "Reading photos\u{2026} \(readSoFar.formatted()) so far" : reading
        }
        return "Analyzing \(min(done, total).formatted()) of \(total.formatted()) photos"
    }

    /// "1,240" or, when the total is known, "1,240 of 25,000".
    static func readCount(_ read: Int, of total: Int) -> String {
        total > 0 && total >= read ? "\(read.formatted()) of \(total.formatted())" : read.formatted()
    }

    /// The share done, or nil while there is nothing to count (the bar then shows activity only).
    static func fraction(loading: Bool, done: Int, total: Int) -> Double? {
        guard !loading, total > 0 else { return nil }
        return Double(min(done, total)) / Double(total)
    }

    /// What an analysis that ended with nothing to show says.
    static func nothingFound(photosRead: Int, noun: String) -> String {
        photosRead == 0
            ? "No photos in these dates. Choose other dates."
            : "No \(noun) found in \(photosRead == 1 ? "1 photo" : "\(photosRead.formatted()) photos")."
    }
}
