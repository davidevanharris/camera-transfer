import Foundation

// Best Photos sharing: a caption written by hand and a new album with a typed name. Pure and unit-tested.
// The caption travels as a text item next to the photos in the system share sheet; it is never written into
// the photo files or the Photos library.

enum ShareCaption {
    static let maxLength = 500
    static let footer = "The caption is sent with the photos. It is not written into them."

    /// Trimmed and cut to `maxLength`; nil when nothing is left.
    static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxLength))
    }

    /// What the typing field keeps: cut to `maxLength` (no trimming while typing).
    static func limited(_ raw: String) -> String { String(raw.prefix(maxLength)) }

    /// "123 of 500"
    static func counter(_ text: String) -> String { "\(min(text.count, maxLength)) of \(maxLength)" }

    /// The items for the system share sheet: files, then text items, then the caption only when it is not empty.
    static func activityItems(files: [Any], texts: [String], caption: String?) -> [Any] {
        var items: [Any] = files
        items += texts
        if let caption = clean(caption) { items.append(caption) }
        return items
    }
}

enum NewAlbumName {
    static let maxLength = 100
    static let placeholder = "Album name"

    /// Trimmed and cut to `maxLength`; nil when empty (the Create button stays off).
    static func clean(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maxLength))
    }

    static func canCreate(_ raw: String) -> Bool { clean(raw) != nil }

    /// The dated name for new favorites: "Best Photos Favorites, Dec 18, 2026 at 9:20 PM".
    static func suggested(base: String, now: Date, locale: Locale = .current, calendar: Calendar = .current,
                          timeZone: TimeZone = .current) -> String {
        NewFavoritesAlbumSettings.sessionAlbumName(base: base, firstFavorite: now, locale: locale, calendar: calendar,
                                                   timeZone: timeZone)
    }

    /// The text field starts with the dated name for new favorites and is empty for other actions.
    static func initialText(forNewFavorites: Bool, base: String, now: Date) -> String {
        forNewFavorites ? suggested(base: base, now: now) : ""
    }

    static func existingMessage(_ title: String) -> String { "Added to the existing album \u{201C}\(title)\u{201D}." }

    static func createdMessage(count: Int, title: String) -> String {
        "Added \(count == 1 ? "1 item" : "\(count) items") to the new album \u{201C}\(title)\u{201D}."
    }

    /// One message for every "couldn't add to an album" (Best Photos, Print Picks, Share): what happened, that the
    /// photos are safe, and what to do. The system's reason is a second line, not the message.
    static func failureMessage(_ reason: String?) -> String {
        let main = "Not added to the album. The photos themselves are unchanged. Albums need full access to Photos: check it in Settings, then try again."
        guard let reason, !reason.isEmpty else { return main }
        return main + "\nDetails: " + reason
    }
}
