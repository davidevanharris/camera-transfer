import XCTest
import UIKit

// Launch / background / foreground / rotate loop on each tab of the real app (not sample mode):
// the app must keep running and keep the selected tab. Findings print as "DEEPLIFE|" lines and
// also fail the test.

final class LifecycleTests: XCTestCase {
    private func emit(_ parts: [String]) {
        print((["DEEPLIFE", Sweep.deviceName] + parts).joined(separator: "|"))
    }

    private func tabButton(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[title]
        return inBar.exists ? inBar : app.buttons[title].firstMatch
    }

    private func isSelected(_ app: XCUIApplication, _ title: String) -> Bool {
        let button = tabButton(app, title)
        return button.exists && button.isSelected
    }

    func testBackgroundForegroundRotateKeepsTab() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for title in ["Allow Full Access", "Allow", "OK", "Don\u{2019}t Allow", "Not Now"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let tabs = ["Import", "Cull", "On \(device)"]
        var problems: [String] = []
        for round in 0..<2 {
            for tab in tabs {
                let button = tabButton(app, tab)
                guard button.waitForExistence(timeout: 10) else {
                    problems.append("tab \(tab) not found")
                    emit(["ISSUE", tab, "tab button not found"])
                    continue
                }
                button.tap()
                Thread.sleep(forTimeInterval: 1.5)
                XCUIDevice.shared.press(.home)
                Thread.sleep(forTimeInterval: 2)
                app.activate()
                Thread.sleep(forTimeInterval: 2)
                if app.state != .runningForeground {
                    problems.append("\(tab): app not running after background/foreground (round \(round))")
                    emit(["ISSUE", tab, "not running after foreground", "state \(app.state.rawValue)"])
                    app.launch()
                    continue
                }
                if !isSelected(app, tab) {
                    problems.append("\(tab): selected tab not kept after background/foreground")
                    emit(["ISSUE", tab, "tab not kept after background"])
                }
                XCUIDevice.shared.orientation = .landscapeLeft
                Thread.sleep(forTimeInterval: 2)
                XCUIDevice.shared.orientation = .portrait
                Thread.sleep(forTimeInterval: 2)
                if app.state != .runningForeground {
                    problems.append("\(tab): crashed on rotation")
                    emit(["ISSUE", tab, "crashed on rotation"])
                    app.launch()
                    continue
                }
                if !isSelected(app, tab) {
                    problems.append("\(tab): selected tab not kept after rotation")
                    emit(["ISSUE", tab, "tab not kept after rotation"])
                }
                emit(["OK", tab, "round \(round)"])
            }
            // Relaunch: the stored tab comes back.
            let last = tabs[round % tabs.count]
            tabButton(app, last).tap()
            Thread.sleep(forTimeInterval: 1)
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 1)
            app.terminate()
            app.launch()
            Thread.sleep(forTimeInterval: 3)
            if !isSelected(app, last) {
                emit(["NOTE", last, "tab after relaunch is not the last one used"])
            }
        }
        XCTAssertEqual(problems, [], problems.joined(separator: "; "))
    }
}
