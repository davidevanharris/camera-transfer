import Foundation

// Export Sightings: the Wildlife Log's confirmed species as a CSV file for eBird or iNaturalist. The app writes
// the file and hands it to the share sheet or Files; it never uploads anything. Only species the person named
// are exported (model estimates never are), one row per species per day. No location is written unless the
// person turns on "Include photo location" for that export; then latitude and longitude come from the photos'
// own location, when they have one. Pure and unit-tested.
//
// eBird Record Format (eBird Help Center, "Upload spreadsheet data to eBird", its Record Format template and
// Appendix A, eBird Data Fields): 19 columns in this order, no header row (the template's header row must be
// deleted before upload), comma-delimited, no quotation marks or line breaks anywhere, date month/day/year,
// start time 24-hour or 12-hour, duration in minutes, count a number or X for present but not counted,
// "All observations reported?" Y or N. Location name and either the common or the scientific name are required.
// eBird takes birds only.
//
// Re-checked 2026-12-24 against Appendix A (eBird Data Fields): column order as above; Common Name at most 128
// characters, Species Comments and Submission Comments at most 4000, Location Name at most 254, Number below
// 999999, Duration below 1440 minutes. eBird does not name an encoding; UTF-8 without a byte order mark is written.
//
// iNaturalist CSV import (the import page's rules and its importer): a header row, then up to 8 columns in this
// order: Taxon name, Date observed (YYYY-MM-DD HH:MM), Description, Place name, Latitude / y coord / northing,
// Longitude / x coord / easting, Tags, Geoprivacy. Text with commas is enclosed in double quotes and double
// quotes are used nowhere else. Re-checked 2026-12-24 against the importer's source: it reads columns by
// position (the first row is always taken as the header), reads the file as ISO-8859-1 (Latin-1), so that file
// is written in Latin-1, skips rows whose first cell starts with "#", and turns down the WHOLE file if any taxon
// name does not match exactly one taxon. Scientific names (genus alone included) match best, so the sheet says
// how many names have no scientific part.

/// Where the file is going.
enum SightingsFormat: String, CaseIterable, Identifiable, Hashable, Sendable {
    case eBird
    case iNaturalist

    var id: String { rawValue }

    /// The choice in the export sheet.
    var title: String {
        switch self {
        case .eBird: return "eBird Record Format"
        case .iNaturalist: return "iNaturalist CSV"
        }
    }

    /// Part of the file name.
    var fileTag: String {
        switch self {
        case .eBird: return "eBird"
        case .iNaturalist: return "iNaturalist"
        }
    }

    /// eBird takes birds only.
    func accepts(_ kind: WildlifeKind) -> Bool {
        self == .iNaturalist || kind == .bird
    }
}

/// Latitude and longitude from a photo, in decimal degrees.
struct SightingCoordinate: Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    /// Nil for (0, 0) or anything out of range (a photo with a broken location).
    init?(latitude: Double, longitude: Double) {
        guard latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude),
              !(latitude == 0 && longitude == 0) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A species name the person gave, split into the parts the files need.
struct SightingName: Hashable, Sendable {
    /// "Great blue heron"; may be empty when only a scientific name was given.
    var common: String
    /// "Ardea"; nil when the name has no scientific part.
    var genus: String?
    /// "herodias" (or "herodias wardi"); nil for a genus alone or no scientific part.
    var epithet: String?

    /// "Ardea herodias", "Larus"; nil without a scientific part.
    var scientific: String? {
        guard let genus else { return nil }
        guard let epithet else { return genus }
        return genus + " " + epithet
    }

    /// Identified to genus only ("Gull (genus Larus)", "Genus Larus").
    var isGenusOnly: Bool { genus != nil && epithet == nil }

    /// Same species for grouping rows: the scientific name when there is one, else the common name.
    var key: String { (scientific ?? common).lowercased() }

