import XCTest
import UIKit

// QA launch and navigation smoke (tools/qa-deep, workflow qa-deep.yml): cold launch time, every
// -SampleScreen scene (no crash, no hang over 10 s, rotation on iPad), tab switching with every sheet
// reachable in sample mode opened and closed, background/foreground with a simulated memory warning,
// and the Last Look delete path through iOS's own confirmation (Debug harness scenario qa-lastlook).
// Results print as "QAUI|…" lines; problems also fail the test. Generated sample data only.

final class QASmokeUITests: XCTestCase {
    static let scenes = ["cameras", "ricoh", "om3", "dji", "sony", "manual-join", "auto-transfer", "import", "import-empty",
                         "import-scan", "import-options", "import-running", "import-nothing-added", "import-unfinished",
                         "import-unreadable", "import-start", "import-step2", "import-paused", "import-stopped", "import-done",
                         "library", "raw-pairing", "cull", "cull-bursts", "cull-review", "cull-inspect", "cull-best", "cull-full",
                         "cull-full-compare", "settings", "privacy", "diagnostics", "welcome", "activity-pill", "history-timeline",
                         "settings-search", "whats-new", "undo-banner", "video-editor", "photo-editor", "photo-editor-crop", "photo-editor-masks"]

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    private func emit(_ parts: [String]) {
        print((["QAUI", device] + parts).joined(separator: "|"))
    }

    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 1_500
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Allow Full Access", "Allow", "OK", "Not Now"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    /// Labels of the buttons on screen from ONE snapshot of the hierarchy. Reading
    /// `allElementsBoundByIndex` element by element fails with "No matches found for Element at index N"
    /// when the screen changes between two reads (a sample screen's timers), which is test drift, not a
    /// missing control. Retries; an empty list when the screen never settles.
    private func buttonLabels(_ app: XCUIApplication, limit: Int = 60) -> [String] {
        func collect(_ node: XCUIElementSnapshot, into labels: inout [String]) {
            if node.elementType == .button { labels.append(node.label) }
            for child in node.children { collect(child, into: &labels) }
        }
        for _ in 0..<3 {
            if let snapshot = try? app.snapshot() {
                var labels: [String] = []
                collect(snapshot, into: &labels)
                return Array(labels.prefix(limit))
            }
            Thread.sleep(forTimeInterval: 1)
        }
        return []
    }

    /// Seconds a trivial query takes: a hung main thread makes it slow.
    private func probe(_ app: XCUIApplication) -> Double {
        let start = Date()
        _ = app.windows.firstMatch.exists
        return Date().timeIntervalSince(start)
    }

    // MARK: Cold launch

