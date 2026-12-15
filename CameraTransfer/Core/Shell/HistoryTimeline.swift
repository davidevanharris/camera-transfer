import Foundation

/// Import History as a timeline: imports and Wi-Fi sessions grouped by day, newest first, with search
/// by date, camera or album. Pure (tested); the view reads `ImportHistoryStore`.
enum HistoryTimeline {
    struct Day: Identifiable, Equatable {
        /// Start of the day.
        var date: Date
        var entries: [ImportHistoryEntry]
        var id: Date { date }
    }

    /// Entries grouped by the day they ended, newest day first, newest entry first within a day.
    static func group(_ entries: [ImportHistoryEntry], calendar: Calendar = .current) -> [Day] {
        var byDay: [Date: [ImportHistoryEntry]] = [:]
        for entry in entries {
            byDay[calendar.startOfDay(for: entry.endedAt), default: []].append(entry)
        }
        return byDay.keys.sorted(by: >).map { day in
            Day(date: day, entries: byDay[day, default: []].sorted { $0.endedAt > $1.endedAt })
        }
    }

    /// "Today", "Yesterday", or "Saturday 12 December 2026" style (locale-aware).
    static func dayTitle(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
           calendar.isDate(day, inSameDayAs: yesterday) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    /// The album named in an entry's destination ("Photos library, album “Trip”" -> "Trip").
    static func album(of entry: ImportHistoryEntry) -> String? {
        let text = entry.destination
        guard let open = text.firstIndex(of: "\u{201C}"),
              let close = text[text.index(after: open)...].firstIndex(of: "\u{201D}") else { return nil }
        let name = String(text[text.index(after: open)..<close])
        return name.isEmpty ? nil : name
    }

    /// "Went to": the album when there is one, else the destination in words.
    static func wentTo(_ entry: ImportHistoryEntry) -> String {
        if let album = album(of: entry) { return "Album \u{201C}\(album)\u{201D}" }
        return entry.destination.isEmpty ? "Photos" : entry.destination
    }

    /// The camera a source name stands for, when it names one ("GR IV", "OM-3 card", "Sony A7CR").
    static func camera(of entry: ImportHistoryEntry) -> CameraModel? {
        let name = entry.sourceName.lowercased()
        for camera in CameraModel.allCases {
            let names = [camera.displayName, camera.shortName, camera.rawValue].map { $0.lowercased() }
            if names.contains(where: { name.contains($0) }) { return camera }
        }
        return nil
    }

    /// The words an entry can be found by: source, camera, album, destination, and its date in several
    /// spellings ("12 Dec", "December", "2026-12-12", "Saturday").
    static func searchText(_ entry: ImportHistoryEntry, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var parts = [entry.sourceName, entry.destination, entry.headline]
        if let album = album(of: entry) { parts.append(album) }
        if let camera = camera(of: entry) { parts += [camera.displayName, camera.shortName] }
        parts.append(entry.isWireless ? "wi-fi wifi wireless" : "card usb cable")
        let date = entry.endedAt
        var fixed = calendar
        fixed.locale = locale
        let formatter = DateFormatter()
        formatter.calendar = fixed
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        for format in ["yyyy-MM-dd", "d MMM", "MMM d", "d MMMM", "MMMM d", "MMMM", "MMM", "EEEE", "yyyy", "d/M", "M/d"] {
            formatter.dateFormat = format
            parts.append(formatter.string(from: date))
        }
        return parts.joined(separator: " ").lowercased()
    }

    /// Entries matching every word of `query` (case-insensitive); all entries for an empty query.
    static func search(_ entries: [ImportHistoryEntry], query: String, calendar: Calendar = .current,
                       locale: Locale = .current) -> [ImportHistoryEntry] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let text = searchText(entry, calendar: calendar, locale: locale)
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// One line of counts: "18 added · 4 already in Photos · 2 didn't import".
    static func countsLine(_ entry: ImportHistoryEntry) -> String {
        if let counts = entry.countsLine, !counts.isEmpty { return counts }
        var parts = ["\(entry.imported) added"]
        if entry.alreadyImported > 0 { parts.append("\(entry.alreadyImported) already imported") }
        if entry.notImported > 0 { parts.append("\(entry.notImported) didn't import") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// Photos identifiers of what a session added, from the import ledger (card imports) and the Wi-Fi
    /// photo links, by time: everything recorded between the session's start and a little after its end.
    static func assetIdentifiers(for entry: ImportHistoryEntry,
                                 ledger: [(date: Date, identifier: String)],
                                 links: [(date: Date, identifier: String)]) -> [String] {
        let start = entry.startedAt.addingTimeInterval(-2)
        let end = entry.endedAt.addingTimeInterval(10)
        var seen = Set<String>()
        var result: [String] = []
        for record in (entry.isWireless ? links + ledger : ledger + links) where record.date >= start && record.date <= end {
            if seen.insert(record.identifier).inserted { result.append(record.identifier) }
        }
        return result
    }
}
