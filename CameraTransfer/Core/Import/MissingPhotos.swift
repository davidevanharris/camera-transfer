import Foundation

// The list of photos that exist only on a card: for a person who formatted the card too early and
// wants to check what a recovery program found against what is missing. Pure and offline: it reads
// the journal's session records (names, sizes, capture times) and never the card.
//
// What the journal knows about a photo that was never copied: its file ids (and so its names), the
// size of the photo in bytes (all its files together) and, for imports started by this version or
// later, its capture time. Imports started earlier did not keep capture times: those photos are
// listed without a time (in import order, which is capture order) unless the card is still open
// and read.

/// One photo (a unit: a RAW + JPEG pair counts as one) that exists only on the card.
struct MissingPhoto: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable, CaseIterable {
        case rawAndJPEG, rawOnly, jpegOnly, otherPhoto, video, other

        /// The word in the export's `kind` column.
        var exportLabel: String {
            switch self {
            case .rawAndJPEG: return "RAW + JPEG"
            case .rawOnly: return "RAW"
            case .jpegOnly: return "JPEG"
            case .otherPhoto: return "Photo"
            case .video: return "Video"
            case .other: return "Other"
            }
        }

        /// A RAW with a JPEG (or HEIF) is a pair; any other mix falls to its own kind.
        static func classify(fileNames: [String]) -> Kind {
            let roles = fileNames.map { RawPairing.role(of: $0) }
            let hasRAW = roles.contains(.raw)
            let hasJPEG = roles.contains(.jpeg)
            if hasRAW && hasJPEG { return .rawAndJPEG }
            if hasRAW { return .rawOnly }
            if hasJPEG { return .jpegOnly }
            if fileNames.contains(where: { ImportMediaKind.classify($0) == .video }) { return .video }
            if fileNames.contains(where: { ImportMediaKind.classify($0) == .photo }) { return .otherPhoto }
            return .other
        }
    }

    /// The unit's id (its file ids joined with "+").
    let id: String
    let sessionID: String
    let sourceID: String
    let fileIDs: [String]
    let fileNames: [String]
    /// All files of the photo together; nil when the journal did not keep it.
    let bytes: Int64?
    /// The camera clock's reading stored as if it were UTC (no time zone is known); nil when not kept.
    let captureDate: Date?
    let kind: Kind

    /// "PC190123.ORF + .JPG" for a pair with one name, otherwise the names joined with " + ".
    var displayName: String { MissingPhotosFormat.displayName(fileNames) }
}