    func testColdLaunchTime() {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) {
            let app = XCUIApplication()
            app.launchArguments = ["-SampleScreen", "cameras"]
            app.launch()
        }
        var times: [Double] = []
        for _ in 0..<3 {
            let app = XCUIApplication()
            app.launchArguments = ["-SampleScreen", "cameras"]
            app.terminate()
            let start = Date()
            app.launch()
            _ = app.windows.firstMatch.waitForExistence(timeout: 30)
            times.append(Date().timeIntervalSince(start))
            app.terminate()
        }
        emit(["coldLaunch", "wallSeconds=" + times.map { String(format: "%.2f", $0) }.joined(separator: ",")])
    }

    // MARK: Every scene

    func testEverySampleSceneLaunchesWithoutCrashOrHang() {
        var problems: [String] = []
        for scene in Self.scenes {
            emit(["sceneStart", scene])  // the last one before a failure names the scene that hung
            let app = XCUIApplication()
            app.launchArguments = ["-SampleScreen", scene]
            let start = Date()
            app.launch()
            let up = app.wait(for: .runningForeground, timeout: 15)
            let launchSeconds = Date().timeIntervalSince(start)
            Thread.sleep(forTimeInterval: 2.5)
            let probeSeconds = probe(app)
            var state = app.state == .runningForeground ? "ok" : "state\(app.state.rawValue)"
            if !up || app.state == .notRunning { state = "crashed" }
            if probeSeconds > 10 { state = "hang" }
            var rotated = "-"
            if device == "iPad", state == "ok" {
                XCUIDevice.shared.orientation = .landscapeLeft
                Thread.sleep(forTimeInterval: 1.5)
                XCUIDevice.shared.orientation = .portrait
                Thread.sleep(forTimeInterval: 1.5)
                rotated = app.state == .runningForeground && probe(app) < 10 ? "ok" : "crashed-on-rotation"
                if rotated != "ok" { state = rotated }
            }
            emit(["scene", scene, state, String(format: "launch=%.2f", launchSeconds), String(format: "probe=%.2f", probeSeconds), "rotate=\(rotated)"])
            if state != "ok" { problems.append("\(scene): \(state)") }
            app.terminate()
        }
        XCTAssertEqual(problems, [], problems.joined(separator: "; "))
    }

    // MARK: Tabs and sheets in sample mode

    private static let unsafeWords = ["Delete", "Erase", "Remove", "Format", "Reset", "Forget", "Sign", "Discard", "Clear", "Share",
                                      "Export", "Open Settings", "Report", "Send", "Buy", "Copy Link"]
    private static let closeWords = ["Done", "Cancel", "Close", "Not Now", "OK", "Back", "Dismiss"]

    private func tabButtons(_ app: XCUIApplication) -> [String] {
        let bar = app.tabBars.firstMatch
        if bar.exists {
            return bar.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        }
        return []
    }

    private func close(_ app: XCUIApplication) -> String {
        for word in Self.closeWords {
            let button = app.buttons[word].firstMatch
            if button.exists, button.isHittable {
                button.tap()
                return word
            }
        }
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists, back.isHittable, !back.label.isEmpty {
            back.tap()
            return "back"
        }
        app.swipeDown(velocity: .fast)
        return "swipe"
    }

    func testTabsAndEverySheetOpenAndClose() {
        var problems: [String] = []
        var opened = 0
        for scene in ["cameras", "library", "settings", "import-done", "cull-review"] {
            let app = XCUIApplication()
            app.launchArguments = ["-SampleScreen", scene]
            app.launch()
            guard app.wait(for: .runningForeground, timeout: 15) else {
                problems.append("\(scene): did not start")
                continue
            }
            Thread.sleep(forTimeInterval: 2)
            let tabs = tabButtons(app)
            emit(["tabs", scene, tabs.joined(separator: ",")])
            // Tab switching.
            for tab in tabs {
                let button = app.tabBars.buttons[tab].firstMatch
                guard button.exists else { continue }
                button.tap()
                Thread.sleep(forTimeInterval: 0.8)
                if app.state != .runningForeground {
                    problems.append("\(scene): crashed switching to tab \(tab)")
                    app.launch()
                }
            }
            if let first = tabs.first { app.tabBars.buttons[first].firstMatch.tap() }
            // Every button on the first screen of each tab: tap it, close what it opened.
            for tab in (tabs.isEmpty ? [""] : tabs) {
                if !tab.isEmpty { app.tabBars.buttons[tab].firstMatch.tap() }
                Thread.sleep(forTimeInterval: 1)
                let labels = Array(Set(buttonLabels(app)))
                    .filter { label in !label.isEmpty && !tabs.contains(label) && !Self.unsafeWords.contains { label.localizedCaseInsensitiveContains($0) } }
                    .sorted().prefix(25)
                let deadline = Date().addingTimeInterval(120)
                for label in labels where Date() < deadline {
                    emit(["next", scene, tab, label])
                    let button = app.buttons[label].firstMatch
                    // The label is printed BEFORE the tap, so a stall names its button in the job log.
                    let enabled = button.exists ? button.isEnabled : false
                    // isHittable raises a test failure ("Activation point invalid") for a control whose frame is
                    // empty (folded into a menu, off screen), so the frame is read instead.
                    let frame = button.exists ? button.frame : .zero
                    let usable = frame.width > 1 && frame.height > 1 && !frame.isNull && !frame.isInfinite
                    emit(["tapping", scene, tab, label, "exists=\(button.exists)", "enabled=\(enabled)", "frame=\(Int(usable ? frame.width : 0))x\(Int(usable ? frame.height : 0))"])
                    // A disabled control (Accept Suggestions waits until every frame of the burst is
                    // analysed) is not tapped: the tap would wait for it to become enabled.
                    guard button.exists, enabled, usable else { continue }
                    let before = app.buttons.count
                    let tapStart = Date()
                    button.tap()
                    if Date().timeIntervalSince(tapStart) > 20 {
                        emit(["slowTap", scene, tab, label, String(format: "%.1fs", Date().timeIntervalSince(tapStart))])
                        problems.append("\(scene)/\(tab): tapping \(label) took over 20 s")
                        break  // leave this tab: the rest of its buttons are not tried
                    }
                    Thread.sleep(forTimeInterval: 1.2)
                    if app.state != .runningForeground {
                        problems.append("\(scene)/\(tab): crashed after tapping \(label)")
                        emit(["sheet", scene, tab, label, "CRASH"])
                        app.launch()
                        Thread.sleep(forTimeInterval: 2)
                        if !tab.isEmpty { app.tabBars.buttons[tab].firstMatch.tap() }
                        continue
                    }
                    let probeSeconds = probe(app)
                    if probeSeconds > 10 { problems.append("\(scene)/\(tab): hang after tapping \(label)") }
                    let changed = app.buttons.count != before
                    var how = "-"
                    if changed {
                        opened += 1
                        how = close(app)
                        Thread.sleep(forTimeInterval: 1)
                        if app.state != .runningForeground {
                            problems.append("\(scene)/\(tab): crashed closing what \(label) opened")
                            app.launch()
                            Thread.sleep(forTimeInterval: 2)
                        }
                    }
                    emit(["sheet", scene, tab, label, changed ? "opened" : "same", "closedBy=\(how)", String(format: "probe=%.2f", probeSeconds)])
                    // Back on the tab's own screen for the next button.
                    if !tab.isEmpty, app.tabBars.buttons[tab].firstMatch.exists { app.tabBars.buttons[tab].firstMatch.tap() }
                }
            }
            app.terminate()
        }
        emit(["sheetsOpened", "\(opened)"])
        XCTAssertEqual(problems, [], problems.joined(separator: "; "))
    }

    // MARK: Background, foreground and a memory warning

    func testBackgroundForegroundAndMemoryWarning() {
        var problems: [String] = []
        for scene in ["cameras", "import-running", "library", "cull-review", "cull-full-compare", "settings", "video-editor", "history-timeline"] {
            let app = XCUIApplication()
            app.launchArguments = ["-SampleScreen", scene, "-QAMemoryWarningAfter", "3"]
            app.launch()
            _ = app.wait(for: .runningForeground, timeout: 15)
            Thread.sleep(forTimeInterval: 5)
            let afterWarning = app.state == .runningForeground
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 2)
            app.activate()
            var back = app.wait(for: .runningForeground, timeout: 20)
            if !back {
                // import-running failed once on an iPhone (passed on the iPad and in the run before):
                // the activate raced the Home press. A second activate tells a slow test from an app that
                // does not come back.
                emit(["lifecycle", scene, "activate-retry"])
                app.activate()
                back = app.wait(for: .runningForeground, timeout: 20)
            }
            let probeSeconds = probe(app)
            let result = afterWarning && back && probeSeconds < 10 ? "ok" : "problem(afterWarning=\(afterWarning),back=\(back))"
            emit(["lifecycle", scene, result, String(format: "probe=%.2f", probeSeconds)])
            if result != "ok" { problems.append("\(scene): \(result)") }
            app.terminate()
        }
        XCTAssertEqual(problems, [], problems.joined(separator: "; "))
    }

    // MARK: Last Look: nothing is deleted unless iOS's confirmation is accepted

    private func statusText(_ app: XCUIApplication, prefix: String, timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let match = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
            if match.exists { return match.label }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return nil
    }

    /// Taps a button of the system's delete confirmation (shown over the app or by SpringBoard).
    private func answerDeleteAlert(_ app: XCUIApplication, confirm: Bool, timeout: TimeInterval) -> String {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for owner in [app, springboard] {
                let alert = owner.alerts.firstMatch
                guard alert.exists else { continue }
                let buttons = alert.buttons.allElementsBoundByIndex
                let wanted = buttons.first { button in
                    confirm ? button.label == "Delete" : (button.label.hasPrefix("Don") && button.label.hasSuffix("Allow"))
                }
                if let wanted {
                    let label = wanted.label
                    wanted.tap()
                    return label
                }
                return "alert without the expected button: " + buttons.map(\.label).joined(separator: ",")
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return "no alert"
    }

    func testLastLookDeletesOnlyAfterTheSystemConfirmation() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["QA_LASTLOOK"] != "1", "runs in the qa-deep workflow (Photos access granted)")
        let app = XCUIApplication()
        app.launchArguments = ["-DeepTest", "qa-lastlook", "-DeepTestLabel", "qa-lastlook-\(device)"]
        app.launch()
        XCTAssertNotNil(statusText(app, prefix: "QALL|ASK|1", timeout: 90), "the first delete request was made")
        let first = answerDeleteAlert(app, confirm: false, timeout: 30)
        emit(["lastLook", "round1", first])
        let round1 = statusText(app, prefix: "QALL|ROUND1", timeout: 60) ?? "no result"
        emit(["lastLook", round1])
        XCTAssertTrue(round1.contains("remaining=4"), "declined: all four still in Photos (\(round1))")
        XCTAssertNotNil(statusText(app, prefix: "QALL|ASK|2", timeout: 30))
        let second = answerDeleteAlert(app, confirm: true, timeout: 30)
        emit(["lastLook", "round2", second])
        let done = statusText(app, prefix: "QALL|DONE", timeout: 90) ?? "no result"
        emit(["lastLook", done])
        XCTAssertTrue(done.contains("failed=0"), done)
        app.terminate()
    }
}
