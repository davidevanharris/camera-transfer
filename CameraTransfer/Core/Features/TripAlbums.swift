import Foundation

// Trip albums after an import: the Import done card offers "Make Album: 12–19 Dec" (or one album per
// day), built by `AlbumPlanner` from capture-time gaps. Nothing is written until the owner taps the
// button; the writing goes through `LTAlbumAdder` (adds only, never removes; Undo takes out exactly
// what it added). A trip album made for one card is remembered with its dates, so the next card from
// the same trip (another camera) adds to the same album instead of starting a second one.

enum TripAlbumMode: String, CaseIterable, Identifiable, Sendable {
    case trip
    case day

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trip: return "One per Trip"
        case .day: return "One per Day"
        }
    }
}

/// One album the sheet proposes.
struct TripAlbumProposal: Equatable, Identifiable, Sendable {
    var title: String
    /// Photos identifiers, capture-time order.
    var memberIDs: [String]
    var start: Date
    var end: Date
    /// Adds to the trip album made for an earlier card (same trip, maybe another camera).
    var extendsKnownTrip = false

    var id: String { title.uppercased() }
}

struct TripAlbumPlan: Equatable, Sendable {
    var proposals: [TripAlbumProposal] = []
    /// Photos without a capture time: left out of every album.
    var undatedCount = 0

    var photoCount: Int { proposals.reduce(0) { $0 + $1.memberIDs.count } }
}

/// A trip album this feature made or added to, with the capture dates it covers.
struct TripAlbumRecord: Codable, Equatable, Sendable {
    var title: String
    var start: Date
    var end: Date
}

// MARK: - Names

/// "12 Dec 2026", "12–19 Dec 2026", "28 Nov – 3 Dec 2026", "28 Dec 2026 – 3 Jan 2027". Capture times are
/// the camera's clock stored as UTC (`CaptureTime`), so days are read in UTC: a photo at 23:30 on the
/// camera's clock belongs to that day, the same day Learn's outing recap (`LearnTimeline.dayKey`) and
/// Best Photos (`BestDayKey`) give it. Month names follow the phone's language; a trip album made earlier
/// is found again by its remembered title (`TripAlbumRecord`), so a change of language never splits a trip.
enum TripAlbumNaming {
    /// The calendar every day boundary here is read in (UTC, like `CaptureTime`).
    static var calendar: Calendar { RawPairing.utcCalendar }

    /// The capture day as a key ("2026-12-20"), in the same form as Best Photos and Learn use.
    static func dayKey(_ date: Date) -> BestDayKey { BestDayKey(date, calendar: calendar) }

    /// `omittingYear`: leaves the year out when both ends are in that year (the done card's short label).
    static func name(start: Date, end: Date, omittingYear: Int? = nil, locale: Locale = .current) -> String {
        let months = monthSymbols(for: locale)
        func month(_ number: Int) -> String { months[min(max(number, 1), months.count) - 1] }
        let (first, last) = start <= end ? (start, end) : (end, start)
        let a = parts(first), b = parts(last)
        let showsYear = !(omittingYear == a.year && omittingYear == b.year)
        let yearB = showsYear ? " \(b.year)" : ""
        if a == b { return "\(a.day) \(month(a.month))" + yearB }
        if a.year == b.year && a.month == b.month {
            return "\(a.day)\u{2013}\(b.day) \(month(b.month))" + yearB
        }
        if a.year == b.year {
            return "\(a.day) \(month(a.month)) \u{2013} \(b.day) \(month(b.month))" + yearB
        }
        return "\(a.day) \(month(a.month)) \(a.year) \u{2013} \(b.day) \(month(b.month)) \(b.year)"
    }

    static func year(of date: Date) -> Int { parts(date).year }

    /// Short stand-alone month names ("Dec", "déc.") for `locale`, cached per language.
    static func monthSymbols(for locale: Locale) -> [String] {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let cached = cache[locale.identifier] { return cached }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        var symbols = formatter.shortStandaloneMonthSymbols ?? []
        if symbols.count != 12 { symbols = formatter.shortMonthSymbols ?? [] }
        if symbols.count != 12 {
            symbols = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        }
        cache[locale.identifier] = symbols
        return symbols
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: [String]] = [:]

    private struct Parts: Equatable { var year: Int; var month: Int; var day: Int }

    private static func parts(_ date: Date) -> Parts {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return Parts(year: c.year ?? 0, month: c.month ?? 1, day: c.day ?? 1)
    }
}

// MARK: - Planning