    /// Parses the person's words: "Great blue heron (Ardea herodias)", "Gull (genus Larus)", "Genus Larus",
    /// "Larus sp.", or their own words (kept whole as the common name).
    static func parse(_ text: String) -> SightingName {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(")"), let open = trimmed.lastIndex(of: "(") {
            let inner = String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
            let outer = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces)
            if let parts = scientificParts(inner) {
                return SightingName(common: outer, genus: parts.genus, epithet: parts.epithet)
            }
        }
        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count == 2, words[0].lowercased() == "genus", isGenusWord(words[1]) {
            return SightingName(common: "", genus: words[1], epithet: nil)
        }
        if words.count == 2, isGenusWord(words[0]), words[1].lowercased() == "sp." {
            return SightingName(common: "", genus: words[0], epithet: nil)
        }
        return SightingName(common: trimmed, genus: nil, epithet: nil)
    }

    /// "Ardea herodias" → (Ardea, herodias); "genus Larus" or "Larus sp." → (Larus, nil); nil when it does not
    /// look like a scientific name.
    private static func scientificParts(_ text: String) -> (genus: String, epithet: String?)? {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.first?.lowercased() == "genus" { words.removeFirst() }
        if words.last?.lowercased() == "sp." { words.removeLast() }
        guard let first = words.first, isGenusWord(first), words.count <= 3 else { return nil }
        let rest = words.dropFirst()
        guard rest.allSatisfy(isEpithetWord) else { return nil }
        return (first, rest.isEmpty ? nil : rest.joined(separator: " "))
    }

    private static func isGenusWord(_ word: String) -> Bool {
        guard let first = word.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first), word.count > 1 else { return false }
        return word.unicodeScalars.dropFirst().allSatisfy { CharacterSet.lowercaseLetters.contains($0) || $0 == "-" }
    }

    private static func isEpithetWord(_ word: String) -> Bool {
        !word.isEmpty && word.unicodeScalars.allSatisfy { CharacterSet.lowercaseLetters.contains($0) || $0 == "-" }
    }
}

/// One species on one day: one row of the file.
struct SightingRow: Hashable, Sendable {
    var name: SightingName
    var kind: WildlifeKind
    /// First and last photo of this species that day.
    var first: Date
    var last: Date
    /// Individuals, when the person recorded a number; nil means present but not counted.
    var count: Int?
    /// The person's notes on the entries, in time order.
    var notes: [String]
    /// From the first photo that has a location; nil unless the export includes locations.
    var coordinate: SightingCoordinate?

    /// Whole minutes from the first to the last photo, at least 1 (a single photo still took a moment), and
    /// below a day (eBird's limit).
    var durationMinutes: Int {
        let seconds = max(0, last.timeIntervalSince(first))
        return min(1439, max(1, Int((seconds / 60).rounded(.up))))
    }
}

enum SightingsExport {
    /// The submission comment on every eBird row.
    static let eBirdComment = "From photos in the Wildlife Log. Times are photo capture times."
    /// eBird requires a location name; this one is used when the person gives none.
    static let defaultLocationName = "Wildlife Log"

    /// What the person chose for one export.
    struct Options: Hashable, Sendable {
        var format: SightingsFormat
        var includeLocation = false
        /// eBird's location name (the person's words, or the default).
        var locationName = ""
    }

