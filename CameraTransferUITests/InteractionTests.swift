import XCTest
import UIKit

// Interaction tests (workflow interaction-tests.yml). Each test launches ONE sample scene, does what a person
// does with a finger (tap a chip, open a menu, press Pause, switch tabs) and checks the outcome by label or
// accessibility identifier. Every scene is launched with `-SampleTick YES`, so the screen under test is rebuilt
// four times a second and the sample import run's counts move, which is exactly when the defects found on a
// real phone happen (a menu that closes as it opens, a sheet rebuilt under the finger).
//
// Rules: explicit waits on a predicate (never sleep); a menu or sheet "stays open" is an inverted expectation
// that fails the moment the element disappears; no test enumerates elements. Generated sample data only.
// Each test prints one line: INTERACTION|<device>|<test>|PASS or FAIL|<seconds>. On failure it also prints
// a summary of the accessibility hierarchy (HIERARCHY| lines) for the job log.

final class InteractionTests: XCTestCase {
    private var app: XCUIApplication!
    private var started = Date()
    private var skipped = false
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var device: String { isPad ? "iPad" : "iPhone" }

    /// When the first test started: tests that would start after the budget are skipped (reported as skipped,
    /// never as passed), so one slow run cannot use up the job's time and hide the results of the others.
    private static let suiteStart = Date()
    private static let suiteBudgetSeconds: TimeInterval = 1_000

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        executionTimeAllowance = 120
        started = Date()
        print("INTERACTION|\(device)|\(name)|START")
        if Date().timeIntervalSince(Self.suiteStart) > Self.suiteBudgetSeconds {
            skipped = true
            throw XCTSkip("the suite's time budget is used up; this test did not run")
        }
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Allow Full Access", "Allow", "OK", "Not Now"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    override func tearDown() {
        let passed = (testRun?.hasSucceeded ?? false) && !skipped
        let seconds = Date().timeIntervalSince(started)
        let shortName = name.replacingOccurrences(of: "-[CameraTransferUITests.InteractionTests ", with: "")
            .replacingOccurrences(of: "]", with: "")
        print("INTERACTION|\(device)|\(shortName)|\(skipped ? "NOT RUN (time budget)" : (passed ? "PASS" : "FAIL"))|\(String(format: "%.1f", seconds))s")
        if !passed, !skipped, let app {
            print("HIERARCHY|\(shortName)|app.state=\(app.state.rawValue) (1 not running, 2 suspended, 3 background, 4 foreground)")
            if app.state == .runningForeground {
                for line in app.debugDescription.split(separator: "\n").prefix(160) {
                    print("H| \(line)")
                }
            }
            print("HIERARCHY|end")
        }
        app?.terminate()
        app = nil
        super.tearDown()
    }

    // MARK: Helpers

    @discardableResult
    private func launch(_ scene: String, extra: [String] = []) -> XCUIApplication {
        let application = XCUIApplication()
        application.launchArguments = ["-SampleScreen", scene, "-SampleTick", "YES", "-SampleInteractive", "YES"] + extra
        application.launch()
        app = application
        XCTAssertTrue(application.wait(for: .runningForeground, timeout: 40), "\(scene): the app did not start")
        return application
    }

    /// The element with this accessibility identifier, whatever its type.
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The two chips under the Best Photos title share one identifier (set where both are styled); the amount
    /// chip says "About N", the date chip does not.
    private var bestPhotosDateChip: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND NOT (label BEGINSWITH %@)", "bestphotos.chip", "About")).firstMatch
    }

    private var bestPhotosAmountChip: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "bestphotos.chip", "About")).firstMatch
    }

    private func buttons(startingWith prefix: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
    }

    private func buttons(endingWith suffix: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", suffix))
    }

    /// Anything on screen with exactly this label (a menu item, a picker row, a button).
    private func labelled(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func text(of element: XCUIElement) -> String { element.exists ? element.label : "" }

    private func valueText(of element: XCUIElement) -> String {
        guard element.exists else { return "" }
        return (element.value as? String) ?? ""
    }

    /// Waits until `condition` holds (polled by an expectation, never a sleep). Fails the test on a timeout.
    private func waitUntil(timeout: TimeInterval = 8, _ message: String, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: @escaping () -> Bool) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        if result != .completed {
            XCTFail("Timed out after \(Int(timeout)) s waiting for: \(message)", file: file, line: line)
        }
    }

    private func appears(_ element: XCUIElement, timeout: TimeInterval = 10, _ message: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("Not on screen after \(Int(timeout)) s: \(message)", file: file, line: line)
        }
    }

    private func tap(_ element: XCUIElement, timeout: TimeInterval = 10, _ message: String,
                     file: StaticString = #filePath, line: UInt = #line) {
        appears(element, timeout: timeout, message, file: file, line: line)
        element.tap()
    }

    /// The element is on screen and STAYS on screen for `seconds`; fails the moment it disappears.
    /// This is the "flashes for a second and then disappears" check.
    private func stays(_ element: XCUIElement, seconds: TimeInterval = 3, _ what: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        guard element.exists else {
            XCTFail("\(what) is not on screen to begin with", file: file, line: line)
            return
        }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        gone.isInverted = true
        let result = XCTWaiter().wait(for: [gone], timeout: seconds)
        if result != .completed {
            XCTFail("\(what) disappeared within \(Int(seconds)) s (it flashed and closed by itself)", file: file, line: line)
        }
    }

    /// Closes a menu or popover that is open (a tap outside it).
    private func dismissPopup() {
        let region = app.otherElements["PopoverDismissRegion"]
        if region.exists {
            region.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        }
    }

    private func tabButton(_ title: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[title].firstMatch
        if inBar.waitForExistence(timeout: 4) { return inBar }
        return app.buttons[title].firstMatch
    }

    private var onDeviceTitle: String { "On \(isPad ? "iPad" : "iPhone")" }

    // MARK: A. Best Photos: dates and amount

    /// Today -> Yesterday -> Today -> This Week through the date chip; the options stay open for 3 s each time.
    private func choosePresets(chip: XCUIElement) {
        let steps: [(option: String, expected: (String) -> Bool, describe: String)] = [
            ("Yesterday", { $0.contains("Yesterday") }, "Yesterday"),
            ("Today", { $0.contains("Today") }, "Today"),
            ("This Week", { !$0.contains("Today") && !$0.contains("Yesterday") && !$0.isEmpty }, "a week range"),
        ]
        for step in steps {
            tap(chip, "the date chip")
            let item = app.buttons[step.option].firstMatch
            appears(item, timeout: 6, "the \"\(step.option)\" option after tapping the date chip")
            stays(item, "the date options (\"\(step.option)\")")
            item.tap()
            waitUntil(timeout: 8, "the date chip says \(step.describe) after choosing \(step.option) (now \"\(text(of: chip))\")") {
                step.expected(self.text(of: chip))
            }
        }
    }

    func testA1_BestPhotos_DatesFromPresets() {
        launch("best-photos")
        let chip = bestPhotosDateChip
        appears(chip, timeout: 30, "the Best Photos date chip")
        choosePresets(chip: chip)
    }

    func testA2_BestPhotos_DatesWhileAnalysisRuns() {
        launch("best-photos-full")
        let chip = bestPhotosDateChip
        appears(chip, timeout: 40, "the Best Photos date chip (synthetic library)")
        choosePresets(chip: chip)
    }

    /// "Your own dates": pick a day with the calendar, use it; the chip changes.
    func testA3_BestPhotos_OwnDates() {
        launch("best-photos-full")
        let chip = bestPhotosDateChip
        appears(chip, timeout: 40, "the Best Photos date chip")
        // Start from Yesterday so the own dates differ from the chip.
        tap(chip, "the date chip")
        let yesterday = app.buttons["Yesterday"].firstMatch
        appears(yesterday, timeout: 6, "Yesterday in the date options")
        yesterday.tap()
        waitUntil("the chip says Yesterday") { self.text(of: chip).contains("Yesterday") }

        tap(chip, "the date chip again")
        // Menu design: "Choose Dates…" opens the sheet. Sheet design: it is already open.
        let choose = app.buttons["Choose Dates\u{2026}"].firstMatch
        if choose.waitForExistence(timeout: 3) { choose.tap() }
        let use = app.buttons.matching(NSPredicate(format: "label IN %@", ["Use These Dates", "Use Dates"])).firstMatch
        appears(use, timeout: 8, "the button that uses the own dates")
        stays(use, "the own-dates sheet")

        let picker = app.datePickers.firstMatch
        appears(picker, timeout: 6, "the From date picker")
        picker.tap()
        let calendar = Calendar.current
        var target = calendar.date(byAdding: .day, value: -2, to: Date()) ?? Date()
        if !calendar.isDate(target, equalTo: Date(), toGranularity: .month) { target = Date() }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "MMMM d"
        let pattern = ".*\(formatter.string(from: target))(\\D.*)?"
        let day = app.buttons.matching(NSPredicate(format: "label MATCHES %@", pattern)).firstMatch
        appears(day, timeout: 6, "the calendar day \(formatter.string(from: target))")
        day.tap()
        dismissPopup()
        tap(use, "Use These Dates")
        waitUntil(timeout: 8, "the chip no longer says Yesterday after using own dates (now \"\(text(of: chip))\")") {
            let label = self.text(of: chip)
            return !label.isEmpty && !label.contains("Yesterday")
        }
    }

    func testA4_BestPhotos_Amount() {
        launch("best-photos-full")
        let chip = bestPhotosAmountChip
        appears(chip, timeout: 40, "the Best Photos amount chip")
        XCTAssertTrue(text(of: chip).contains("About"), "the amount chip says \"\(text(of: chip))\"")
        let before = text(of: chip)
        let wanted = before.contains("About 20") ? "About 10" : "About 20"
        tap(chip, "the amount chip")
        let item = labelled(wanted)
        appears(item, timeout: 6, "\"\(wanted)\" after tapping the amount chip")
        stays(item, "the amount options")
        item.tap()
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 2) { done.tap() }
        waitUntil(timeout: 8, "the amount chip says \(wanted) (now \"\(text(of: chip))\")") { self.text(of: chip).contains(wanted) }
    }

    // MARK: B. Wildlife Log

    func testB1_WildlifeLog_DatesWhileReading() {
        launch("wildlife-reading")
        let chip = element("wildlife.dateChip")
        appears(chip, timeout: 30, "the Wildlife Log date chip")
        choosePresets(chip: chip)
    }

    func testB2_WildlifeLog_Dates() {
        launch("wildlife-log")
        let chip = element("wildlife.dateChip")
        appears(chip, timeout: 30, "the Wildlife Log date chip")
        choosePresets(chip: chip)
    }

    // MARK: C. Import running

    private func launchRunningImport() -> XCUIElement {
        launch("import-running")
        let status = element("import.status")
        appears(status, timeout: 40, "the import status")
        waitUntil(timeout: 20, "the status says Importing (it says \"\(text(of: status))\")") { self.text(of: status).hasPrefix("Importing") }
        // The scene is live: the counts move while the test runs.
        let before = text(of: status)
        waitUntil(timeout: 8, "the import counts move (still \"\(before)\")") { self.text(of: status) != before }
        return status
    }

    func testC1_ImportRunning_DetailsStayOpen() {
        let status = launchRunningImport()
        let details = element("import.details")
        appears(details, timeout: 10, "the Details button")
        // The scene opens Details by itself after a moment; start from a known state either way.
        waitUntil(timeout: 6, "Details has a state (\"\(valueText(of: details))\")") { ["Expanded", "Collapsed"].contains(self.valueText(of: details)) }
        if valueText(of: details) == "Expanded" {
            details.tap()
            waitUntil("Details collapsed after a tap") { self.valueText(of: details) == "Collapsed" }
        }
        details.tap()
        waitUntil("Details expanded after a tap (\"\(valueText(of: details))\")") { self.valueText(of: details) == "Expanded" }
        let open = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.valueText(of: details) != "Expanded" }, object: nil)
        open.isInverted = true
        XCTAssertEqual(XCTWaiter().wait(for: [open], timeout: 3), .completed, "Details closed by itself within 3 s while progress updated")
        XCTAssertTrue(text(of: status).hasPrefix("Importing"), "the import still runs: \"\(text(of: status))\"")
    }

    func testC2_ImportRunning_PauseThenResume() {
        let status = launchRunningImport()
        let slot = element("import.slotButton")
        appears(slot, timeout: 10, "the one button under the status")
        XCTAssertEqual(text(of: slot), "Pause", "the button of a running import")
        slot.tap()
        waitUntil(timeout: 10, "the status says Paused after Pause (\"\(text(of: status))\")") { self.text(of: status).hasPrefix("Paused") }
        waitUntil(timeout: 6, "the button says Resume (\"\(text(of: slot))\")") { self.text(of: slot).hasPrefix("Resume") }
        slot.tap()
        waitUntil(timeout: 10, "the status says Importing again after Resume (\"\(text(of: status))\")") { self.text(of: status).hasPrefix("Importing") }
        waitUntil(timeout: 6, "the button says Pause again (\"\(text(of: slot))\")") { self.text(of: slot) == "Pause" }
    }

    func testC3_ImportRunning_MoreMenuAndEndImportCancel() {
        let status = launchRunningImport()
        let more = element("import.more")
        tap(more, "the More menu of the import screen")
        let end = app.buttons["End Import\u{2026}"].firstMatch
        appears(end, timeout: 6, "End Import… in the More menu")
        stays(end, "the More menu")
        end.tap()
        let alert = app.alerts.firstMatch
        appears(alert, timeout: 6, "the End Import confirmation")
        stays(alert, seconds: 2, "the End Import confirmation")
        let cancel = alert.buttons["Cancel"]
        appears(cancel, timeout: 3, "Cancel in the confirmation")
        cancel.tap()
        waitUntil("the confirmation closed after Cancel") { !alert.exists }
        XCTAssertTrue(text(of: status).hasPrefix("Importing"), "Cancel leaves the import running, but the status says \"\(text(of: status))\"")
    }

    // MARK: D. Import root: unfinished imports whose card is away

    func testD_ImportRoot_RemoveFromList() {
        launch("import-in-progress-away")
        let rows = buttons(startingWith: "More for ")
        appears(rows.element(boundBy: 2), timeout: 30, "three unfinished imports with a ... menu")
        XCTAssertEqual(rows.count, 3)
        let target = app.buttons["More for SAMPLE_CARD_B"]
        let remove = app.buttons["Remove From List\u{2026}"].firstMatch

        // Cancel keeps the row.
        tap(target, "the ... menu of SAMPLE_CARD_B")
        appears(remove, timeout: 6, "Remove From List…")
        stays(remove, "the row menu")
        remove.tap()
        let question = app.staticTexts["Remove this unfinished import?"]
        appears(question, timeout: 6, "the confirmation question")
        let count = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "items still to do")).firstMatch
        appears(count, timeout: 3, "the confirmation says how many items are still to do")
        let keep = app.buttons["Keep It"].firstMatch
        if keep.exists { keep.tap() } else { dismissPopup() }
        waitUntil("the confirmation closed") { !question.exists }
        XCTAssertEqual(rows.count, 3, "Keep It must keep every row")
        XCTAssertTrue(target.exists, "SAMPLE_CARD_B is still listed after Keep It")

        // Confirming removes exactly that row.
        target.tap()
        tap(remove, "Remove From List… (second time)")
        appears(question, timeout: 6, "the confirmation question (second time)")
        let discard = app.buttons["Discard Unfinished Import"].firstMatch
        tap(discard, "the confirm button")
        waitUntil(timeout: 8, "SAMPLE_CARD_B is gone from the list") { !target.exists }
        XCTAssertEqual(rows.count, 2, "exactly one row is removed")
        XCTAssertTrue(app.buttons["More for SAMPLE_CARD"].exists, "SAMPLE_CARD is still listed")
        XCTAssertTrue(app.buttons["More for SAMPLE_CARD_WITH_A_LONGER_NAME"].exists, "the third card is still listed")
    }

    // MARK: E. Import report

    func testE1_ImportReport_OpensAndCloses() {
        launch("import-report-what-happened")
        let bar = app.navigationBars["Import report"]
        appears(bar, timeout: 30, "the Import report")
        appears(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "SAMPLE_CARD")).firstMatch, timeout: 5, "the card's name in the report")
        stays(bar, seconds: 2, "the Import report")
        let close = bar.buttons["Close"]
        tap(close, "Close in the report")
        waitUntil(timeout: 8, "the report closed") { !bar.exists }
    }

    func testE2_ImportRecent_NeedsYouRowOpensReport() {
        launch("import-recent-needs-you")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "SAMPLE_CARD", "Needs You")).firstMatch
        appears(row, timeout: 30, "a Recent Imports row that says Needs You")
        waitUntil(timeout: 10, "the Needs You row can be tapped") { row.exists && row.isHittable }
        row.tap()
        let bar = app.navigationBars["Import report"]
        appears(bar, timeout: 8, "the report of the Needs You import")
        tap(bar.buttons["Close"], "Close in the report")
        waitUntil(timeout: 8, "the report closed") { !bar.exists }
    }

    // MARK: F. Cull burst list

    func testF1_CullBursts_FilterMenuStaysOpen() {
        launch("cull-bursts")
        let menu = buttons(startingWith: "Show:").firstMatch
        appears(menu, timeout: 60, "the Show filter of the burst list")
        XCTAssertEqual(text(of: menu), "Show: All")
        tap(menu, "the Show filter")
        let option = app.buttons["Needs review"].firstMatch
        appears(option, timeout: 6, "Needs review in the filter menu")
        stays(option, "the filter menu")
        option.tap()
        waitUntil(timeout: 8, "the filter says Needs review (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: Needs review" }
        tap(menu, "the Show filter again")
        let all = app.buttons["All"].firstMatch
        appears(all, timeout: 6, "All in the filter menu")
        all.tap()
        waitUntil(timeout: 8, "the filter says All again (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: All" }
    }

    func testF2_CullReviewedEarlier_FilterAndReviewAgain() {
        launch("cull-reviewed-earlier")
        let menu = buttons(startingWith: "Show:").firstMatch
        appears(menu, timeout: 60, "the Show filter of the burst list")
        waitUntil(timeout: 60, "the list is filtered to Reviewed earlier (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: Reviewed earlier" }
        let rows = app.descendants(matching: .any).matching(identifier: "cull.burstRow")
        appears(rows.firstMatch, timeout: 10, "a reviewed-earlier burst")
        let reviewed = rows.count
        XCTAssertGreaterThan(reviewed, 0)

        tap(menu, "the Show filter")
        let all = app.buttons["All"].firstMatch
        appears(all, timeout: 6, "All in the filter menu")
        stays(all, "the filter menu")
        all.tap()
        waitUntil(timeout: 8, "the filter says All (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: All" }
        waitUntil(timeout: 8, "All lists more bursts than Reviewed earlier did (\(reviewed))") { rows.count > reviewed }

        tap(menu, "the Show filter")
        let earlier = app.buttons["Reviewed earlier"].firstMatch
        appears(earlier, timeout: 6, "Reviewed earlier in the filter menu")
        earlier.tap()
        waitUntil(timeout: 8, "the list is back to the reviewed bursts") { rows.count == reviewed }

        let again = app.buttons["Review Again"].firstMatch
        tap(again, "Review Again on a reviewed burst")
        waitUntil(timeout: 8, "the burst left the Reviewed earlier list (was \(reviewed), now \(rows.count))") { rows.count == reviewed - 1 }
    }

    // MARK: G. Cull review

    private func launchCullReview() {
        launch("cull-review")
        let keep = app.buttons["Keep"].firstMatch
        appears(keep, timeout: 90, "the Keep button of the burst review")
        waitUntil(timeout: 30, "frames to decide") { self.buttons(endingWith: ", undecided").count > 0 }
    }

    private var undoButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND enabled == true", "Undo")).firstMatch
    }

    func testG1_CullReview_KeepRejectUndo() {
        launchCullReview()
        let kept = buttons(endingWith: ", keep")
        let rejected = buttons(endingWith: ", reject")
        let keepBefore = kept.count
        let rejectBefore = rejected.count

        app.buttons["Keep"].firstMatch.tap()
        waitUntil("a frame is marked keep (was \(keepBefore), now \(kept.count))") { kept.count > keepBefore }
        appears(undoButton, timeout: 5, "an enabled Undo after Keep")
        undoButton.tap()
        waitUntil("Undo takes the keep mark back (was \(keepBefore), now \(kept.count))") { kept.count == keepBefore }

        app.buttons["Reject"].firstMatch.tap()
        waitUntil("a frame is marked reject (was \(rejectBefore), now \(rejected.count))") { rejected.count > rejectBefore }
        appears(undoButton, timeout: 5, "an enabled Undo after Reject")
        undoButton.tap()
        waitUntil("Undo takes the reject mark back (was \(rejectBefore), now \(rejected.count))") { rejected.count == rejectBefore }
    }

    func testG2_CullReview_MoreMenuStaysOpen() {
        launchCullReview()
        let more = app.buttons["Burst and view options"].firstMatch
        tap(more, "the burst options menu")
        let item = app.buttons["Burst to Video\u{2026}"].firstMatch
        appears(item, timeout: 6, "Burst to Video… in the burst options menu")
        stays(item, "the burst options menu")
        dismissPopup()
        waitUntil("the menu closed") { !item.exists }
    }

    /// The button that timed out in an earlier, flaky test: is it a real stall?
    func testG3_CullReview_AcceptSuggestionsDecidesTheBurst() {
        launchCullReview()
        let accept = app.buttons["Accept suggestions for this burst"].firstMatch
        appears(accept, timeout: 20, "Accept suggestions for this burst")
        waitUntil(timeout: 60, "Accept suggestions is enabled (analysis finished) (isEnabled=\(accept.isEnabled))") { accept.exists && accept.isEnabled }
        XCTAssertFalse(undoButton.exists, "nothing is decided yet, so Undo is off")
        let start = Date()
        accept.tap()
        waitUntil(timeout: 5, "the burst is decided within 5 s of tapping Accept (Undo turns on)") { self.undoButton.exists }
        print("INTERACTION|\(device)|accept-suggestions answered in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    // MARK: H. Activity pill

    func testH1_ActivityPill_PauseResume() {
        launch("activity-pill-import-running")
        let pause = app.buttons["Pause Import"].firstMatch
        appears(pause, timeout: 40, "Pause on the activity pill")
        pause.tap()
        let resume = app.buttons["Resume Import"].firstMatch
        appears(resume, timeout: 10, "Resume on the pill after Pause")
        resume.tap()
        appears(app.buttons["Pause Import"].firstMatch, timeout: 10, "Pause on the pill after Resume")
    }

    func testH2_ActivityPill_MenuStaysOpenAndEndCancels() {
        launch("activity-pill-import-running")
        appears(app.buttons["Pause Import"].firstMatch, timeout: 40, "the activity pill")
        tap(element("activity.pill.more"), "the pill's More menu")
        let end = app.buttons["End Import\u{2026}"].firstMatch
        appears(end, timeout: 6, "End Import… in the pill menu")
        stays(end, "the pill menu")
        end.tap()
        let alert = app.alerts.firstMatch
        appears(alert, timeout: 6, "the End Import confirmation")
        alert.buttons["Cancel"].tap()
        waitUntil("the confirmation closed") { !alert.exists }
        XCTAssertTrue(app.buttons["Pause Import"].firstMatch.exists, "Cancel leaves the import running")
    }

    func testH3_ActivityPill_PausedImportMenu() {
        launch("activity-pill-import-paused")
        appears(app.buttons["Resume Import"].firstMatch, timeout: 40, "Resume on the pill of a paused import")
        tap(element("activity.pill.more"), "the pill's More menu")
        let end = app.buttons["End Import\u{2026}"].firstMatch
        appears(end, timeout: 6, "End Import… in the pill menu")
        stays(end, "the pill menu")
    }

    // MARK: I. Tabs during a running import

    func testI_TabSwitchingDuringRunningImport() {
        launch("import-running")
        let status = element("import.status")
        appears(status, timeout: 40, "the running import")
        waitUntil(timeout: 20, "the status says Importing") { self.text(of: status).hasPrefix("Importing") }
        let importTab = tabButton("Import")
        let cullTab = tabButton("Cull")
        let deviceTab = tabButton(onDeviceTitle)
        for round in 1...5 {
            for (name, tab) in [("Cull", cullTab), (onDeviceTitle, deviceTab), ("Import", importTab)] {
                let start = Date()
                tab.tap()
                waitUntil(timeout: 2, "round \(round): the app answers within 2 s: tab \(name) selected") { tab.isSelected }
                if name == "Import" {
                    let again = element("import.status")
                    appears(again, timeout: 6, "round \(round): the import screen after switching back")
                    waitUntil(timeout: 6, "round \(round): the import still shows Importing (\"\(self.text(of: again))\")") {
                        self.text(of: again).hasPrefix("Importing")
                    }
                }
                XCTAssertLessThan(Date().timeIntervalSince(start), 8, "round \(round): switching to \(name) was slow")
            }
        }
    }

    // MARK: J. Settings

    func testJ1_Settings_AppearanceKeepsItsValue() {
        launch("settings")
        let control = app.segmentedControls.firstMatch
        appears(control, timeout: 30, "the Appearance control on the first Settings page")
        for title in ["Dark", "Light", "System"] {
            tap(control.buttons[title], "\(title) in Appearance")
            waitUntil("\(title) is selected") { control.buttons[title].isSelected }
            // Leave the page and come back.
            tap(app.buttons["Cull Options"].firstMatch, "Cull Options")
            appears(app.navigationBars["Cull Options"], timeout: 8, "the Cull Options page")
            tap(app.navigationBars.buttons["Settings"].firstMatch, "the back button")
            appears(app.segmentedControls.firstMatch, timeout: 8, "the first Settings page again")
            waitUntil("\(title) is still selected after leaving and coming back") {
                self.app.segmentedControls.firstMatch.buttons[title].isSelected
            }
        }
    }

    func testJ2_Settings_CullOptionToggleKeepsItsValue() {
        launch("settings-culling")
        let toggle = app.switches.firstMatch
        appears(toggle, timeout: 30, "the first switch on Cull Options")
        let before = valueText(of: toggle)
        toggle.tap()
        waitUntil("the switch changes (\"\(before)\" -> \"\(valueText(of: toggle))\")") { self.valueText(of: toggle) != before }
        let changed = valueText(of: toggle)
        tap(app.navigationBars.buttons.firstMatch, "the back button")
        tap(app.buttons["Cull Options"].firstMatch, "Cull Options again")
        let again = app.switches.firstMatch
        appears(again, timeout: 8, "the switch after coming back")
        XCTAssertEqual(valueText(of: again), changed, "the switch kept its value after leaving and coming back")
        again.tap()
        waitUntil("the switch is back to its first value") { self.valueText(of: again) == before }
    }

    // MARK: K. Editors

    func testK1_PhotoEditor_SliderMovesAndCloseCloses() {
        launch("photo-editor")
        let slider = element("editor.slider.Contrast")
        appears(slider, timeout: 60, "the Contrast slider")
        let before = valueText(of: slider)
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75))
        let to = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.75))
        from.press(forDuration: 0.1, thenDragTo: to)
        waitUntil(timeout: 8, "the slider value changes (was \"\(before)\", now \"\(valueText(of: slider))\")") { self.valueText(of: slider) != before }
        tap(app.buttons["Close"].firstMatch, "Close")
        appears(element("sample.editorClosed"), timeout: 8, "the editor closed")
        XCTAssertEqual(app.sheets.count, 0, "closing must not open a save sheet")
    }

    func testK2_VideoEditor_SliderMovesAndCloseCloses() {
        executionTimeAllowance = 170
        launch("video-editor-speed")
        let slider = app.sliders.firstMatch
        appears(slider, timeout: 90, "a slider in the video editor")
        let before = valueText(of: slider)
        slider.adjust(toNormalizedSliderPosition: before.hasPrefix("0.8") ? 0.2 : 0.8)
        waitUntil(timeout: 8, "the slider value changes (was \"\(before)\", now \"\(valueText(of: slider))\")") { self.valueText(of: slider) != before }
        for _ in 0..<3 where !element("sample.editorClosed").exists {
            let close = app.buttons["Close"].firstMatch
            if close.waitForExistence(timeout: 5) { close.tap() }
            if element("sample.editorClosed").waitForExistence(timeout: 4) { break }
        }
        appears(element("sample.editorClosed"), timeout: 8, "the video editor closed")
    }
}