enum TripAlbumPlanner {
    /// Shots less than two days apart are one trip (a rest day in the middle does not split it).
    static let tripGap: TimeInterval = 48 * 3600

    /// `known`: trip albums made for earlier cards. In trip mode a trip that overlaps one of them, or comes
    /// within `gap` of it, adds to that album (its title is kept).
    static func plan(_ candidates: [AlbumCandidate], mode: TripAlbumMode, known: [TripAlbumRecord] = [],
                     gap: TimeInterval = tripGap, locale: Locale = .current) -> TripAlbumPlan {
        let rule = AlbumRule(grouping: mode == .trip ? .trip(gap: gap) : .day, undatedAlbumName: nil)
        let plans = AlbumPlanner.plan(candidates, rule: rule)
        var proposals: [TripAlbumProposal] = []
        for plan in plans {
            guard let start = plan.start, let end = plan.end, !plan.memberIDs.isEmpty else { continue }
            var proposal = TripAlbumProposal(title: TripAlbumNaming.name(start: start, end: end, locale: locale),
                                             memberIDs: plan.memberIDs, start: start, end: end)
            if mode == .trip, let record = match(start: start, end: end, in: known, gap: gap) {
                proposal.title = record.title
                proposal.extendsKnownTrip = true
            }
            // Same title (two trips joining one earlier album): one album.
            if let index = proposals.firstIndex(where: { $0.id == proposal.id }) {
                proposals[index].memberIDs += proposal.memberIDs
                proposals[index].start = min(proposals[index].start, start)
                proposals[index].end = max(proposals[index].end, end)
                proposals[index].extendsKnownTrip = proposals[index].extendsKnownTrip || proposal.extendsKnownTrip
            } else {
                proposals.append(proposal)
            }
        }
        let undated = candidates.filter { $0.captureDate == nil }.count
        return TripAlbumPlan(proposals: proposals, undatedCount: undated)
    }

    /// The earlier trip album these dates belong to: overlapping, else the nearest within `gap`.
    static func match(start: Date, end: Date, in known: [TripAlbumRecord], gap: TimeInterval) -> TripAlbumRecord? {
        let near = known.filter { start <= $0.end.addingTimeInterval(gap) && end >= $0.start.addingTimeInterval(-gap) }
        return near.min { distance(start, end, $0) < distance(start, end, $1) }
    }

    /// 0 when the ranges overlap, else the gap between them.
    private static func distance(_ start: Date, _ end: Date, _ record: TripAlbumRecord) -> TimeInterval {
        if end < record.start { return record.start.timeIntervalSince(end) }
        if start > record.end { return start.timeIntervalSince(record.end) }
        return 0
    }
}

// MARK: - From an import

enum TripAlbumCandidates {
    /// The units an import put in Photos, as album candidates keyed by their Photos identifier. Capture
    /// time and camera come from the card's listing when it is still open, else from the import record.
    static func make(units: [[String]], unitCaptureDates: [Date?]?,
                     status: (String) -> ImportUnitStatus, item: (String) -> ImportItem?) -> [AlbumCandidate] {
        var seen: Set<String> = []
        var result: [AlbumCandidate] = []
        for (index, ids) in units.enumerated() {
            guard let first = ids.first, let asset = assetInPhotos(status(ids.joined(separator: "+"))),
                  seen.insert(asset).inserted else { continue }
            let primary = item(first)
            let recorded = unitCaptureDates.flatMap { index < $0.count ? $0[index] : nil }
            let date = ids.compactMap { item($0)?.captureDate }.min() ?? recorded
            let camera = primary.flatMap { AlbumCandidate($0).cameraName }
            result.append(AlbumCandidate(id: asset, captureDate: date, cameraName: camera))
        }
        return result
    }

    /// The Photos identifier of a unit that is in Photos (done, or in Photos with its RAW check open).
    static func assetInPhotos(_ status: ImportUnitStatus) -> String? {
        switch status {
        case .done(let asset?), .rawCheckPending(let asset), .inPhotosRAWUnconfirmed(let asset): return asset
        default: return nil
        }
    }
}

// MARK: - Remembered trip albums

enum TripAlbumRecords {
    static let defaultsKey = "tripAlbumRecords"
    static let limit = 60

    /// Records after adding `proposals`: a known title is widened to cover the new dates, a new title is
    /// added. Newest trips are kept when there are more than `limit`.
    static func merged(_ records: [TripAlbumRecord], adding proposals: [TripAlbumProposal]) -> [TripAlbumRecord] {
        var result = records
        for proposal in proposals {
            if let index = result.firstIndex(where: { $0.title.uppercased() == proposal.id }) {
                result[index].start = min(result[index].start, proposal.start)
                result[index].end = max(result[index].end, proposal.end)
            } else {
                result.append(TripAlbumRecord(title: proposal.title, start: proposal.start, end: proposal.end))
            }
        }
        result.sort { $0.end < $1.end }
        return Array(result.suffix(limit))
    }

