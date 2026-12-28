import XCTest
@testable import CameraTransfer

/// The Apple Watch app's shared model, wording and rules (WatchShared/), and the phone's snapshot builder.
/// Everything the wrist says is decided in these pure functions, so it is tested here.
final class WatchSharedTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)
    private let us = Locale(identifier: "en_US")

    private func job(_ state: WatchRunState = .running, fraction: Double? = 0.62, done: Int = 1240, total: Int = 2000,
                     left: Double? = 720, kind: WatchJobKind = .importing, id: String = "cardImport|2|") -> WatchJob {
        WatchJob(id: id, kind: kind, state: state, source: "From OM-3", fraction: fraction, done: done, total: total,
                 secondsLeft: left, failures: 0, allowed: [.pause, .stop])
    }

    private func status(_ jobs: [WatchJob], at date: Date? = nil, sequence: Int = 1) -> WatchStatus {
        WatchStatus(sentAt: date ?? t0, sequence: sequence, jobs: jobs)
    }

    // MARK: Encoding

    func testRoundTrip() throws {
        let battery = WatchBattery(name: "OM-3", percent: 80, step: nil, onExternalPower: false, connected: true, readAt: t0)
        let original = WatchStatus(sentAt: t0, sequence: 7, phoneInBackground: true,
                                   jobs: [job(), job(.finished, fraction: 1, id: "history|x")],
                                   batteries: [battery, WatchBattery(name: "A7CR", step: "2/3", connected: false, readAt: t0)],
                                   remoteReady: true)
        let data = try XCTUnwrap(WatchWire.encode(original))
        XCTAssertEqual(WatchWire.decode(WatchStatus.self, from: data), original)
        let payload = try XCTUnwrap(WatchWire.payload(status: original))
        XCTAssertEqual(WatchWire.status(from: payload), original)
        XCTAssertNil(WatchWire.status(from: ["status": "not data"]))
        XCTAssertNil(WatchWire.status(from: [:]))
    }

    func testOldAndUnknownPayloadsStillDecode() throws {
        let empty = try XCTUnwrap(WatchWire.decode(WatchStatus.self, from: Data("{}".utf8)))
        XCTAssertEqual(empty.version, 0)
        XCTAssertTrue(empty.jobs.isEmpty)
        XCTAssertFalse(empty.remoteReady)

        let json = """
        {"version": 9, "sentAt": 1777645805, "futureField": [1,2,3],
         "jobs": [{"id": "a", "state": "flying", "kind": "hologram", "done": 5, "total": 10,
                   "allowed": ["pause", "teleport", "stop"], "extra": true},
                  {"state": "running"}],
         "batteries": [{"name": "OM-3"}]}
        """
        let decoded = try XCTUnwrap(WatchWire.decode(WatchStatus.self, from: Data(json.utf8)))
        XCTAssertEqual(decoded.version, 9)
        XCTAssertEqual(decoded.jobs.count, 2)
        XCTAssertEqual(decoded.jobs[0].state, .unknown)
        XCTAssertEqual(decoded.jobs[0].kind, .other)
        XCTAssertEqual(decoded.jobs[0].allowed, [.pause, .stop], "an unknown command is dropped")
        XCTAssertEqual(decoded.jobs[1].id, "job")
        XCTAssertEqual(decoded.jobs[1].state, .running)
        XCTAssertEqual(decoded.batteries.first?.name, "OM-3")
        XCTAssertFalse(decoded.batteries[0].connected)
        XCTAssertEqual(decoded.sentAt, t0)
    }

    func testNewerAndAge() {
        let a = status([], at: t0, sequence: 3)
        XCTAssertTrue(status([], at: t0.addingTimeInterval(1), sequence: 1).isNewer(than: a))
        XCTAssertTrue(status([], at: t0, sequence: 4).isNewer(than: a))
        XCTAssertFalse(a.isNewer(than: a))
        XCTAssertEqual(a.age(at: t0.addingTimeInterval(42)), 42)
        XCTAssertEqual(a.age(at: t0.addingTimeInterval(-5)), 0, "a clock a little behind is never a negative age")
    }

    // MARK: Wording

    func testPercent() {
        XCTAssertEqual(WatchWording.percent(fraction: 0.626, state: .running), "62%")
        XCTAssertEqual(WatchWording.percent(fraction: 0.57, state: .running), "57%", "floating point must not turn 57% into 56%")
        XCTAssertEqual(WatchWording.percent(fraction: 0.29, state: .running), "29%")
        XCTAssertEqual(WatchWording.percent(fraction: 0, state: .running), "0%")
        XCTAssertEqual(WatchWording.percent(fraction: -3, state: .running), "0%")
        XCTAssertEqual(WatchWording.percent(fraction: 0.999, state: .running), "99%")
        XCTAssertEqual(WatchWording.percent(fraction: 1, state: .running), "99%", "never 100% before the job says it is done")
        XCTAssertEqual(WatchWording.percent(fraction: 0.4, state: .finished), "100%")
        XCTAssertNil(WatchWording.percent(fraction: nil, state: .running))
        XCTAssertNil(WatchWording.percent(fraction: .nan, state: .running))
    }

    func testCount() {
        XCTAssertEqual(WatchWording.count(done: 1204, total: 2000, locale: us), "1,204 of 2,000")
        XCTAssertEqual(WatchWording.count(done: 5000, total: 2000, locale: us), "2,000 of 2,000")
        XCTAssertEqual(WatchWording.count(done: -4, total: 10, locale: us), "0 of 10")
        XCTAssertNil(WatchWording.count(done: 3, total: 0, locale: us))
        XCTAssertEqual(WatchWording.photos(1, locale: us), "1 photo")
        XCTAssertEqual(WatchWording.photos(1204, locale: us), "1,204 photos")
    }

    func testTimeLeft() {
        XCTAssertEqual(WatchWording.timeLeft(seconds: 720), "About 12 min left")
        XCTAssertEqual(WatchWording.timeLeft(seconds: 30), "Less than a minute left")
        XCTAssertEqual(WatchWording.timeLeft(seconds: 3900), "About 1 h 5 min left")
        XCTAssertEqual(WatchWording.timeLeft(seconds: 7200), "About 2 h left")
        XCTAssertEqual(WatchWording.timeLeft(seconds: 3580), "About 1 h left")
        XCTAssertNil(WatchWording.timeLeft(seconds: nil))
        XCTAssertNil(WatchWording.timeLeft(seconds: 0))
        XCTAssertNil(WatchWording.timeLeft(seconds: -5))
        XCTAssertNil(WatchWording.timeLeft(seconds: .nan))
        XCTAssertNil(WatchWording.timeLeft(seconds: .infinity))
    }

    func testUpdatedAndAgo() {
        XCTAssertEqual(WatchWording.updated(age: 3), "Updated just now")
        XCTAssertEqual(WatchWording.updated(age: 20), "Updated 20 s ago")
        XCTAssertEqual(WatchWording.updated(age: 59.9), "Updated 59 s ago")
        XCTAssertEqual(WatchWording.updated(age: 125), "Updated 2 min ago")
        XCTAssertEqual(WatchWording.updated(age: 3 * 3600 + 30), "Updated 3 h ago")
        XCTAssertEqual(WatchWording.updated(age: 3 * 86_400), "Updated 3 d ago")
        XCTAssertEqual(WatchWording.ago(-10), "0 s ago")
        XCTAssertEqual(WatchWording.ago(.infinity), "0 s ago")
    }

    func testFailuresAndEndMessage() {
        XCTAssertNil(WatchWording.failures(0))
        XCTAssertEqual(WatchWording.failures(1), "1 item couldn\u{2019}t be imported")
        XCTAssertEqual(WatchWording.failures(3), "3 items couldn\u{2019}t be imported")
        XCTAssertEqual(WatchWording.endMessage(added: 412, left: 320, source: "OM-3", locale: us),
                       "412 photos stay in Photos. The other 320 stay on OM-3 and are not imported.")
        XCTAssertEqual(WatchWording.endMessage(added: 1, left: 1_200, source: nil, locale: us),
                       "1 photo stays in Photos. The other 1,200 stay on the card and are not imported.")
        XCTAssertEqual(WatchWording.endMessage(added: nil, left: nil, source: nil),
                       "What is already in Photos stays there. The rest is not imported.")
        XCTAssertEqual(WatchWording.idleSentence, "Nothing running. Start an import on your iPhone.")
    }

    func testReplies() {
        for command in WatchCommand.allCases {
            XCTAssertFalse(WatchWording.reply(for: command, ok: true).isEmpty)
            XCTAssertNotEqual(WatchWording.reply(for: command, ok: true), WatchWording.reply(for: command, ok: false))
        }
        XCTAssertEqual(WatchCommand.stop.title, "End import")
        XCTAssertTrue(WatchCommand.stop.needsConfirmation)
        XCTAssertFalse(WatchCommand.pause.needsConfirmation)
        XCTAssertFalse(WatchCommand.pressShutter.needsConfirmation)
    }

    // MARK: Staleness

    func testFreshness() {
        typealias S = WatchStaleness
        XCTAssertEqual(S.freshness(state: .running, age: 5), .live)
        XCTAssertEqual(S.freshness(state: .running, age: 15), .stale)
        XCTAssertEqual(S.freshness(state: .running, age: 59.9), .stale)
        XCTAssertEqual(S.freshness(state: .running, age: 60), .lost)
        XCTAssertEqual(S.freshness(state: .preparing, age: 600), .lost)
        XCTAssertEqual(S.freshness(state: .waiting, age: 600), .lost)
        // States that do not change are never "not updating".
        XCTAssertEqual(S.freshness(state: .paused, age: 3600), .live)
        XCTAssertEqual(S.freshness(state: .needsYou, age: 3600), .live)
        XCTAssertEqual(S.freshness(state: .finished, age: 3600), .live)
    }

    func testPresentationOfARunningJob() {
        let fresh = WatchWording.present(job: job(), age: 3, phoneInBackground: false, locale: us)
        XCTAssertEqual(fresh.headline, "Importing")
        XCTAssertEqual(fresh.percent, "62%")
        XCTAssertEqual(fresh.count, "1,240 of 2,000")
        XCTAssertEqual(fresh.timeLeft, "About 12 min left")
        XCTAssertNil(fresh.updated)
        XCTAssertFalse(fresh.isDimmed)
        XCTAssertEqual(fresh.ringFraction ?? -1, 0.62, accuracy: 0.0001)
        XCTAssertEqual(fresh.accessibilitySummary, "Importing, From OM-3, 62 percent, 1,240 of 2,000, about 12 min left")

        let stale = WatchWording.present(job: job(), age: 20, phoneInBackground: false, locale: us)
        XCTAssertEqual(stale.headline, "Importing")
        XCTAssertNil(stale.timeLeft, "a time left is only true while the numbers are current")
        XCTAssertEqual(stale.updated, "Updated 20 s ago")
        XCTAssertTrue(stale.isDimmed)
        XCTAssertEqual(stale.tone, .dim)
        XCTAssertEqual(stale.percent, "62%")
    }

    func testPresentationWhenThePhoneWentQuiet() {
        let lost = WatchWording.present(job: job(), age: 90, phoneInBackground: false, locale: us)
        XCTAssertEqual(lost.headline, "Not updating")
        XCTAssertEqual(lost.notice, WatchWording.lostDetail)
        XCTAssertEqual(lost.percent, "62%", "the last number stays, dimmed, with its age")
        XCTAssertEqual(lost.updated, "Updated 1 min ago")
        XCTAssertNil(lost.timeLeft)
        XCTAssertTrue(lost.isDimmed)
        XCTAssertTrue(lost.accessibilitySummary.contains("last seen at 62 percent"))

        let background = WatchWording.present(job: job(), age: 90, phoneInBackground: true, locale: us)
        XCTAssertEqual(background.notice, WatchWording.lostInBackground)
    }

    func testPresentationOfOtherStates() {
        let paused = WatchWording.present(job: job(.paused, left: nil), age: 400, phoneInBackground: false, locale: us)
        XCTAssertEqual(paused.headline, "Paused")
        XCTAssertFalse(paused.isDimmed)
        XCTAssertEqual(paused.updated, "Updated 6 min ago")

        let done = WatchWording.present(job: job(.finished, fraction: 1, left: nil), age: 30, phoneInBackground: false, locale: us)
        XCTAssertEqual(done.headline, "Finished")
        XCTAssertEqual(done.percent, "100%")
        XCTAssertEqual(done.tone, .good)

        let needs = WatchWording.present(job: job(.needsYou, left: nil), age: 2, phoneInBackground: false, locale: us)
        XCTAssertEqual(needs.headline, "Needs You")
        XCTAssertEqual(needs.notice, "Open Photo Super App on your iPhone.")
        XCTAssertEqual(needs.tone, .attention)

        var failed = job(.partlyDone, left: nil)
        failed.failures = 3
        let partly = WatchWording.present(job: failed, age: 2, phoneInBackground: false, locale: us)
        XCTAssertEqual(partly.failures, "3 items couldn\u{2019}t be imported")

        let unknown = WatchWording.present(job: job(.unknown, left: nil), age: 2, phoneInBackground: false, locale: us)
        XCTAssertEqual(unknown.headline, "Check your iPhone")

        let noMeasure = WatchWording.present(job: job(fraction: nil, done: 0, total: 0, left: nil), age: 2, phoneInBackground: false, locale: us)
        XCTAssertNil(noMeasure.percent, "no measure, no made-up number")
        XCTAssertNil(noMeasure.ringFraction)
    }

    func testVisibleJobsAndPrimary() {
        let running = job(.running, id: "a")
        let finished = job(.finished, id: "b")
        let attention = job(.needsYou, id: "c")
        let snapshot = status([finished, running, attention])
        XCTAssertEqual(snapshot.visibleJobs(at: t0).map(\.id), ["c", "a", "b"])
        XCTAssertEqual(snapshot.primaryJob(at: t0)?.id, "c")
        // An outcome leaves ten minutes after it was sent; work in progress stays.
        let later = t0.addingTimeInterval(WatchStaleness.resultLifetime + 1)
        XCTAssertEqual(snapshot.visibleJobs(at: later).map(\.id), ["c", "a"])
        XCTAssertNil(status([]).primaryJob(at: t0))
        XCTAssertNil(status([finished]).primaryJob(at: later))
    }

    func testBatteryWording() {
        let live = WatchBattery(name: "OM-3", percent: 80, connected: true, readAt: t0)
        XCTAssertEqual(WatchWording.batteryValue(live), "80%")
        XCTAssertEqual(WatchWording.batteryNote(live, now: t0.addingTimeInterval(30)), "Connected")
        XCTAssertEqual(WatchWording.batteryNote(live, now: t0.addingTimeInterval(600)), "Read 10 min ago")
        let old = WatchBattery(name: "A7CR", step: "2/3", connected: false, readAt: t0)
        XCTAssertEqual(WatchWording.batteryValue(old), "2/3")
        XCTAssertEqual(WatchWording.batteryNote(old, now: t0.addingTimeInterval(7200)), "Last seen 2 h ago")
        XCTAssertEqual(WatchWording.batteryValue(WatchBattery(name: "X", connected: true, readAt: t0)), "\u{2014}")
        XCTAssertTrue(WatchBattery(name: "X", percent: 15, connected: true, readAt: t0).isLow)
        XCTAssertFalse(WatchBattery(name: "X", percent: 15, onExternalPower: true, connected: true, readAt: t0).isLow)
        XCTAssertEqual(WatchWording.batteryAccessibility(live, now: t0), "OM-3 battery, 80 percent, connected")
    }

    // MARK: Send policy (throttle)

    func testPolicyFirstSendGoesEverywhere() {
        var policy = WatchSendPolicy()
        let decision = policy.decide(status([job()], at: t0), reachable: true, now: t0)
        XCTAssertEqual(decision, .init(message: true, context: true))
        var unreachable = WatchSendPolicy()
        XCTAssertEqual(unreachable.decide(status([job()], at: t0), reachable: false, now: t0), .init(message: false, context: true))
    }

    func testPolicyDoesNotRepeatItself() {
        var policy = WatchSendPolicy()
        _ = policy.decide(status([job()], at: t0), reachable: true, now: t0)
        XCTAssertTrue(policy.decide(status([job()], at: t0.addingTimeInterval(0.5)), reachable: true, now: t0.addingTimeInterval(0.5)).isNothing)
        XCTAssertTrue(policy.decide(status([job()], at: t0.addingTimeInterval(3)), reachable: true, now: t0.addingTimeInterval(3)).isNothing)
    }

    func testPolicyProgressSteps() {
        var policy = WatchSendPolicy()
        _ = policy.decide(status([job(fraction: 0.500, done: 1000)], at: t0), reachable: true, now: t0)
        // A small step after a second: a message, not yet a context.
        let small = policy.decide(status([job(fraction: 0.505, done: 1010)], at: t0), reachable: true, now: t0.addingTimeInterval(1.2))
        XCTAssertEqual(small, .init(message: true, context: false))
        // Another half percent: now one percent since the context.
        let step = policy.decide(status([job(fraction: 0.512, done: 1024)], at: t0), reachable: true, now: t0.addingTimeInterval(2.4))
        XCTAssertTrue(step.context)
        XCTAssertTrue(step.message)
    }

    func testPolicyHeartbeatKeepsAgeTrueWhileRunning() {
        var policy = WatchSendPolicy()
        _ = policy.decide(status([job()], at: t0), reachable: true, now: t0)
        let beat = policy.decide(status([job()], at: t0), reachable: true, now: t0.addingTimeInterval(5.1))
        XCTAssertEqual(beat, .init(message: true, context: true))
        // A paused job does not change, so it is not repeated.
        var quiet = WatchSendPolicy()
        _ = quiet.decide(status([job(.paused)], at: t0), reachable: true, now: t0)
        XCTAssertTrue(quiet.decide(status([job(.paused)], at: t0), reachable: true, now: t0.addingTimeInterval(60)).isNothing)
    }

    func testPolicyStateChangesGoAtOnce() {
        var policy = WatchSendPolicy()
        _ = policy.decide(status([job(.running)], at: t0), reachable: true, now: t0)
        let paused = policy.decide(status([job(.paused)], at: t0), reachable: true, now: t0.addingTimeInterval(0.1))
        XCTAssertEqual(paused, .init(message: true, context: true))
        var failures = job(.paused)
        failures.failures = 1
        XCTAssertFalse(policy.decide(status([failures], at: t0), reachable: true, now: t0.addingTimeInterval(0.2)).isNothing, "a failure count change is sent")
        var withRemote = status([failures], at: t0)
        withRemote.remoteReady = true
        XCTAssertFalse(policy.decide(withRemote, reachable: true, now: t0.addingTimeInterval(0.3)).isNothing)
        var background = withRemote
        background.phoneInBackground = true
        XCTAssertFalse(policy.decide(background, reachable: true, now: t0.addingTimeInterval(0.4)).isNothing, "going to the background is sent before iOS may suspend the app")
    }

    func testPolicyNeverSendsMessagesFasterThanOnceASecond() {
        var policy = WatchSendPolicy()
        var messages = 0
        var contexts = 0
        // Progress every 0.1 s for 10 s, 0.3% each: about 1 s of messages, 5 s of heartbeats.
        for step in 0..<100 {
            let now = t0.addingTimeInterval(Double(step) * 0.1)
            let fraction = 0.1 + Double(step) * 0.003
            let decision = policy.decide(status([job(fraction: fraction, done: step * 10)], at: now), reachable: true, now: now)
            if decision.message { messages += 1 }
            if decision.context { contexts += 1 }
        }
        XCTAssertLessThanOrEqual(messages, 11, "at most one message a second")
        XCTAssertGreaterThanOrEqual(messages, 8)
        XCTAssertLessThanOrEqual(contexts, 11)
        XCTAssertGreaterThanOrEqual(contexts, 3)
    }

    func testPolicyResetSendsAgain() {
        var policy = WatchSendPolicy()
        let snapshot = status([job()], at: t0)
        _ = policy.decide(snapshot, reachable: true, now: t0)
        policy.reset()
        XCTAssertEqual(policy.decide(snapshot, reachable: true, now: t0.addingTimeInterval(0.1)), .init(message: true, context: true))
    }

    // MARK: Commands and events

    func testCommandsOnTheWire() throws {
        let request = WatchCommandRequest(id: "r1", command: .stop, jobID: "cardImport|2|", sentAt: t0)
        let payload = try XCTUnwrap(WatchWire.payload(command: request))
        XCTAssertEqual(WatchWire.command(from: payload), request)
        XCTAssertTrue(request.isCurrent(at: t0.addingTimeInterval(10)))
        XCTAssertFalse(request.isCurrent(at: t0.addingTimeInterval(31)), "an old command is refused, never run late")
        XCTAssertFalse(request.isCurrent(at: t0.addingTimeInterval(-31)))
        let reply = WatchCommandReply(id: "r1", ok: true, message: "Import ended.")
        XCTAssertEqual(WatchWire.reply(from: try XCTUnwrap(WatchWire.payload(reply: reply))), reply)
        // A command word this version does not know does not decode into a real command.
        let unknown = #"{"id":"x","command":"format card","sentAt":1}"#
        XCTAssertNil(WatchWire.decode(WatchCommandRequest.self, from: Data(unknown.utf8)))
    }

    func testCommandMapping() {
        XCTAssertEqual(WatchSnapshotBuilder.control(for: .pause), .pause)
        XCTAssertEqual(WatchSnapshotBuilder.control(for: .resume), .resume)
        XCTAssertEqual(WatchSnapshotBuilder.control(for: .stop), .endImport)
        XCTAssertNil(WatchSnapshotBuilder.control(for: .pressShutter))
        for control in [ActivityControl.pause, .resume, .endImport] {
            let command = WatchSnapshotBuilder.command(for: control)
            XCTAssertEqual(WatchSnapshotBuilder.control(for: command), control)
        }
        // Ending is the only one that asks first, on the wrist as on the phone.
        XCTAssertEqual(WatchCommand.allCases.filter(\.needsConfirmation), [.stop])
        XCTAssertEqual(ActivityControl.endImport.asksFirst, WatchCommand.stop.needsConfirmation)
    }

    func testEvents() {
        let before = status([job(.running, id: "a")], at: t0)
        let after = status([job(.finished, fraction: 1, id: "a")], at: t0.addingTimeInterval(4))
        let found = WatchEventDetector.events(from: before, to: after)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.kind, .finished)
        XCTAssertTrue(found.first?.kind.isGood ?? false)
        XCTAssertEqual(WatchWording.eventTitle(found[0]), "Import finished")
        // The same state again is not news.
        XCTAssertTrue(WatchEventDetector.events(from: after, to: status([job(.finished, id: "a")], at: t0.addingTimeInterval(9))).isEmpty)
        // Running and paused are not events.
        XCTAssertTrue(WatchEventDetector.events(from: nil, to: before).isEmpty)
        let needs = WatchEventDetector.events(from: before, to: status([job(.needsYou, id: "a")], at: t0.addingTimeInterval(5)))
        XCTAssertEqual(needs.first?.kind, .needsYou)
        XCTAssertFalse(needs.first?.kind.isGood ?? true)
        XCTAssertEqual(WatchWording.eventTitle(needs[0]), "Import needs you")
        // An event survives the wire.
        let data = WatchWire.encode(found[0])
        XCTAssertEqual(data.flatMap { WatchWire.decode(WatchEvent.self, from: $0) }, found[0])
    }

    // MARK: The phone's snapshot builder

    private func item(_ kind: ActivityKind, title: String, status: StatusKind = .running, progress: Double? = 0.5,
                      detail: String? = "From OM-3", source: ActivitySource = .model, instance: String = "") -> ActivityItem {
        ActivityItem(kind: kind, source: source, instance: instance, title: title, detail: detail, progress: progress,
                     status: status, place: .importList, startedAt: t0)
    }

    func testCountsAreReadFromTheTitle() {
        let counts = WatchSnapshotBuilder.counts(inTitle:)
        XCTAssertEqual(counts("Importing 12 of 80")?.done, 12)
        XCTAssertEqual(counts("Importing 12 of 80")?.total, 80)
        XCTAssertEqual(counts("Importing 412 of 732 \u{00B7} step 1 of 2")?.done, 412)
        XCTAssertEqual(counts("Importing 412 of 732 \u{00B7} step 1 of 2")?.total, 732)
        XCTAssertEqual(counts("Downloading 1,204 of 2,000")?.done, 1204)
        XCTAssertEqual(counts("Downloading 1,204 of 2,000")?.total, 2000)
        XCTAssertNil(counts("Importing 412 \u{00B7} step 1 of 2"), "step 1 of 2 is not a count of items")
        XCTAssertNil(counts("Paused \u{00B7} 22 left to import"))
        XCTAssertNil(counts("Importing"))
        XCTAssertEqual(counts("Importing 90 of 80")?.done, 80, "never more done than the total")
    }

    func testImporterJobCarriesControlsFailuresAndCounts() {
        var context = WatchSnapshotBuilder.Context()
        context.importFailures = 2
        context.endCounts = (added: 400, left: 332)
        context.cardName = "OM-3"
        context.secondsLeft = { _ in 600 }
        let running = item(.cardImport, title: "Importing 412 of 732", progress: 0.56)
        let status = WatchSnapshotBuilder.build(items: [running], context: context, now: t0)
        let job = status.jobs[0]
        XCTAssertEqual(job.kind, .importing)
        XCTAssertEqual(job.state, .running)
        XCTAssertEqual(job.done, 412)
        XCTAssertEqual(job.total, 732)
        XCTAssertEqual(job.fraction ?? 0, 0.56, accuracy: 0.0001)
        XCTAssertEqual(job.failures, 2)
        XCTAssertEqual(job.allowed, [.pause, .stop])
        XCTAssertEqual(job.addedCount, 400)
        XCTAssertEqual(job.leftCount, 332)
        XCTAssertEqual(job.sourceName, "OM-3")
        XCTAssertEqual(job.secondsLeft, 600)
        XCTAssertEqual(job.id, running.id)

        let paused = item(.cardImport, title: "Paused \u{00B7} 22 left to import", status: .paused, progress: nil)
        let pausedJob = WatchSnapshotBuilder.jobs(items: [paused], context: context)[0]
        XCTAssertEqual(pausedJob.state, .paused)
        XCTAssertEqual(pausedJob.allowed, [.resume, .stop])
        XCTAssertNil(pausedJob.secondsLeft)
    }

    func testOtherWorkHasNoControlsAndNoImporterCounts() {
        var context = WatchSnapshotBuilder.Context()
        context.importFailures = 5
        let download = item(.wifiDownload, title: "Downloading 3 of 10", instance: "olympus")
        let analysis = item(.cullAnalysis, title: "Analyzing 40 of 400", detail: nil)
        let jobs = WatchSnapshotBuilder.jobs(items: [download, analysis], context: context)
        XCTAssertEqual(jobs.map(\.kind), [.download, .analysis])
        XCTAssertEqual(jobs.map(\.allowed), [[], []], "the watch cannot pause a download or an analysis")
        XCTAssertEqual(jobs.map(\.failures), [0, 0])
        XCTAssertNil(jobs[0].addedCount)
        // An import reported by a background task, not by the importer, has no controls either.
        let background = item(.cardImport, title: "Importing", source: .backgroundWork)
        XCTAssertEqual(WatchSnapshotBuilder.jobs(items: [background], context: context)[0].allowed, [])
    }

    func testSonyReceiverIsLeftOut() {
        let receiver = item(.sonyReceiver, title: "Sony receiver on", progress: nil)
        XCTAssertTrue(WatchSnapshotBuilder.jobs(items: [receiver], context: .init()).isEmpty)
    }

    func testTablesCoverEverything() {
        for kind in ActivityKind.allCases {
            XCTAssertTrue(WatchSnapshotBuilder.kinds[kind] != nil || WatchSnapshotBuilder.leftOut.contains(kind), "\(kind) has no watch kind")
        }
        for status in StatusKind.allCases {
            XCTAssertNotNil(WatchSnapshotBuilder.states[status], "\(status) has no watch state")
            XCTAssertNotEqual(WatchSnapshotBuilder.state(for: status), .unknown)
        }
        // Every state the phone can send has wording.
        for state in WatchRunState.allCases {
            let text = WatchWording.present(job: WatchJob(id: "x", kind: .importing, state: state), age: 1, phoneInBackground: false, locale: us)
            XCTAssertFalse(text.headline.isEmpty)
        }
    }

    func testBatteriesFromStatuses() {
        func status(_ percent: Int?, level: BatteryCoarseLevel? = nil, connection: CameraBatteryState.Connection) -> CameraBatteryStatus {
            CameraBatteryStatus(reading: BatteryReading(percent: percent, level: level, externalPower: nil, source: .bluetooth, raw: "x", date: t0),
                                isStale: false, connection: connection, allReadings: [], availability: .readable("x"), disagreement: nil)
        }
        let none = CameraBatteryStatus(reading: nil, isStale: false, connection: .never, allReadings: [], availability: .readable("x"), disagreement: nil)
        let list = WatchSnapshotBuilder.batteries([
            (name: "OM-3", status: status(80, connection: .connected)),
            (name: "A7CR", status: status(nil, level: .twoThirds, connection: .lastSeen(t0))),
            (name: "GR IV", status: none),
        ])
        XCTAssertEqual(list.map(\.name), ["OM-3", "A7CR"], "a camera with no reading is not listed")
        XCTAssertEqual(list[0].percent, 80)
        XCTAssertTrue(list[0].connected)
        XCTAssertEqual(list[1].step, "2/3")
        XCTAssertNil(list[1].percent)
        XCTAssertFalse(list[1].connected)
    }

    func testResultsStayAfterTheActivityListDropsThem() {
        var retention = WatchResultRetention()
        let done = job(.finished, fraction: 1, id: "cullAnalysis|2|")
        XCTAssertTrue(retention.update(current: [done], now: t0).isEmpty, "still in the list: nothing to add")
        let kept = retention.update(current: [], now: t0.addingTimeInterval(8))
        XCTAssertEqual(kept.map(\.id), ["cullAnalysis|2|"])
        XCTAssertEqual(retention.update(current: [], now: t0.addingTimeInterval(599)).count, 1)
        XCTAssertTrue(retention.update(current: [], now: t0.addingTimeInterval(601)).isEmpty, "ten minutes, then gone")
        // The same job starting again replaces its old result.
        var again = WatchResultRetention()
        _ = again.update(current: [done], now: t0)
        _ = again.update(current: [job(.running, id: "cullAnalysis|2|")], now: t0.addingTimeInterval(20))
        XCTAssertTrue(again.update(current: [], now: t0.addingTimeInterval(30)).isEmpty)
        // An outcome added by hand (an import's history entry).
        var manual = WatchResultRetention()
        manual.add(job(.finished, id: "history|1"), at: t0)
        XCTAssertEqual(manual.update(current: [], now: t0.addingTimeInterval(5)).map(\.id), ["history|1"])
    }

    // MARK: Project wiring (read from the repository, like the offline scanners)

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func swiftFiles(in folder: String) -> [URL] {
        let url = repoRoot.appendingPathComponent(folder, isDirectory: true)
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
    }

    func testSharedFolderIsPlatformNeutral() throws {
        let files = swiftFiles(in: "WatchShared")
        XCTAssertGreaterThanOrEqual(files.count, 3)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let imports = text.split(separator: "\n").filter { $0.hasPrefix("import ") }.map { String($0) }
            XCTAssertTrue(imports.allSatisfy { $0 == "import Foundation" }, "\(file.lastPathComponent) imports \(imports)")
        }
    }

    func testWatchAppUsesOnlyLocalFrameworks() throws {
        let allowed: Set<String> = ["import SwiftUI", "import Foundation", "import Observation", "import WatchKit", "import WatchConnectivity"]
        let files = swiftFiles(in: "CameraTransferWatch")
        XCTAssertGreaterThanOrEqual(files.count, 8)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") where line.hasPrefix("import ") {
                XCTAssertTrue(allowed.contains(String(line)), "\(file.lastPathComponent): \(line)")
            }
        }
    }

    func testWatchTargetIsInTheProjectAndFollowsTheAppsVersion() throws {
        let project = try String(contentsOf: repoRoot.appendingPathComponent("CameraTransfer.xcodeproj/project.pbxproj"), encoding: .utf8)
        XCTAssertTrue(project.contains("PRODUCT_BUNDLE_IDENTIFIER = com.davidharris.CameraTransfer.watchkitapp;"))
        XCTAssertTrue(project.contains("INFOPLIST_KEY_WKCompanionAppBundleIdentifier = com.davidharris.CameraTransfer;"))
        XCTAssertTrue(project.contains("INFOPLIST_KEY_WKApplication = YES;"))
        XCTAssertTrue(project.contains("WATCHOS_DEPLOYMENT_TARGET = 10.0;"))
        // Same version and build as the iPhone app (the watch app's build also follows fastlane's CURRENT_PROJECT_VERSION).
        let versions = project.components(separatedBy: "MARKETING_VERSION = ").dropFirst().map { String($0.prefix { $0 != ";" }) }
        XCTAssertEqual(Set(versions).count, 1, "every target has the same marketing version: \(versions)")
        let yml = try String(contentsOf: repoRoot.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(yml.contains("com.davidharris.CameraTransfer.watchkitapp"))
        XCTAssertTrue(yml.contains("- path: WatchShared"))
    }

    func testAPausedJobWithEveryItemDoneReadsFinished() {
        let us = Locale(identifier: "en_US")
        for (done, total, expected) in [(1_985, 1_985, "Finished"), (1_984, 1_985, "Paused"), (0, 0, "Paused")] {
            let job = WatchJob(id: "x", kind: .importing, state: .paused, done: done, total: total)
            XCTAssertEqual(WatchWording.present(job: job, age: 1, phoneInBackground: false, locale: us).headline, expected, "\(done) of \(total)")
        }
    }
}
