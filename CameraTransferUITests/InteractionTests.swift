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

/// How fast the scene under test is rebuilt: 4 Hz is the harsh model of progress, 1 Hz is closer to a real
/// import (a progress update about every 20 photos), `off` is a static scene.
enum Tick { case off, hz(Int)
    var arguments: [String] {
        switch self {
        case .off: return []
        case .hz(let rate): return ["-SampleTick", "YES", "-SampleTickHz", String(rate)]
        }
    }
    var isOn: Bool { if case .off = self { return false }; return true }
}

final class InteractionTests: XCTestCase {
    private var app: XCUIApplication!
    private var started = Date()
    private var skipped = false
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var device: String { isPad ? "iPad" : "iPhone" }

    /// When the first test started: tests that would start after the budget are skipped (reported as
    /// "NOT RUN", never as passed), so one slow run cannot use up the job's time and hide the other results.
    /// The workflow passes the seconds that are left (TEST_RUNNER_INTERACTION_BUDGET_SECONDS).
    private static let suiteStart = Date()
    private static let suiteBudgetSeconds: TimeInterval = {
        Double(ProcessInfo.processInfo.environment["INTERACTION_BUDGET_SECONDS"] ?? "") ?? 780
    }()

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        executionTimeAllowance = 90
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
        let failures = testRun?.totalFailureCount ?? 1
        let passed = failures == 0 && !skipped
        let seconds = Date().timeIntervalSince(started)
        let shortName = name.replacingOccurrences(of: "-[CameraTransferUITests.InteractionTests ", with: "")
            .replacingOccurrences(of: "]", with: "")
        print("INTERACTION|\(device)|\(shortName)|\(skipped ? "NOT RUN (skipped: time budget or layout)" : (passed ? "PASS" : "FAIL"))|\(String(format: "%.1f", seconds))s")
        if !passed, !skipped, let app {
            print("HIERARCHY|\(shortName)|app.state=\(app.state.rawValue) (1 not running, 2 suspended, 3 background, 4 foreground)")
            if app.state == .runningForeground {
                for line in hierarchySummary(limit: 70) { print("H| \(line)") }
            }
            print("HIERARCHY|end")
        }
        if let app, app.state == .runningForeground, !skipped {
            let beat = element("sample.heartbeat")
            if beat.exists { print("PROBE|\(shortName)|at the end|main thread: \(valueText(of: beat))") }
        }
        app?.terminate()
        app = nil
        super.tearDown()
    }

    // MARK: Helpers

    @discardableResult
    private func launch(_ scene: String, tick: Tick = .hz(4), extra: [String] = []) -> XCUIApplication {
        let application = XCUIApplication()
        application.launchArguments = ["-SampleScreen", scene, "-SampleInteractive", "YES", "-SampleHeartbeat", "YES"] + tick.arguments + extra
        application.launch()
        app = application
        XCTAssertTrue(application.wait(for: .runningForeground, timeout: 40), "\(scene): the app did not start")
        return application
    }

    /// A line in the job log before every wait or tap, so a test that hangs is explained by its last step.
    private func step(_ text: String) {
        let short = name.replacingOccurrences(of: "-[CameraTransferUITests.InteractionTests ", with: "").replacingOccurrences(of: "]", with: "")
        print("STEP|\(short)|\(text.prefix(120))")
    }

    /// One snapshot of the screen, reduced to what a person can touch or read: buttons, menu items, text,
    /// sheets, alerts, with identifiers. Only used to describe a failure.
    private func hierarchySummary(limit: Int) -> [String] {
        guard let snapshot = try? app.snapshot() else { return ["(no snapshot)"] }
        var lines: [String] = []
        let wanted: Set<XCUIElement.ElementType> = [.button, .menuItem, .menu, .alert, .sheet, .popover, .staticText, .switch,
                                                    .segmentedControl, .slider, .tabBar, .navigationBar, .datePicker, .picker, .textField]
        func walk(_ node: XCUIElementSnapshot, depth: Int) {
            if lines.count >= limit { return }
            if wanted.contains(node.elementType), !node.label.isEmpty || !node.identifier.isEmpty {
                let id = node.identifier.isEmpty ? "" : " #\(node.identifier)"
                lines.append("\(String(repeating: " ", count: min(depth, 8)))\(typeName(node.elementType)) \"\(node.label.prefix(70))\"\(id)")
            }
            for child in node.children { walk(child, depth: depth + 1) }
        }
        walk(snapshot, depth: 0)
        return lines
    }

    private func typeName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: return "Button"
        case .menuItem: return "MenuItem"
        case .menu: return "Menu"
        case .alert: return "Alert"
        case .sheet: return "Sheet"
        case .popover: return "Popover"
        case .staticText: return "Text"
        case .switch: return "Switch"
        case .segmentedControl: return "Segmented"
        case .slider: return "Slider"
        case .tabBar: return "TabBar"
        case .navigationBar: return "NavBar"
        case .datePicker: return "DatePicker"
        case .picker: return "Picker"
        case .textField: return "TextField"
        default: return "Other"
        }
    }

    private func screenNote() -> String {
        guard app != nil, app.state == .runningForeground else { return "(the app is not in the foreground)" }
        let lines = hierarchySummary(limit: 40).map { $0.trimmingCharacters(in: .whitespaces) }
        return "On screen: " + lines.joined(separator: " / ")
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

    private func text(of element: XCUIElement) -> String { element.exists ? element.label : "" }

    private func valueText(of element: XCUIElement) -> String {
        guard element.exists else { return "" }
        return (element.value as? String) ?? ""
    }

    /// Waits until `condition` holds (polled by an expectation, never a sleep). Fails the test on a timeout.
    private func waitUntil(timeout: TimeInterval = 8, _ message: String, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: @escaping () -> Bool) {
        step("wait: \(message)")
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        if result != .completed {
            XCTFail("Timed out after \(Int(timeout)) s waiting for: \(message). \(screenNote())", file: file, line: line)
        }
    }

    private func appears(_ element: XCUIElement, timeout: TimeInterval = 10, _ message: String,
                         file: StaticString = #filePath, line: UInt = #line) {
        step("appear: \(message)")
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("Not on screen after \(Int(timeout)) s: \(message). \(screenNote())", file: file, line: line)
        }
    }

    /// Taps once the element exists and has a place to tap (a menu item that is closing has none; tapping it
    /// would stall the test for minutes).
    /// `atCenter`: tap where the element is drawn instead of at its own activation point. Only for a menu item that
    /// is opening or closing: asking such an item whether it is hittable records a failure instead of answering.
    /// Not for a Menu chip: its centre can be empty space (a wide row), so the chip is tapped at its own hit point.
    private func tap(_ element: XCUIElement, timeout: TimeInterval = 10, atCenter: Bool = false, _ message: String,
                     file: StaticString = #filePath, line: UInt = #line) {
        step("tap: \(message)")
        appears(element, timeout: timeout, message, file: file, line: line)
        if atCenter {
            let drawn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                element.exists && element.frame.width > 2 && element.frame.height > 2
            }, object: nil)
            if XCTWaiter().wait(for: [drawn], timeout: 6) != .completed {
                XCTFail("\(message) cannot be tapped (it is listed but has no size on screen). \(screenNote())", file: file, line: line)
                return
            }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.exists && element.isHittable }, object: nil)
        if XCTWaiter().wait(for: [expectation], timeout: 3) == .completed {
            element.tap()
            return
        }
        let frame = element.frame
        guard element.exists, frame.width > 2, frame.height > 2 else {
            XCTFail("\(message) can be tapped (it is on screen but has no hit point and no size). \(screenNote())", file: file, line: line)
            return
        }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// How long a trivial query takes. A hung app never answers, so only the "start" line shows in the log.
    private func probe(_ label: String) {
        let began = Date()
        print("PROBE|\(label)|start|app.state=\(app.state.rawValue)")
        let count = app.buttons.count
        let beat = element("sample.heartbeat")
        print("PROBE|\(label)|answered in \(String(format: "%.1f", Date().timeIntervalSince(began))) s|\(count) buttons|main thread: \(beat.exists ? valueText(of: beat) : "(no heartbeat element)")")
    }

    /// The element is on screen and STAYS on screen for `seconds`; fails the moment it disappears.
    /// This is the "flashes for a second and then disappears" check.
    private func stays(_ element: XCUIElement, seconds: TimeInterval = 3, _ what: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        step("stays \(Int(seconds)) s: \(what)")
        guard element.exists else {
            XCTFail("\(what) is not on screen to begin with. \(screenNote())", file: file, line: line)
            return
        }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        gone.isInverted = true
        let result = XCTWaiter().wait(for: [gone], timeout: seconds)
        if result != .completed {
            XCTFail("\(what) disappeared within \(Int(seconds)) s (it flashed and closed by itself)", file: file, line: line)
        }
    }

    /// Closes a menu, popover or dialog that is open by tapping outside it; tries a few places on the dimmed
    /// area until `gone` is true.
    private func dismissPopup(until gone: @escaping () -> Bool) {
        let points = [CGVector(dx: 0.95, dy: 0.04), CGVector(dx: 0.5, dy: 0.97), CGVector(dx: 0.05, dy: 0.5), CGVector(dx: 0.5, dy: 0.06)]
        for point in points {
            // Already gone (the calendar closes by itself after a day is chosen on some systems): tapping outside
            // would then land on the sheet behind it and close that.
            if gone() { return }
            app.windows.firstMatch.coordinate(withNormalizedOffset: point).tap()
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in gone() }, object: nil)
            if XCTWaiter().wait(for: [expectation], timeout: 2.5) == .completed { return }
        }
    }

    /// Any enabled Undo button (the decision row, the toolbar on iPad, or the banner).
    private func enabledUndo() -> XCUIElement? {
        let undos = app.buttons.matching(NSPredicate(format: "label == %@", "Undo"))
        for index in 0..<min(undos.count, 4) {
            let candidate = undos.element(boundBy: index)
            if candidate.exists && candidate.isEnabled { return candidate }
        }
        return nil
    }

    private func tabButton(_ title: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[title].firstMatch
        if inBar.waitForExistence(timeout: 4) { return inBar }
        return app.buttons[title].firstMatch
    }

    /// The third tab's name: "In This App" on iPhone and iPad (ShellOptions.onDeviceTabTitle).
    private var onDeviceTitle: String { "In This App" }

    /// A line in the job log with what is on screen right now (what a failing date test needs: did the sheet open,
    /// open late, or open and close by itself).
    private func snap(_ label: String) {
        let lines = hierarchySummary(limit: 16).map { $0.trimmingCharacters(in: .whitespaces) }
        step("SNAP \(label)")
        print("SNAP|\(label)|" + lines.joined(separator: " / "))
    }

    /// Polls whether `item` is on screen for `seconds` and prints a timeline (t = seconds after the call), so a
    /// sheet or menu that opens late, or opens and closes by itself, shows up in the log. Returns whether it was
    /// ever seen and whether it was seen and then gone.
    @discardableResult
    private func trace(_ item: XCUIElement, seconds: TimeInterval, _ label: String) -> (seen: Bool, closedAgain: Bool) {
        let began = Date()
        var seen = false
        var closed = false
        var line: [String] = []
        while Date().timeIntervalSince(began) < seconds {
            let there = item.exists
            if there { seen = true } else if seen { closed = true }
            line.append(String(format: "%.1f:%@", Date().timeIntervalSince(began), there ? "open" : "none"))
        }
        print("TRACE|\(label)|seen=\(seen)|closedAgain=\(closed)|" + line.joined(separator: " "))
        return (seen, closed)
    }

    // MARK: A. Best Photos: dates and amount

    /// Yesterday, then This Week through the date chip; the options stay open for 3 s each time.
    private func choosePresets(chip: XCUIElement) {
        let steps: [(option: String, expected: (String) -> Bool, describe: String)] = [
            ("Yesterday", { $0.contains("Yesterday") }, "Yesterday"),
            ("This Week", { !$0.contains("Today") && !$0.contains("Yesterday") && !$0.isEmpty }, "a week range"),
        ]
        for step in steps {
            // The previous sheet must be completely gone before the chip is tapped again: a tap made while it is
            // still closing is not what is being tested here.
            waitUntil(timeout: 8, "the previous dates sheet is gone (no Done button)") { !self.app.buttons["Done"].exists }
            tap(chip, "the date chip")
            let item = app.buttons[step.option].firstMatch
            var timeline = trace(item, seconds: 3, "date options (\(step.option))")
            if !timeline.seen {
                snap("no date options after tapping the chip")
                // Does a second tap open it? Then the first tap, made on a settled screen, was swallowed.
                tap(chip, "the date chip (second try)")
                timeline = trace(item, seconds: 3, "date options after a second tap (\(step.option))")
                if timeline.seen {
                    XCTFail("the first tap on the date chip did nothing although the previous sheet was fully closed; the second tap opened the options (a tap that is swallowed is an app defect)")
                }
            }
            if timeline.closedAgain { XCTFail("the date options opened and then closed by themselves (see the TRACE line)") }
            appears(item, timeout: 6, "the \"\(step.option)\" option after tapping the date chip")
            stays(item, "the date options (\"\(step.option)\")")
            tap(item, "the \"\(step.option)\" option")
            waitUntil(timeout: 8, "the date chip says \(step.describe) after choosing \(step.option) (now \"\(text(of: chip))\")") {
                step.expected(self.text(of: chip))
            }
        }
    }

    func testA1_BestPhotos_DatesWhileAnalysisRuns() {
        launch("best-photos-full")
        let chip = bestPhotosDateChip
        appears(chip, timeout: 40, "the Best Photos date chip (synthetic library)")
        choosePresets(chip: chip)
    }

    /// "Your own dates": pick a day with the calendar, use it; the chip changes.
    func testA2_BestPhotos_OwnDates() {
        launch("best-photos-full")
        let chip = bestPhotosDateChip
        appears(chip, timeout: 40, "the Best Photos date chip")
        // Start from Yesterday so the own dates differ from the chip.
        tap(chip, "the date chip")
        tap(app.buttons["Yesterday"].firstMatch, "Yesterday in the date options")
        waitUntil("the chip says Yesterday") { self.text(of: chip).contains("Yesterday") }

        // The first menu must be gone before the chip is tapped again (on iPad its popover is still closing).
        let menuItem = app.buttons["This Week"].firstMatch   // an item of the date options (the chip itself now says Yesterday)
        waitUntil("the date options closed") { !menuItem.exists }
        let choose = app.buttons["Choose Dates\u{2026}"].firstMatch
        let useNow = app.buttons.matching(NSPredicate(format: "label IN %@", ["Use These Dates", "Use Dates"])).firstMatch
        // Menu design: "Choose Dates…" opens the sheet. Sheet design: the chip opens it directly. One retry if
        // the first tap landed on a closing menu.
        for attempt in 1...2 {
            tap(chip, "the date chip again (attempt \(attempt))")
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in choose.exists || useNow.exists }, object: nil)
            if XCTWaiter().wait(for: [shown], timeout: 4) == .completed { break }
        }
        snap("A2 after opening the dates")
        if choose.exists { choose.tap() }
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
        // The calendar marks the chosen day as selected: that says the From picker took the day (the date
        // picker's own value is not exposed to the test).
        let daySelected = day.exists ? day.isSelected : true   // gone = the calendar closed by itself: unknown, not a failure
        print("INTERACTION|\(device)|A2 calendar day \(formatter.string(from: target)) selected after the tap: \(daySelected)")
        snap("A2 after choosing the day")
        dismissPopup { !day.exists }
        snap("A2 after closing the calendar")
        if !daySelected {
            XCTFail("the calendar did not mark \(formatter.string(from: target)) as selected after the tap: the day tap did not register (test side), so the range cannot change")
        }
        tap(use, "Use These Dates")
        snap("A2 after Use These Dates")
        waitUntil(timeout: 8, "the chip no longer says Yesterday after using own dates (now \"\(text(of: chip))\")") {
            let label = self.text(of: chip)
            return !label.isEmpty && !label.contains("Yesterday")
        }
    }

    func testA3_BestPhotos_Amount() {
        launch("best-photos-full")
        let chip = bestPhotosAmountChip
        appears(chip, timeout: 40, "the Best Photos amount chip")
        XCTAssertTrue(text(of: chip).contains("About"), "the amount chip says \"\(text(of: chip))\"")
        let wanted = text(of: chip).contains("About 20") ? "About 10" : "About 20"
        tap(chip, "the amount chip")
        let item = app.buttons[wanted].firstMatch
        appears(item, timeout: 6, "\"\(wanted)\" after tapping the amount chip")
        stays(item, "the amount options")
        tap(item, "\(wanted) in the amount options")
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 2) { done.tap() }
        waitUntil(timeout: 8, "the amount chip says \(wanted) (now \"\(text(of: chip))\")") { self.text(of: chip).contains(wanted) }
    }

    /// The new-favorites action is on the results (its label carries a count once there are some).
    func testA4_BestPhotos_NewFavoritesButtonIsThere() {
        launch("best-photos-full")
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS 'New Favorite' AND label CONTAINS 'to an Album'")).firstMatch
        appears(button, timeout: 40, "the Add New Favorites to an Album button")
    }

    // MARK: B. Wildlife Log

    func testB1_WildlifeLog_DatesWhileReading() {
        launch("wildlife-reading")
        let chip = element("wildlife.dateChip")
        appears(chip, timeout: 30, "the Wildlife Log date chip")
        choosePresets(chip: chip)
    }

    // MARK: C. Import running

    private func launchRunningImport(tick: Tick = .hz(4)) -> XCUIElement {
        launch("import-running", tick: tick)
        let status = element("import.status")
        appears(status, timeout: 40, "the import status")
        waitUntil(timeout: 20, "the status says Importing (it says \"\(text(of: status))\")") { self.text(of: status).hasPrefix("Importing") }
        // The scene is live: the counts move while the test runs.
        if tick.isOn {
            let before = text(of: status)
            waitUntil(timeout: 8, "the import counts move (still \"\(before)\")") { self.text(of: status) != before }
        }
        return status
    }

    func testC1_ImportRunning_DetailsStayOpen() throws {
        let status = launchRunningImport()
        let details = element("import.details")
        if isPad && !details.waitForExistence(timeout: 10) {
            skipped = true
            throw XCTSkip("NOT RUN on iPad: its import screen has no Details button (layout difference, nothing to test)")
        }
        appears(details, timeout: 10, "the Details button")
        // The scene opens Details by itself after a moment; start from a known state either way.
        waitUntil(timeout: 6, "Details has a state (\"\(valueText(of: details))\")") { ["Expanded", "Collapsed"].contains(self.valueText(of: details)) }
        if valueText(of: details) == "Expanded" {
            tap(details, "Details")
            waitUntil("Details collapsed after a tap") { self.valueText(of: details) == "Collapsed" }
        }
        tap(details, "Details")
        waitUntil("Details expanded after a tap (\"\(valueText(of: details))\")") { self.valueText(of: details) == "Expanded" }
        // It must not close by itself while the counts move (a missing element for an instant is not "closed").
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.valueText(of: details) == "Collapsed" }, object: nil)
        closed.isInverted = true
        XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 3), .completed, "Details closed by itself within 3 s while progress updated")
        XCTAssertTrue(text(of: status).hasPrefix("Importing"), "the import still runs: \"\(text(of: status))\"")
    }

    /// Pause, Resume, then the More menu stays open and End Import… asks first; Cancel leaves the import running.
    func testC2_ImportRunning_PauseResumeAndMoreMenu() { runC2(.hz(4)) }
    func testC2s_ImportRunning_PauseResumeAndMoreMenu_1Hz() { runC2(.hz(1)) }
    func testC2n_ImportRunning_PauseResumeAndMoreMenu_NoTicker() { runC2(.off) }

    private func runC2(_ tick: Tick) {
        executionTimeAllowance = 120
        let status = launchRunningImport(tick: tick)
        let slot = element("import.slotButton")
        appears(slot, timeout: 10, "the one button under the status")
        XCTAssertEqual(text(of: slot), "Pause", "the button of a running import")
        tap(slot, "Pause")
        waitUntil(timeout: 10, "the status says Paused after Pause (\"\(text(of: status))\")") { self.text(of: status).hasPrefix("Paused") }
        waitUntil(timeout: 6, "the button says Resume (\"\(text(of: slot))\")") { self.text(of: slot).hasPrefix("Resume") }
        tap(slot, "Resume")
        waitUntil(timeout: 10, "the status says Importing again after Resume (\"\(text(of: status))\")") { self.text(of: status).hasPrefix("Importing") }
        waitUntil(timeout: 6, "the button says Pause again (\"\(text(of: slot))\")") { self.text(of: slot) == "Pause" }

        tap(element("import.more"), "the More menu of the import screen")
        let end = app.buttons["End Import\u{2026}"].firstMatch
        appears(end, timeout: 6, "End Import… in the More menu")
        stays(end, "the More menu")
        tap(end, atCenter: true, "End Import…")
        let alert = app.alerts.firstMatch
        let sheet = app.sheets.firstMatch
        waitUntil(timeout: 8, "the End Import confirmation (alert or sheet)") { alert.exists || sheet.exists }
        let cancelButton = app.buttons["Cancel"].firstMatch
        if cancelButton.exists { cancelButton.tap() } else { dismissPopup { !alert.exists && !sheet.exists } }
        waitUntil("the confirmation closed after Cancel") { !alert.exists && !sheet.exists }
        XCTAssertTrue(text(of: status).hasPrefix("Importing"), "Cancel leaves the import running, but the status says \"\(text(of: status))\"")
    }

    // MARK: D. Import root: unfinished imports whose card is away

    /// Cancels the open confirmation: its Cancel or Keep It button if the dialog shows one, else a tap outside it.
    private func cancelConfirmation(gone: @escaping () -> Bool) {
        let keep = app.buttons["Keep It"].firstMatch
        let cancel = app.buttons["Cancel"].firstMatch
        if keep.exists { keep.tap() } else if cancel.exists { cancel.tap() } else { dismissPopup(until: gone) }
    }

    /// The unfinished imports each have a direct "Remove From List…: <card>" button (no ... menu any more).
    func testD_ImportRoot_RemoveFromList() {
        launch("import-in-progress-away", tick: .off)
        let rows = buttons(startingWith: "Remove From List\u{2026}: ")
        appears(rows.element(boundBy: 2), timeout: 30, "three unfinished imports with a Remove From List… button")
        XCTAssertEqual(rows.count, 3)
        let target = app.buttons["Remove From List\u{2026}: SAMPLE_CARD_B"]
        let question = app.staticTexts["Remove this unfinished import?"]

        // Cancel keeps the row.
        tap(target, "Remove From List… of SAMPLE_CARD_B")
        appears(question, timeout: 6, "the confirmation question after Remove From List…")
        let count = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "items still to do")).firstMatch
        appears(count, timeout: 3, "the confirmation says how many items are still to do")
        cancelConfirmation { !question.exists }
        waitUntil("the confirmation closed") { !question.exists }
        XCTAssertEqual(rows.count, 3, "Cancel must keep every row")
        XCTAssertTrue(target.exists, "SAMPLE_CARD_B is still listed after Cancel")

        // Confirming removes exactly that row.
        tap(target, "Remove From List… of SAMPLE_CARD_B (second time)")
        appears(question, timeout: 6, "the confirmation question (second time)")
        tap(app.buttons["Discard Unfinished Import"].firstMatch, "the confirm button")
        waitUntil(timeout: 8, "SAMPLE_CARD_B is gone from the list") { !target.exists }
        XCTAssertEqual(rows.count, 2, "exactly one row is removed")
        XCTAssertTrue(app.buttons["Remove From List\u{2026}: SAMPLE_CARD"].exists, "SAMPLE_CARD is still listed")
        XCTAssertTrue(app.buttons["Remove From List\u{2026}: SAMPLE_CARD_WITH_A_LONGER_NAME"].exists, "the third card is still listed")
    }

    // MARK: E. Import report

    func testE1_ImportReport_OpensAndCloses() {
        launch("import-report-what-happened", tick: .off)
        let bar = app.navigationBars["Import report"]
        appears(bar, timeout: 30, "the Import report")
        stays(bar, seconds: 2, "the Import report")
        tap(bar.buttons["Close"], "Close in the report")
        waitUntil(timeout: 8, "the report closed") { !bar.exists }
    }

    func testE2_ImportRecent_NeedsYouRowOpensReport() {
        launch("import-recent-needs-you", tick: .off)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "SAMPLE_CARD", "Needs You")).firstMatch
        appears(row, timeout: 30, "a Recent Imports row that says Needs You")
        tap(row, "the Needs You row")
        let bar = app.navigationBars["Import report"]
        appears(bar, timeout: 8, "the report of the Needs You import")
        tap(bar.buttons["Close"], "Close in the report")
        waitUntil(timeout: 8, "the report closed") { !bar.exists }
    }

    // MARK: F. Cull burst list

    func testF1_CullBursts_FilterMenuStaysOpen() { runF1(.hz(4)) }
    func testF1s_CullBursts_FilterMenuStaysOpen_1Hz() { runF1(.hz(1)) }
    func testF1n_CullBursts_FilterMenuStaysOpen_NoTicker() { runF1(.off) }

    private func runF1(_ tick: Tick) {
        executionTimeAllowance = 120
        launch("cull-bursts", tick: tick)
        let menu = buttons(startingWith: "Show:").firstMatch
        for round in 1...4 {
            probe("cull-bursts round \(round)")
            if menu.waitForExistence(timeout: 10) { break }
        }
        appears(menu, timeout: 10, "the Show filter of the burst list")
        XCTAssertEqual(text(of: menu), "Show: All")
        tap(menu, "the Show filter")
        let option = app.buttons["Needs review"].firstMatch
        appears(option, timeout: 6, "Needs review in the filter menu")
        stays(option, "the filter menu")
        tap(option, "Needs review")
        waitUntil(timeout: 8, "the filter says Needs review (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: Needs review" }
        tap(menu, "the Show filter again")
        tap(app.buttons["All"].firstMatch, "All in the filter menu")
        waitUntil(timeout: 8, "the filter says All again (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: All" }
    }

    func testF2_CullReviewedEarlier_FilterAndReviewAgain() {
        launch("cull-reviewed-earlier", tick: .off)
        let menu = buttons(startingWith: "Show:").firstMatch
        appears(menu, timeout: 40, "the Show filter of the burst list")
        waitUntil(timeout: 60, "the list is filtered to Reviewed earlier (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: Reviewed earlier" }
        let rows = app.descendants(matching: .any).matching(identifier: "cull.burstRow")
        appears(rows.firstMatch, timeout: 10, "a reviewed-earlier burst")
        let reviewed = rows.count
        XCTAssertGreaterThan(reviewed, 0)

        tap(menu, "the Show filter")
        let all = app.buttons["All"].firstMatch
        appears(all, timeout: 6, "All in the filter menu")
        stays(all, "the filter menu")
        tap(all, "All")
        waitUntil(timeout: 8, "the filter says All (\"\(text(of: menu))\")") { self.text(of: menu) == "Show: All" }
        waitUntil(timeout: 8, "All lists more bursts than Reviewed earlier did (\(reviewed))") { rows.count > reviewed }

        tap(menu, "the Show filter")
        tap(app.buttons["Reviewed earlier"].firstMatch, "Reviewed earlier in the filter menu")
        waitUntil(timeout: 8, "the list is back to the reviewed bursts (\(rows.count) shown, \(reviewed) expected)") { rows.count == reviewed }

        tap(app.buttons["Review Again"].firstMatch, "Review Again on a reviewed burst")
        waitUntil(timeout: 8, "the burst left the Reviewed earlier list (was \(reviewed), now \(rows.count))") { rows.count == reviewed - 1 }
    }

    // MARK: G. Cull review

    private func launchCullReview(_ tick: Tick) {
        executionTimeAllowance = 120
        launch("cull-review", tick: tick)
        let keep = app.buttons["Keep"].firstMatch
        for round in 1...4 {
            probe("cull-review round \(round)")
            if keep.waitForExistence(timeout: 10) { break }
        }
        appears(keep, timeout: 10, "the Keep button of the burst review")
        print("DIAG|cull-review|Keep frame \(keep.frame)|window \(app.windows.firstMatch.frame)|enabled \(keep.isEnabled)")
        waitUntil(timeout: 20, "frames to decide") { self.buttons(endingWith: ", undecided").count > 0 }
    }

    /// Keep and Reject change a frame, Undo restores it, and the burst options menu stays open.
    func testG1_CullReview_KeepRejectUndoAndMenu() { runG1(.hz(4)) }
    func testG1s_CullReview_KeepRejectUndoAndMenu_1Hz() { runG1(.hz(1)) }
    func testG1n_CullReview_KeepRejectUndoAndMenu_NoTicker() { runG1(.off) }

    private func runG1(_ tick: Tick) {
        launchCullReview(tick)
        let kept = buttons(endingWith: ", keep")
        let rejected = buttons(endingWith: ", reject")
        let keepBefore = kept.count
        let rejectBefore = rejected.count

        tap(app.buttons["Keep"].firstMatch, atCenter: true, "Keep")
        waitUntil("a frame is marked keep (was \(keepBefore), now \(kept.count))") { kept.count > keepBefore }
        waitUntil(timeout: 5, "an enabled Undo after Keep") { self.enabledUndo() != nil }
        enabledUndo()?.tap()
        waitUntil("Undo takes the keep mark back (was \(keepBefore), now \(kept.count))") { kept.count == keepBefore }

        tap(app.buttons["Reject"].firstMatch, atCenter: true, "Reject")
        waitUntil("a frame is marked reject (was \(rejectBefore), now \(rejected.count))") { rejected.count > rejectBefore }
        waitUntil(timeout: 5, "an enabled Undo after Reject") { self.enabledUndo() != nil }
        enabledUndo()?.tap()
        waitUntil("Undo takes the reject mark back (was \(rejectBefore), now \(rejected.count))") { rejected.count == rejectBefore }

        tap(app.buttons["Burst and view options"].firstMatch, "the burst options menu")
        let item = app.buttons["Burst to Video\u{2026}"].firstMatch
        appears(item, timeout: 6, "Burst to Video… in the burst options menu")
        stays(item, "the burst options menu")
    }

    /// The button that timed out in an earlier, flaky test: is it a real stall?
    func testG2_CullReview_AcceptSuggestionsDecidesTheBurst() { runG2(.hz(4)) }
    func testG2s_CullReview_AcceptSuggestionsDecidesTheBurst_1Hz() { runG2(.hz(1)) }
    func testG2n_CullReview_AcceptSuggestionsDecidesTheBurst_NoTicker() { runG2(.off) }

    private func runG2(_ tick: Tick) {
        launchCullReview(tick)
        // Accept Suggestions lives in the burst options menu (Keep Best 1 / 2 are under the photo). The menu item
        // reads "Accept: Keep 3, Reject 9" once the burst is analysed ("Analyzing…" before), so it is found by
        // its title; the VoiceOver label is matched too in case the system uses it for menu items.
        let menu = app.buttons["Burst and view options"].firstMatch
        let accept = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accept")).firstMatch
        var ready = false
        // Does the analysis move at all? One line per 5 s with the progress words on screen.
        for round in 1...8 {
            tap(menu, "the burst options menu")
            _ = accept.waitForExistence(timeout: 3)
            ready = accept.exists && accept.isEnabled
            let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "left of", "Analyz")).firstMatch
            print("PROGRESS|cull-review|round \(round)|\(words.exists ? words.label : "(no progress text)")|accept enabled: \(ready)")
            if ready { break }
            dismissPopup { !accept.exists }
            let pause = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in false }, object: nil)
            _ = XCTWaiter().wait(for: [pause], timeout: 5)
        }
        XCTAssertTrue(ready, "Accept Suggestions is enabled in the burst options menu (analysis finished and suggestions to accept)")
        guard ready else { return }
        let start = Date()
        tap(accept, atCenter: true, "Accept Suggestions in the burst options menu")
        waitUntil(timeout: 5, "the burst is decided within 5 s of tapping Accept (an Undo turns on)") { self.enabledUndo() != nil }
        print("INTERACTION|\(device)|accept-suggestions answered in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    /// Keep Best 1 sits under the photo in Burst Review: once the burst is analysed it decides the whole burst
    /// in one tap, and Undo takes it back.
    func testG3_CullReview_KeepBestOneDecidesTheBurst() {
        launchCullReview(.hz(4))
        let keepBest = app.buttons["cull.keepBest1"].firstMatch
        appears(keepBest, timeout: 20, "Keep Best 1 under the photo")
        waitUntil(timeout: 40, "Keep Best 1 is enabled (the burst is analysed)") { keepBest.exists && keepBest.isEnabled }
        tap(keepBest, atCenter: true, "Keep Best 1")
        waitUntil(timeout: 5, "the burst is decided within 5 s of tapping Keep Best 1 (an Undo turns on)") { self.enabledUndo() != nil }
    }

    // MARK: H. Activity pill

    /// The pill has Pause or Resume and a plain End Import button (no More menu any more); ending asks first.
    private func confirmEnd(endButton: XCUIElement) {
        tap(endButton, "End Import on the pill")
        let confirmation = app.alerts.firstMatch
        let sheet = app.sheets.firstMatch
        waitUntil(timeout: 6, "a confirmation appears after End Import") { confirmation.exists || sheet.exists }
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() } else { dismissPopup { !confirmation.exists && !sheet.exists } }
        waitUntil("the confirmation closed") { !confirmation.exists && !sheet.exists }
    }

    func testH1_ActivityPill_PauseResumeAndEnd() {
        launch("activity-pill-import-running")
        let pause = app.buttons["Pause Import"].firstMatch
        appears(pause, timeout: 40, "Pause on the activity pill (the pill is on screen)")
        let end = app.buttons["End Import"].firstMatch
        appears(end, timeout: 6, "End Import on the pill")
        stays(pause, "the pill's Pause button")
        tap(pause, "Pause on the pill")
        tap(app.buttons["Resume Import"].firstMatch, "Resume on the pill after Pause")
        appears(app.buttons["Pause Import"].firstMatch, timeout: 10, "Pause on the pill after Resume")
        confirmEnd(endButton: end)
        XCTAssertTrue(app.buttons["Pause Import"].firstMatch.exists, "Cancel leaves the import running")
    }

    func testH2_ActivityPill_PausedImportEnd() {
        launch("activity-pill-import-paused")
        let resume = app.buttons["Resume Import"].firstMatch
        appears(resume, timeout: 40, "Resume on the pill of a paused import (the pill is on screen)")
        let end = app.buttons["End Import"].firstMatch
        appears(end, timeout: 6, "End Import on the pill")
        stays(end, "the pill's End Import button")
        confirmEnd(endButton: end)
        XCTAssertTrue(app.buttons["Resume Import"].firstMatch.exists, "Cancel leaves the import paused")
    }

    // MARK: I. Tabs during a running import

    func testI_TabSwitchingDuringRunningImport() {
        executionTimeAllowance = 170
        launch("import-running")
        let status = element("import.status")
        appears(status, timeout: 40, "the running import")
        waitUntil(timeout: 20, "the status says Importing") { self.text(of: status).hasPrefix("Importing") }
        let importTab = tabButton("Import")
        let cullTab = tabButton("Cull")
        let deviceTab = tabButton(onDeviceTitle)
        let learnTab = tabButton("Learn")
        for round in 1...5 {
            for (title, tab) in [("Cull", cullTab), (onDeviceTitle, deviceTab), ("Learn", learnTab), ("Import", importTab)] {
                tab.tap()
                waitUntil(timeout: 2, "round \(round): the app answers within 2 s: tab \(title) is selected") { tab.isSelected }
                if title == "Import" {
                    let again = element("import.status")
                    appears(again, timeout: 6, "round \(round): the import screen after switching back")
                    waitUntil(timeout: 6, "round \(round): the import still shows Importing (\"\(self.text(of: again))\")") {
                        self.text(of: again).hasPrefix("Importing")
                    }
                }
            }
        }
    }

    // MARK: L. Learn tab

    /// The fourth tab opens the Learn home screen (large title, Camera Guides, Practice), with no Back button,
    /// and the guides open from it and come back.
    func testL1_LearnTab_OpensTheHomeScreen() {
        launch("cameras", tick: .off, extra: ["-SampleLearnTab", "full"])
        let learnTab = tabButton("Learn")
        appears(learnTab, timeout: 20, "the Learn tab in the tab bar")
        learnTab.tap()
        waitUntil(timeout: 6, "the Learn tab is selected") { learnTab.isSelected }
        appears(app.navigationBars["Learn"], timeout: 10, "the Learn home screen's title")
        let guides = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Camera Guides")).firstMatch
        appears(guides, timeout: 6, "the Camera Guides row")
        XCTAssertFalse(app.navigationBars["Learn"].buttons["Back"].exists, "a tab root has no Back button")
        // Away and back: the screen is still there.
        tabButton("Import").tap()
        learnTab.tap()
        appears(app.navigationBars["Learn"], timeout: 6, "Learn again after switching tabs")
    }

    /// First time: no photos read and no manual added. The start card offers the read; nothing starts by itself.
    func testL2_LearnTab_FirstTimeEmptyStates() {
        launch("cameras", tick: .off, extra: ["-SampleLearnTab", "empty"])
        appears(app.navigationBars["Learn"], timeout: 20, "Learn opens on its tab")
        appears(app.buttons["Read Photo Details"], timeout: 6, "the start card's button")
        appears(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "No manuals yet")).firstMatch, timeout: 6,
                "the Camera Manuals row says there are no manuals yet")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Reading photo details")).firstMatch.exists,
                       "no read starts by itself")
    }

    // MARK: J. Settings

    func testJ1_Settings_AppearanceKeepsItsValue() throws {
        throw XCTSkip("The app is dark only (Instrument look): Settings no longer shows the Appearance control.")
        launch("settings", tick: .off)
        let control = app.segmentedControls.firstMatch
        appears(control, timeout: 30, "the Appearance control on the first Settings page")
        for title in ["Dark", "System"] {
            tap(control.buttons[title], "\(title) in Appearance")
            waitUntil("\(title) is selected") { control.buttons[title].isSelected }
            // Leave the page and come back.
            tap(app.buttons["Cull Settings"].firstMatch, "Cull Settings")
            appears(app.navigationBars["Cull Settings"], timeout: 8, "the Cull Settings page")
            tap(app.navigationBars.buttons["Settings"].firstMatch, "the back button")
            appears(app.segmentedControls.firstMatch, timeout: 8, "the first Settings page again")
            waitUntil("\(title) is still selected after leaving and coming back") {
                self.app.segmentedControls.firstMatch.buttons[title].isSelected
            }
        }
    }

    func testJ2_Settings_CullOptionToggleKeepsItsValue() {
        launch("settings-culling", tick: .off)
        let toggle = app.switches.firstMatch
        appears(toggle, timeout: 30, "the first switch on Cull Settings")
        let before = valueText(of: toggle)
        XCTAssertTrue(toggle.isEnabled, "the first Cull Settings switch is enabled")
        // A SwiftUI Toggle: first tap the switch element, then (if nothing changed) its trailing edge, where the control is.
        toggle.tap()
        let flipped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.valueText(of: toggle) != before }, object: nil)
        if XCTWaiter().wait(for: [flipped], timeout: 3) != .completed {
            print("INTERACTION|\(device)|J2: a tap in the middle of the switch row did not change it; trying the trailing edge")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        waitUntil("the switch changes (\"\(before)\" -> \"\(valueText(of: toggle))\")") { self.valueText(of: toggle) != before }
        let changed = valueText(of: toggle)
        tap(app.navigationBars.buttons.firstMatch, "the back button")
        tap(app.buttons["Cull Settings"].firstMatch, "Cull Settings again")
        let again = app.switches.firstMatch
        appears(again, timeout: 8, "the switch after coming back")
        XCTAssertEqual(valueText(of: again), changed, "the switch kept its value after leaving and coming back")
    }

    // MARK: Q. Quiet window: is the main thread blocked when nobody queries it?

    /// Launches a scene, leaves the app completely alone for 20 s (no queries, no waits that query), then reports
    /// how long a first query and a count of every element take. The app's own heartbeat (HEARTBEAT lines in the
    /// job log, between the QUIET start and end lines) says how late the main thread answered in the quiet window.
    /// A large gap in the quiet window is the app's; a large cost per query, with a small gap while quiet, is the
    /// cost of reading a big accessibility tree.
    private func quiet(_ scene: String, tick: Tick) {
        executionTimeAllowance = 150
        let label = "\(scene)|\(tick.isOn ? "ticker on" : "ticker off")"
        launch(scene, tick: tick)
        print("QUIET|\(label)|start (20 s, no queries)")
        Thread.sleep(forTimeInterval: 20)   // deliberate: the point of this test is to not touch the app
        print("QUIET|\(label)|end")
        var began = Date()
        let buttons = app.buttons.count
        print("QUIET|\(label)|first query (buttons.count = \(buttons)) took \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
        began = Date()
        let all = app.descendants(matching: .any).count
        print("QUIET|\(label)|counting every element (\(all)) took \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
        let beat = element("sample.heartbeat")
        print("QUIET|\(label)|heartbeat value after the queries: \(beat.exists ? valueText(of: beat) : "(none)")")
    }

    func testQ1_Quiet_ImportRunning_TickerOff() { quiet("import-running", tick: .off) }
    func testQ2_Quiet_ImportRunning_TickerOn() { quiet("import-running", tick: .hz(4)) }
    func testQ3_Quiet_BestPhotos_TickerOff() { quiet("best-photos-full", tick: .off) }
    func testQ4_Quiet_BestPhotos_TickerOn() { quiet("best-photos-full", tick: .hz(4)) }
    func testQ5_Quiet_ImportInProgressAway() { quiet("import-in-progress-away", tick: .off) }
    func testQ6_Quiet_CullBursts() { quiet("cull-bursts", tick: .off) }
    func testQ7_Quiet_CullReview() { quiet("cull-review", tick: .off) }
    func testQ8_Quiet_WildlifeReading() { quiet("wildlife-reading", tick: .off) }
    func testQ9_Quiet_ActivityPill() { quiet("activity-pill-import-running", tick: .off) }

    // MARK: K. Editors

    func testK1_PhotoEditor_SliderMovesAndCloseCloses() {
        launch("photo-editor", tick: .off)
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
        launch("video-editor-speed", tick: .off)
        let slider = app.sliders.firstMatch
        appears(slider, timeout: 90, "a slider in the video editor")
        let before = valueText(of: slider)
        slider.adjust(toNormalizedSliderPosition: 0.9)
        if valueText(of: slider) == before { slider.adjust(toNormalizedSliderPosition: 0.1) }
        waitUntil(timeout: 8, "the slider value changes (was \"\(before)\", now \"\(valueText(of: slider))\")") { self.valueText(of: slider) != before }
        for _ in 0..<3 where !element("sample.editorClosed").exists {
            let close = app.buttons["Close"].firstMatch
            if close.waitForExistence(timeout: 5) { close.tap() }
            if element("sample.editorClosed").waitForExistence(timeout: 4) { break }
        }
        appears(element("sample.editorClosed"), timeout: 8, "the video editor closed")
    }
}