    static func load(_ defaults: UserDefaults = .standard) -> [TripAlbumRecord] {
        guard let data = defaults.data(forKey: defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([TripAlbumRecord].self, from: data)) ?? []
    }

    static func save(_ records: [TripAlbumRecord], _ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}

// MARK: - Writing (additive)

enum TripAlbumRunner {
    /// Adds each proposal's photos to its album (found by title, created when missing). Photos already in
    /// an album are skipped. `ledger` holds what changed so far, so a stop part-way can still be undone.
    static func run(_ proposals: [TripAlbumProposal], writer: LTAlbumWriting, ledger: LTAlbumAddLedger,
                    isCancelled: () -> Bool = { false },
                    progress: (Int, Int) -> Void = { _, _ in }) async throws -> [LTAlbumAddResult] {
        let total = proposals.reduce(0) { $0 + $1.memberIDs.count }
        var before = 0
        for proposal in proposals where !proposal.memberIDs.isEmpty {
            _ = try await LTAlbumAdder.add(proposal.memberIDs, toAlbumTitled: proposal.title, writer: writer,
                                           isCancelled: isCancelled,
                                           progress: { done, _ in progress(before + done, total) },
                                           soFar: { ledger.update($0) })
            ledger.finishCurrent()
            before += proposal.memberIDs.count
        }
        return ledger.results
    }
}

// MARK: - Wording

enum TripAlbumWording {
    /// The done card's row: "Make an Album for 12–19 Dec", or "Make 3 Albums, One per Trip".
    static func rowTitle(_ plan: TripAlbumPlan, currentYear: Int, locale: Locale = .current) -> String {
        guard plan.proposals.count == 1, let only = plan.proposals.first else {
            return "Make \(plan.proposals.count.formatted()) Albums, One per Trip"
        }
        if only.extendsKnownTrip { return "Add to the Album \(NameInText.quoted(only.title))" }
        return "Make an Album for " + TripAlbumNaming.name(start: only.start, end: only.end, omittingYear: currentYear, locale: locale)
    }

    /// What tapping the row does (it opens a preview; nothing changes until its button). "Groups these photos
    /// by capture date. Nothing is added until you tap the button." left "the button" unclear.
    static func rowDetail(_ plan: TripAlbumPlan) -> String {
        let photos = plan.photoCount == 1 ? "this photo" : "these \(plan.photoCount.formatted()) photos"
        guard plan.proposals.count == 1, let only = plan.proposals.first else {
            return "Puts \(photos) in \(plan.proposals.count.formatted()) new albums by date. You see them before they are made."
        }
        if only.extendsKnownTrip { return "Adds \(photos) to it. You see them before anything is added." }
        return "Puts \(photos) in a new album. You see it before it is made."
    }

    /// The sheet's button: "Add 120 Photos to 1 Album", "Add 450 Photos to 4 Albums".
    static func buttonTitle(_ plan: TripAlbumPlan) -> String {
        let photos = plan.photoCount == 1 ? "1 Photo" : "\(plan.photoCount.formatted()) Photos"
        let albums = plan.proposals.count == 1 ? "1 Album" : "\(plan.proposals.count.formatted()) Albums"
        return "Add \(photos) to \(albums)"
    }

    /// "3 photos without a capture date are left out."
    static func undatedNote(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? "1 photo without a capture date is left out."
            : "\(count.formatted()) photos without a capture date are left out."
    }

    /// Where a proposal's photos go.
    static func destination(_ proposal: TripAlbumProposal, existsInPhotos: Bool) -> String {
        if proposal.extendsKnownTrip { return "Adds to the trip album from an earlier card" }
        return existsInPhotos ? "Adds to your album with this name" : "New album"
    }

    static let explanation = "This changes album membership only. No photo is moved, edited or deleted, and photos already in an album are skipped. You can undo it."

    /// The Undo banner after the add.
    static func done(_ results: [LTAlbumAddResult]) -> String {
        LTUndoWording.message(results, subjects: true)
    }

    /// After Undo: "Took 120 photos out of the albums again."
    static func undone(_ removed: Int) -> String {
        "Took \(removed == 1 ? "1 photo" : "\(removed.formatted()) photos") out of the albums again."
    }
}
