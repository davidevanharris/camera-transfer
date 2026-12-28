import Foundation

/// Import History as a timeline: imports and Wi-Fi sessions grouped by day, newest first, with search
/// by date, camera or album. Pure (tested); the view reads `ImportHistoryStore`.
enum HistoryTimeline {
    /// The filter chips.
    enum Kind: String, CaseIterable, Sendable {
        case all, cards, wifi

        var title: String {
            switch self {
            case .all: return "All"
            case .cards: return "Cards and Cables"
            case .wifi: return "Wi-Fi"
            }
        }
    }

    /// "2 entries could not be read" (nil when all could be read). The entries stay in the file.
    static func unreadableNote(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 entry could not be read" : "\(count) entries could not be read"
    }

    static func filter(_ entries: [ImportHistoryEntry], kind: Kind) -> [ImportHistoryEntry] {
        switch kind {
        case .all: return entries
        case .cards: return entries.filter { !$0.isWireless }
        case .wifi: return entries.filter(\.isWireless)
        }
    }

    /// "14:32 · from OM-3 card" or "07:40 · from GR IV over Wi-Fi".
    static func metaLine(_ entry: ImportHistoryEntry) -> String {
        let time = entry.endedAt.formatted(date: .omitted, time: .shortened)
        let head = "\(time) \u{00B7} from \(entry.sourceName)\(entry.isWireless ? " over Wi-Fi" : "")"
        guard let extra = extraCounts(entry) else { return head }
        return "\(head) \u{00B7} \(extra)"
    }

    /// One VoiceOver sentence: "Done. Imported 124. 14:32, from GR IV. Went to Photos."
    static func spokenSummary(_ entry: ImportHistoryEntry, status: String) -> String {
        let time = entry.endedAt.formatted(date: .omitted, time: .shortened)
        var parts = [status, entry.headlineUnderStatus, "\(time), from \(entry.sourceName)"]
        if let extra = extraCounts(entry) { parts.append(extra) }
        parts.append("Went to \(wentTo(entry))")
        if let detail = StatusWording.detail(for: entry) { parts.insert(detail, at: 2) }
        return parts.joined(separator: ". ")
    }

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
        if let album = album(of: entry) { return "Photos \u{203A} \(album)" }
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
    /// The counts the headline above does not already say, or nil: "Imported 86 items" over "86 items"
    /// said the number twice. "26 files: 4 RAW+JPEG pairs, 4 videos" from "22 items (26 files: …)";
    /// "3 already imported" for an entry without a counts line.
    static func extraCounts(_ entry: ImportHistoryEntry) -> String? {
        let head = PhotosWording.items(entry.imported)
        if let counts = entry.countsLine, !counts.isEmpty {
            if counts == head { return nil }
            if counts.hasPrefix(head + " ("), counts.hasSuffix(")") {
                return String(counts.dropFirst(head.count + 2).dropLast())
            }
            return counts
        }
        var parts: [String] = []
        if entry.alreadyImported > 0 { parts.append("\(entry.alreadyImported.formatted()) already imported") }
        // A finished entry with problems says what didn't import in its headline and its detail line.
        if entry.notImported > 0, entry.outcome != .finishedWithProblems {
            parts.append("\(entry.notImported.formatted()) didn't import")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    static func countsLine(_ entry: ImportHistoryEntry) -> String {
        if let counts = entry.countsLine, !counts.isEmpty { return counts }
        var parts = ["\(entry.imported.formatted()) added"]
        if entry.alreadyImported > 0 { parts.append("\(entry.alreadyImported.formatted()) already imported") }
        if entry.notImported > 0 { parts.append("\(entry.notImported.formatted()) didn't import") }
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

    /// The "+N" after the thumbnails: everything the session added that is not shown (the session's own
    /// count, not only the thumbnails found); nil when nothing more.
    static func moreCount(shown: Int, identifiers: Int, total: Int) -> Int? {
        let more = max(identifiers, total) - shown
        return more > 0 ? more : nil
    }
}
