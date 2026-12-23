import Foundation

/// Sample screen "cull-best-days": the day list with every state, from made-up days counted back from today.
/// Synthetic identifiers only; nothing is read from Photos and nothing is saved.
@MainActor
enum BestDaysSamples {
    static func runner(now: Date = Date(), calendar: Calendar = .current) -> BestDaysRunner {
        let today = calendar.startOfDay(for: now)
        func key(_ daysAgo: Int) -> BestDayKey {
            BestDayKey(calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today, calendar: calendar)
        }
        func picks(_ count: Int, _ tag: String) -> [CullContentID] {
            (1...count).map { CullContentID(rawValue: ($0 % 7 == 0 ? "V|" : "P|") + "sample-\(tag)-\($0)") }
        }
        let ran = calendar.date(byAdding: .hour, value: -3, to: now) ?? now
        let version = FrameAnalysis.currentVersion
        let records = [
            BestDayRecord(day: key(3), ranAt: ran, analysisVersion: version, photoCount: 318, picks: picks(14, "a")),
            BestDayRecord(day: key(4), ranAt: ran, analysisVersion: version, photoCount: 200, picks: picks(9, "b")),
            BestDayRecord(day: key(9), ranAt: ran, analysisVersion: version - 1, photoCount: 86, picks: picks(6, "c")),
        ]
        let queue = BestDayQueue(entries: [
            .init(day: key(0), status: .waiting),
            .init(day: key(1), status: .waiting),
            .init(day: key(2), status: .running),
            .init(day: key(5), status: .stopped(BestDaysWording.interrupted)),
            .init(day: key(6), status: .failed(BestDaysWording.cannotRead)),
        ])
        let counts: [BestDayKey: Int] = [
            key(0): 42, key(1): 156, key(2): 400, key(3): 318, key(4): 212, key(5): 97,
            key(6): 23, key(7): 240, key(8): 64, key(9): 86, key(11): 131,
        ]
        return BestDaysRunner(sample: BestOfDayModel(), queue: queue, records: records, counts: counts,
                              selection: [key(7), key(11)], progress: (done: 120, total: 400))
    }
}