    /// Confirmed species, one row per species per day, in time order. Entries without a species the person named
    /// are left out, and so are kinds the format does not take (eBird: birds only).
    /// - Parameters:
    ///   - counts: individuals per entry id, overriding the entry's own "How many" (`WildlifeNote.count`). The
    ///     largest number of a day wins: the same animals are often photographed again.
    ///   - coordinates: photo locations per burst id; used only when `includeLocation`.
    static func rows(_ entries: [WildlifeEntry], notes: [String: WildlifeNote], format: SightingsFormat,
                     includeLocation: Bool, counts: [String: Int] = [:], coordinates: [String: SightingCoordinate] = [:],
                     calendar: Calendar = .current) -> [SightingRow] {
        var rows: [SightingRow] = []
        var index: [String: Int] = [:]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard let note = notes[entry.id], !note.notAnimal, let named = note.namedSpecies,
                  format.accepts(entry.kind) else { continue }
            let name = SightingName.parse(named)
            let day = calendar.startOfDay(for: entry.date)
            let key = "\(day.timeIntervalSinceReferenceDate)|\(name.key)"
            let last = entry.bursts.map(\.date).max() ?? entry.date
            let text = note.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let coordinate = includeLocation
                ? entry.bursts.sorted { $0.date < $1.date }.lazy.compactMap { coordinates[$0.id] }.first
                : nil
            let count = WildlifeCount.clamped(counts[entry.id] ?? note.count)
            if let i = index[key] {
                rows[i].first = min(rows[i].first, entry.date)
                rows[i].last = max(rows[i].last, last)
                if let count { rows[i].count = max(rows[i].count ?? 0, count) }
                if !text.isEmpty { rows[i].notes.append(text) }
                if rows[i].coordinate == nil { rows[i].coordinate = coordinate }
            } else {
                index[key] = rows.count
                rows.append(SightingRow(name: name, kind: entry.kind, first: entry.date, last: last, count: count,
                                        notes: text.isEmpty ? [] : [text], coordinate: coordinate))
            }
        }
        return rows
    }

    /// What the export sheet says about what is in the file and what is not.
    struct Tally: Hashable, Sendable {
        /// Rows in the file.
        var rows: Int
        /// Entries with a named species that the format does not take (eBird: not birds).
        var otherKinds: Int
        /// Entries in the log with no species named by the person.
        var unnamed: Int
        /// Rows with a location (only when locations are included).
        var located: Int
        /// Rows whose name has no scientific part (the person's own words); iNaturalist turns down the whole
        /// file when one of them matches no single taxon there.
        var ownWords: Int = 0
    }

    static func tally(_ entries: [WildlifeEntry], notes: [String: WildlifeNote], rows: [SightingRow],
                      format: SightingsFormat) -> Tally {
        var other = 0
        var unnamed = 0
        for entry in entries {
            let note = notes[entry.id]
            if note?.notAnimal == true { continue }
            if note?.namedSpecies == nil { unnamed += 1 } else if !format.accepts(entry.kind) { other += 1 }
        }
        return Tally(rows: rows.count, otherKinds: other, unnamed: unnamed, located: rows.filter { $0.coordinate != nil }.count,
                     ownWords: rows.filter { $0.name.scientific == nil }.count)
    }

    /// The file's text: eBird rows with no header row, or iNaturalist's header row then rows; CRLF line ends.
    static func csv(_ rows: [SightingRow], options: Options, calendar: Calendar = .current) -> String {
        var lines: [String] = []
        switch options.format {
        case .eBird:
            let location = options.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
            for row in rows {
                lines.append(eBirdCells(row, locationName: location.isEmpty ? defaultLocationName : location,
                                        includeLocation: options.includeLocation, calendar: calendar)
                    .map { cell($0, for: .eBird) }.joined(separator: ","))
            }
        case .iNaturalist:
            lines.append(iNaturalistHeader.map { cell($0, for: .iNaturalist) }.joined(separator: ","))
            for row in rows {
                lines.append(iNaturalistCells(row, includeLocation: options.includeLocation, calendar: calendar)
                    .map { cell($0, for: .iNaturalist) }.joined(separator: ","))
            }
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\r\n") + "\r\n"
    }

    /// The column order of eBird's Record Format template (for reference and tests; the file has no header row).
    static let eBirdColumns = ["Common Name", "Genus", "Species", "Number", "Species Comments", "Location Name",
                               "Latitude", "Longitude", "Date", "Start Time", "State/Province", "Country Code",
                               "Protocol", "Number of Observers", "Duration", "All observations reported?",
                               "Effort Distance Miles", "Effort area acres", "Submission Comments"]

    /// iNaturalist's header row, in its order.
    static let iNaturalistHeader = ["Taxon name", "Date observed", "Description", "Place name",
                                    "Latitude / y coord / northing", "Longitude / x coord / easting", "Tags", "Geoprivacy"]

    /// One eBird row. Protocol is Incidental (photos, not a full bird count), so "All observations reported?" is N.
    /// A genus alone goes in as eBird's "sp." entry (genus, then "sp."), with the common name left empty so a
    /// plain word like "Gull" is not mistaken for a species. State, country, observers, distance and area are
    /// left empty: the log does not know them, and eBird's import asks for the location.
    static func eBirdCells(_ row: SightingRow, locationName: String, includeLocation: Bool, calendar: Calendar) -> [String] {
        let coordinate = includeLocation ? row.coordinate : nil
        return [
            String((row.name.isGenusOnly ? "" : row.name.common).prefix(128)),
            String((row.name.genus ?? "").prefix(64)),
            String((row.name.isGenusOnly ? "sp." : (row.name.epithet ?? "")).prefix(64)),
            row.count.map(String.init) ?? "X",
            String(row.notes.joined(separator: "; ").prefix(4000)),
            String(locationName.prefix(254)),
            coordinate.map { degrees($0.latitude) } ?? "",
            coordinate.map { degrees($0.longitude) } ?? "",
            format(row.first, "MM/dd/yyyy", calendar),
            format(row.first, "HH:mm", calendar),
            "", "",
            "Incidental",
            "",
            String(row.durationMinutes),
            "N",
            "", "",
            eBirdComment
        ]
    }

    /// One iNaturalist row (iNaturalist has no count column: the count and the times go in the description).
    static func iNaturalistCells(_ row: SightingRow, includeLocation: Bool, calendar: Calendar) -> [String] {
        let coordinate = includeLocation ? row.coordinate : nil
        var description: [String] = []
        if row.name.scientific != nil, !row.name.common.isEmpty { description.append(row.name.common + ".") }
        let start = format(row.first, "HH:mm", calendar)
        let end = format(row.last, "HH:mm", calendar)
        description.append(start == end ? "Photographed at \(start)." : "Photographed \(start) to \(end) (\(row.durationMinutes) min).")
        if let count = row.count { description.append("Count: \(count).") }
        description.append(contentsOf: row.notes)
        return [
            row.name.scientific ?? row.name.common,
            format(row.first, "yyyy-MM-dd HH:mm", calendar),
            description.joined(separator: " "),
            "",
            coordinate.map { degrees($0.latitude) } ?? "",
            coordinate.map { degrees($0.longitude) } ?? "",
            "",
            ""
        ]
    }

    /// A cell as each format needs it. Line breaks become spaces. eBird allows no quotation marks or extra commas
    /// at all, so double quotes become apostrophes and commas semicolons. iNaturalist allows double quotes only
    /// around text with commas, so inner double quotes become apostrophes and such text is quoted. Text starting
    /// with = + - @ gets a leading apostrophe (as `RatingsCSV`), so spreadsheet apps do not run it as a formula.
    static func cell(_ value: String, for format: SightingsFormat) -> String {
        var text = value.components(separatedBy: .newlines).joined(separator: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\"", with: "'")
        if format == .eBird { text = text.replacingOccurrences(of: ",", with: ";") }
        return RatingsCSV.cell(text)
    }

    /// The bytes of the file: UTF-8 for eBird, ISO-8859-1 for iNaturalist (what its importer reads). Letters
    /// outside Latin-1 are written as their closest plain letters ("ő" → "o"), anything else as "?". The text is
    /// composed first (NFC) so "e" plus a combining accent becomes "é", and a leftover combining mark is dropped.
    static func data(_ csv: String, format: SightingsFormat) -> Data {
        switch format {
        case .eBird:
            return Data(csv.precomposedStringWithCanonicalMapping.utf8)
        case .iNaturalist:
            let composed = csv.precomposedStringWithCanonicalMapping
            var bytes: [UInt8] = []
            bytes.reserveCapacity(composed.utf8.count)
            for scalar in composed.unicodeScalars {
                if scalar.value < 256 {
                    bytes.append(UInt8(scalar.value))
                    continue
                }
                if scalar.properties.generalCategory == .nonspacingMark { continue }
                let folded = String(scalar).applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? "?"
                for plain in folded.unicodeScalars { bytes.append(plain.value < 128 ? UInt8(plain.value) : 0x3F) }
            }
            return Data(bytes)
        }
    }

    /// "Sightings-eBird-2026-03-14.csv", or "Sightings-iNaturalist-2026-03-14-to-2026-03-16.csv".
    static func fileName(_ rows: [SightingRow], format: SightingsFormat, calendar: Calendar = .current) -> String {
        let days = rows.map { self.format($0.first, "yyyy-MM-dd", calendar) }
        var name = "Sightings-\(format.fileTag)"
        if let first = days.min(), let last = days.max() {
            name += first == last ? "-\(first)" : "-\(first)-to-\(last)"
        }
        return name + ".csv"
    }

    /// Five decimals (about a metre), always with a full stop.
    static func degrees(_ value: Double) -> String {
        String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        formatter.calendar = gregorian
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