enum MissingPhotos {
    /// The photos of `sourceID` that exist only on the card, over all `sessions` (same rule as
    /// `CardRemovalSafety`: no staged copy, and not done, already imported or waiting for a RAW check).
    /// Oldest first; a photo that is in two sessions appears once. `liveDate` gives a capture time for a
    /// file id when the card is open and read (used only when the journal has none).
    static func list(sessions: [ImportSessionState], forCard sourceID: String, volume: String? = nil,
                     liveDate: (String) -> Date? = { _ in nil }) -> [MissingPhoto] {
        var seenSessions = Set<String>()
        var seenUnits = Set<String>()
        let own = sessions.enumerated()
            .filter { CardRemovalSafety.isSameCard($0.element, sourceID: sourceID, volume: volume) }
            .sorted { lhs, rhs in
                if lhs.element.header.startedAt != rhs.element.header.startedAt {
                    return lhs.element.header.startedAt < rhs.element.header.startedAt
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
        var photos: [MissingPhoto] = []
        // Imported by another session of this card (same file, size and capture time): not missing.
        let elsewhere = CardRemovalSafety.finishedInAnySession(own, forCard: sourceID, volume: volume)
        for state in own {
            guard seenSessions.insert(state.header.sessionID).inserted else { continue }
            let header = state.header
            for (index, files) in header.units.enumerated() {
                let unitID = files.joined(separator: "+")
                guard CardRemovalSafety.onlyOnCard(unitID, state: state) else { continue }
                if let key = CardRemovalSafety.unitKey(state, index: index), elsewhere.contains(key) { continue }
                guard seenUnits.insert(unitID).inserted else { continue }
                let names = fileNames(header: header, index: index, files: files)
                let bytes: Int64? = {
                    guard let all = header.unitBytes, all.indices.contains(index) else { return nil }
                    return all[index]
                }()
                var date: Date? = nil
                if let all = header.unitCaptureDates, all.indices.contains(index) { date = all[index] }
                if date == nil { date = files.compactMap { liveDate($0) }.min() }
                photos.append(MissingPhoto(id: unitID, sessionID: header.sessionID, sourceID: header.sourceID,
                                           fileIDs: files, fileNames: names, bytes: bytes, captureDate: date,
                                           kind: .classify(fileNames: names)))
            }
        }
        return ordered(photos)
    }

    /// Oldest first by capture time when every photo has one; otherwise the import order, which is
    /// already capture order within a session (the planner sorts by capture time).
    static func ordered(_ photos: [MissingPhoto]) -> [MissingPhoto] {
        guard !photos.isEmpty, photos.allSatisfy({ $0.captureDate != nil }) else { return photos }
        return photos.enumerated().sorted { lhs, rhs in
            let l = lhs.element.captureDate ?? .distantPast
            let r = rhs.element.captureDate ?? .distantPast
            if l != r { return l < r }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func fileNames(header: ImportSessionState.Header, index: Int, files: [String]) -> [String] {
        if header.unitNames.indices.contains(index) {
            let parts = header.unitNames[index].components(separatedBy: " + ").filter { !$0.isEmpty }
            if !parts.isEmpty { return parts }
        }
        return files.map { ($0 as NSString).lastPathComponent }
    }
}

/// What the top of the screen says about the missing photos.
struct MissingPhotosSummary: Equatable, Sendable {
    struct KindCount: Equatable, Sendable {
        let kind: MissingPhoto.Kind
        let count: Int
    }

    let count: Int
    let first: Date?
    let last: Date?
    /// Photos with no capture time.
    let withoutTime: Int
    /// In the order of `MissingPhoto.Kind.allCases`; kinds with no photo are left out.
    let kinds: [KindCount]
    let knownBytes: Int64
    /// Photos whose size the journal did not keep.
    let unknownSize: Int

    init(_ photos: [MissingPhoto]) {
        count = photos.count
        let dates = photos.compactMap(\.captureDate)
        first = dates.min()
        last = dates.max()
        withoutTime = photos.count - dates.count
        kinds = MissingPhoto.Kind.allCases.compactMap { kind in
            let n = photos.filter { $0.kind == kind }.count
            return n > 0 ? KindCount(kind: kind, count: n) : nil
        }
        knownBytes = photos.reduce(0) { $0 + ($1.bytes ?? 0) }
        unknownSize = photos.filter { $0.bytes == nil }.count
    }
}

/// A day of the list (a title only when the photos span more than one day).
struct MissingDayGroup: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String?
    let photos: [MissingPhoto]
}

/// Everything the screen shows, computed once.
struct MissingPhotosContent: Equatable, Sendable {
    let cardName: String
    let photos: [MissingPhoto]
    let summary: MissingPhotosSummary
    let groups: [MissingDayGroup]

    init(photos: [MissingPhoto], cardName: String) {
        self.cardName = cardName
        self.photos = photos
        summary = MissingPhotosSummary(photos)
        groups = MissingPhotosFormat.groups(photos)
    }
}

// MARK: - Wording and formatting

enum MissingPhotosFormat {
    // Fixed English patterns in the camera clock (UTC, because the clock is stored as if it were UTC):
    // the same text on every device and in every test.
    private static func makeFormatter(_ pattern: String, symbols: Bool = false) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        if symbols {
            formatter.amSymbol = "am"
            formatter.pmSymbol = "pm"
        }
        return formatter
    }

    private static let timeFormatter = makeFormatter("h:mm a", symbols: true)
    private static let secondsFormatter = makeFormatter("h:mm:ss a", symbols: true)
    private static let dayFormatter = makeFormatter("MMM d")
    private static let longDayFormatter = makeFormatter("EEEE, MMM d, yyyy")
    private static let isoFormatter = makeFormatter("yyyy-MM-dd'T'HH:mm:ss")

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    static func time(_ date: Date) -> String { timeFormatter.string(from: date) }
    static func timeWithSeconds(_ date: Date) -> String { secondsFormatter.string(from: date) }
    static func day(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func longDay(_ date: Date) -> String { longDayFormatter.string(from: date) }

    /// "2026-12-19T14:14:05": the camera's clock, no offset (the camera does not record one).
    static func isoTime(_ date: Date) -> String { isoFormatter.string(from: date) }

    static func sameDay(_ lhs: Date, _ rhs: Date) -> Bool {
        calendar.isDate(lhs, inSameDayAs: rhs)
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func number(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "PC190123.ORF + .JPG": RAW first; names that share a name stem show the stem once.
    static func displayName(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        let sorted = names.enumerated().sorted { lhs, rhs in
            let l = RawPairing.role(of: lhs.element) == .raw ? 0 : 1
            let r = RawPairing.role(of: rhs.element) == .raw ? 0 : 1
            return l != r ? l < r : lhs.offset < rhs.offset
        }.map(\.element)
        let stems = Set(sorted.map { ($0 as NSString).deletingPathExtension })
        guard stems.count == 1, let first = sorted.first else { return sorted.joined(separator: " + ") }
        let rest = sorted.dropFirst().map { name -> String in
            let ext = (name as NSString).pathExtension
            return ext.isEmpty ? name : "." + ext
        }
        return ([first] + rest).joined(separator: " + ")
    }

    /// The row's second line: "2:14:05 pm · 28.4 MB".
    static func rowDetail(_ photo: MissingPhoto) -> String {
        let when = photo.captureDate.map(timeWithSeconds) ?? "Time not known"
        let how = photo.bytes.map(size) ?? "Size not known"
        return "\(when) \u{00B7} \(how)"
    }

    /// One group per day when the photos span more than one day (titles only then); a group for
    /// photos with no time. Consecutive photos of the same day stay together, in the list's order.
    static func groups(_ photos: [MissingPhoto]) -> [MissingDayGroup] {
        var runs: [(day: Date?, photos: [MissingPhoto])] = []
        for photo in photos {
            let day = photo.captureDate.map { calendar.startOfDay(for: $0) }
            if let last = runs.last, last.day == day {
                runs[runs.count - 1].photos.append(photo)
            } else {
                runs.append((day, [photo]))
            }
        }
        if runs.count <= 1 {
            return runs.isEmpty ? [] : [MissingDayGroup(id: 0, title: nil, photos: runs[0].photos)]
        }
        return runs.enumerated().map { index, run in
            MissingDayGroup(id: index, title: run.day.map(longDay) ?? "Time not known", photos: run.photos)
        }
    }
}

enum MissingPhotosWording {
    private static func photos(_ count: Int, locale: Locale) -> String {
        count == 1 ? "1 photo" : "\(MissingPhotosFormat.number(count, locale: locale)) photos"
    }

    /// "188 photos are only on CARD".
    static func header(count: Int, cardName: String, locale: Locale = .current) -> String {
        "\(photos(count, locale: locale)) \(count == 1 ? "is" : "are") only on \(cardName)"
    }

    /// The calm sentence under the header. No promise that recovery will work.
    static func explanation(deviceWord: String = DeviceWords.word) -> String {
        "They were not copied to this \(deviceWord). If the card was formatted, stop using it: the photos can often be recovered with a computer until new photos are written over them."
    }

    /// "Taken between 2:14 pm and 3:02 pm on Dec 19"; nil when no photo has a time.
    static func takenLine(_ summary: MissingPhotosSummary) -> String? {
        guard let first = summary.first, let last = summary.last else { return nil }
        if MissingPhotosFormat.sameDay(first, last) {
            if first == last {
                return "Taken at \(MissingPhotosFormat.time(first)) on \(MissingPhotosFormat.day(first))"
            }
            return "Taken between \(MissingPhotosFormat.time(first)) and \(MissingPhotosFormat.time(last)) on \(MissingPhotosFormat.day(first))"
        }
        return "Taken between \(MissingPhotosFormat.day(first)), \(MissingPhotosFormat.time(first)) and \(MissingPhotosFormat.day(last)), \(MissingPhotosFormat.time(last))"
    }

    /// A short note when some or all photos have no capture time; nil when all have one.
    static func unknownTimeLine(_ summary: MissingPhotosSummary, locale: Locale = .current) -> String? {
        guard summary.withoutTime > 0 else { return nil }
        if summary.withoutTime == summary.count {
            return summary.count == 1 ? "The capture time of this photo was not recorded."
                                      : "The capture times of these photos were not recorded. They are listed in the order they were taken."
        }
        let n = MissingPhotosFormat.number(summary.withoutTime, locale: locale)
        return summary.withoutTime == 1 ? "1 photo has no capture time recorded."
                                        : "\(n) photos have no capture time recorded."
    }

    private static func kindText(_ kind: MissingPhoto.Kind, count: Int, locale: Locale) -> String {
        let n = MissingPhotosFormat.number(count, locale: locale)
        switch kind {
        case .rawAndJPEG: return "\(n) RAW + JPEG \(count == 1 ? "pair" : "pairs")"
        case .rawOnly: return "\(n) RAW only"
        case .jpegOnly: return "\(n) JPEG only"
        case .otherPhoto: return "\(n) other \(count == 1 ? "photo" : "photos")"
        case .video: return "\(n) \(count == 1 ? "video" : "videos")"
        case .other: return "\(n) other \(count == 1 ? "file" : "files")"
        }
    }

    /// "188 photos: 180 RAW + JPEG pairs, 8 JPEG only".
    static func kindLine(_ summary: MissingPhotosSummary, locale: Locale = .current) -> String {
        let parts = summary.kinds.map { kindText($0.kind, count: $0.count, locale: locale) }
        return "\(photos(summary.count, locale: locale)): " + parts.joined(separator: ", ")
    }

    /// "About 5.2 GB"; says so when some sizes are not known.
    static func sizeLine(_ summary: MissingPhotosSummary, locale: Locale = .current) -> String {
        if summary.unknownSize == summary.count { return "Size not known" }
        var text = "About \(MissingPhotosFormat.size(summary.knownBytes))"
        if summary.unknownSize > 0 {
            let n = MissingPhotosFormat.number(summary.unknownSize, locale: locale)
            text += summary.unknownSize == 1 ? ", not counting 1 photo whose size is not known"
                                             : ", not counting \(n) photos whose size is not known"
        }
        return text
    }

    /// Added to the discard confirmation when photos exist only on the card.
    static let savedInFiles = "A list of them is saved in Files."

    static let emptyTitle = "No photos are missing"
    static let emptyMessage = "Every photo of this card has a copy on this device or is already in Photos."
}

// MARK: - Export

enum MissingPhotosExport {
    static let matchingLine = "Recovered files usually lose their names. Match them by capture time and size."

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
    }

    /// One CSV field: quoted when it holds a comma, quote or line break; a leading = + - @ is
    /// disarmed so a spreadsheet never reads a file name as a formula.
    static func field(_ value: String) -> String {
        var text = value
        if let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) {
            text = "'" + text
        }
        if text.contains(",") || text.contains("\"") || text.contains("\n") || text.contains("\r") {
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return text
    }

    /// A plain-text file that opens as a table: three comment lines, then name, capture_time,
    /// size_bytes, kind. Times are the camera's clock without an offset; empty when not recorded.
    static func text(photos: [MissingPhoto], cardName: String) -> String {
        let count = photos.count
        var lines = [
            "# \(count == 1 ? "1 photo is" : "\(count) photos are") only on \(oneLine(cardName)) and \(count == 1 ? "was" : "were") not copied.",
            "# \(matchingLine)",
            "# Times are the camera's clock, with no time zone. Size is in bytes: all files of a photo together.",
            "name,capture_time,size_bytes,kind",
        ]
        for photo in photos {
            let name = photo.fileNames.joined(separator: " + ")
            let time = photo.captureDate.map(MissingPhotosFormat.isoTime) ?? ""
            let size = photo.bytes.map { String($0) } ?? ""
            lines.append([field(name), field(time), field(size), field(photo.kind.exportLabel)].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// "Missing photos from CARD.csv", safe as a file name.
    static func fileName(cardName: String) -> String {
        let blocked = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var clean = cardName.components(separatedBy: blocked).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix(".") { clean = String(clean.drop(while: { $0 == "." })).trimmingCharacters(in: .whitespaces) }
        if clean.count > 60 { clean = String(clean.prefix(60)).trimmingCharacters(in: .whitespaces) }
        if clean.isEmpty { clean = "card" }
        return "Missing photos from \(clean).csv"
    }

    /// Writes the list into `folder` (created when missing) under a name that is not taken yet: never
    /// replaces a file. Returns the file.
    @discardableResult
    static func save(photos: [MissingPhoto], cardName: String, into folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = ImportStagingJanitor.uniqueURL(for: fileName(cardName: cardName), in: folder)
        try Data(text(photos: photos, cardName: cardName).utf8).write(to: url, options: .atomic)
        return url
    }
}
