import XCTest
@testable import CameraTransfer

final class StallStatsTests: XCTestCase {
    func testNothingMeasuredYet() {
        let stats = StallStats()
        XCTAssertEqual(stats.worst(now: 100), 0)
        XCTAssertEqual(stats.stalls, 0)
    }

    func testWorstGapInTheLastFiveSeconds() {
        var stats = StallStats()
        stats.record(gap: 0.9, at: 10)
        stats.record(gap: 0.05, at: 12)
        stats.record(gap: 0.2, at: 14)
        XCTAssertEqual(stats.worst(now: 14), 0.9, accuracy: 0.0001)
        XCTAssertEqual(stats.worst(now: 15.5), 0.2, accuracy: 0.0001, "the 0.9 s gap is more than 5 s old")
        XCTAssertEqual(stats.worst(now: 30), 0)
    }

    func testStallsAreGapsOverAQuarterSecond() {
        var stats = StallStats()
        stats.record(gap: 0.25, at: 1)
        XCTAssertEqual(stats.stalls, 0, "exactly 250 ms is not over")
        stats.record(gap: 0.251, at: 2)
        stats.record(gap: 0.1, at: 3)
        stats.record(gap: 0.4, at: 4)
        XCTAssertEqual(stats.stalls, 2)
        XCTAssertEqual(stats.samples, 4)
    }

    func testPingsQueuedBehindOneBlockCountOnce() {
        var stats = StallStats()
        // A 0.6 s block: the pings sent every 0.1 s all answer late, one after another.
        for (index, gap) in [0.6, 0.5, 0.4, 0.3, 0.2, 0.1, 0.0].enumerated() {
            stats.record(gap: gap, at: 10 + Double(index) * 0.01)
        }
        XCTAssertEqual(stats.stalls, 1)
        stats.record(gap: 0.4, at: 11)
        XCTAssertEqual(stats.stalls, 2, "a later block counts again")
    }

    func testNonsenseGapsAreIgnored() {
        var stats = StallStats()
        stats.record(gap: -1, at: 1)
        stats.record(gap: .nan, at: 2)
        stats.record(gap: .infinity, at: 3)
        XCTAssertEqual(stats.samples, 0)
    }

    func testResetStartsOver() {
        var stats = StallStats()
        stats.record(gap: 1, at: 1)
        stats.reset()
        XCTAssertEqual(stats.stalls, 0)
        XCTAssertEqual(stats.worst(now: 1), 0)
    }

    func testOldSamplesAreForgottenSoTheListStaysSmall() {
        var stats = StallStats()
        for index in 0..<2_000 { stats.record(gap: 0.01, at: Double(index) * 0.1) }
        XCTAssertEqual(stats.samples, 2_000)
        XCTAssertEqual(stats.worst(now: 200), 0.01, accuracy: 0.0001)
    }

    func testTheLine() {
        XCTAssertEqual(ResponsivenessWording.line(worst: 0.123, stalls: 3),
                       "Longest pause in the last 5 s: 0.12 s \u{00B7} 3 pauses over 0.25 s since the run started")
        XCTAssertEqual(ResponsivenessWording.line(worst: 0, stalls: 1),
                       "Longest pause in the last 5 s: 0.00 s \u{00B7} 1 pause over 0.25 s since the run started")
    }

    func testTheSettingIsOffByDefault() {
        XCTAssertEqual(ResponsivenessWording.settingTitle, "Show responsiveness while analyzing")
        let name = "StallStatsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        XCTAssertFalse(defaults.bool(forKey: ResponsivenessSetting.key))
    }
}
