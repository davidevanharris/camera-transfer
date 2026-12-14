import XCTest
import UIKit

// Layout and accessibility sweep: every sample scene (launch argument -SampleScreen, generated data
// only) at several text sizes, light and dark, with Bold Text, on whatever simulator runs the test.
// For each scene it checks that the app does not crash and shows content, runs Apple's accessibility
// audit, and checks geometry: nothing pushed off the sides of the window, no overlapping buttons, the
// photo keeps its share of the screen in review scenes and actually loads.
//
// Findings are printed as lines starting with "DEEPLAYOUT|" (the workflow collects them into a
// report); they do not fail the test, so one run always gives the whole picture. A crash or a
// scene that never shows content is a finding of kind "crash" / "no-content".
//
// Environment (set with TEST_RUNNER_<name> on the xcodebuild command line):
//   DEEP_SIZES_STD    text sizes on the standard iPhone (default: Large xLarge xxLarge AX1 AX3)
//   DEEP_SIZES_OTHER  text sizes on the other devices (default: Large xLarge AX1)
//   DEEP_DARK         sizes also checked in dark mode (default: xLarge)
//   DEEP_BOLD         sizes also checked with Bold Text (default: xLarge, standard iPhone only)
//   DEEP_SCENES       space-separated scene names (default: all)
//   DEEP_AUDIT        "0" turns the accessibility audit off
//   DEEP_STD_DEVICE   substring of the standard iPhone's name (default "iPhone 17 Pro" excluded Max)

struct SweepScene {
    let name: String
    var launch: String? = nil
    var extra: [String] = []
    /// A review scene: the main photo must load and keep a share of the height.
    var viewer = false
    /// Button to tap after launch (e.g. Compare).
    var tap: String? = nil
    var settle: TimeInterval = 3
}

enum Sweep {
    static let scenes: [SweepScene] = [
        SweepScene(name: "cameras"), SweepScene(name: "ricoh"), SweepScene(name: "om3"), SweepScene(name: "dji"),
        SweepScene(name: "sony"), SweepScene(name: "manual-join"), SweepScene(name: "auto-transfer"),
        SweepScene(name: "import", settle: 5), SweepScene(name: "import-empty"), SweepScene(name: "import-scan", settle: 5),
        SweepScene(name: "import-options", settle: 5), SweepScene(name: "import-result", settle: 4),
        SweepScene(name: "import-failure", settle: 4), SweepScene(name: "import-history"),
        SweepScene(name: "import-staged", settle: 4), SweepScene(name: "import-running", settle: 4),
        SweepScene(name: "import-queue", settle: 4),
        SweepScene(name: "long-import-staged", launch: "import-staged", extra: ["-SampleLong", "YES"], settle: 4),
        SweepScene(name: "safe-to-format"), SweepScene(name: "backup"), SweepScene(name: "rename-card"),
        SweepScene(name: "library", settle: 4), SweepScene(name: "raw-pairing"),
        SweepScene(name: "cull"), SweepScene(name: "cull-bursts", settle: 12),
        SweepScene(name: "cull-review", viewer: true, settle: 14),
        SweepScene(name: "cull-inspect", viewer: true, settle: 14),
        SweepScene(name: "cull-compare", launch: "cull-inspect", viewer: true, tap: "Compare", settle: 14),
        SweepScene(name: "cull-best", settle: 12), SweepScene(name: "cull-apply", settle: 10), SweepScene(name: "cull-import"),
        SweepScene(name: "settings"), SweepScene(name: "privacy"), SweepScene(name: "diagnostics"),
        SweepScene(name: "photo-safety"), SweepScene(name: "photos-access"), SweepScene(name: "raw-pairing-settings"),
        SweepScene(name: "cull-settings"), SweepScene(name: "sony-receiver"), SweepScene(name: "download-history"),
        SweepScene(name: "firmware"), SweepScene(name: "supported-cameras"),
        // Long names and counts in the thousands.
        SweepScene(name: "long-import-scan", launch: "import-scan", extra: ["-SampleLong", "YES"], settle: 6),
        SweepScene(name: "long-import-result", launch: "import-result", extra: ["-SampleLong", "YES"], settle: 5),
        SweepScene(name: "long-import-failure", launch: "import-failure", extra: ["-SampleLong", "YES"], settle: 5),
        SweepScene(name: "long-import-history", launch: "import-history", extra: ["-SampleLong", "YES"]),
        SweepScene(name: "long-backup", launch: "backup", extra: ["-SampleLong", "YES"]),
        SweepScene(name: "long-safe-to-format", launch: "safe-to-format", extra: ["-SampleLong", "YES"])
    ]

    static let categories: [String: String] = [
        "Large": "UICTContentSizeCategoryL", "xLarge": "UICTContentSizeCategoryXL",
        "xxLarge": "UICTContentSizeCategoryXXL", "xxxLarge": "UICTContentSizeCategoryXXXL",
        "AX1": "UICTContentSizeCategoryAccessibilityM", "AX3": "UICTContentSizeCategoryAccessibilityXL"
    ]

    static func env(_ key: String) -> String? {
        let value = ProcessInfo.processInfo.environment[key]
        return (value?.isEmpty ?? true) ? nil : value
    }

    static var deviceName: String {
        ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "device"
    }

    /// "std" (the full matrix) or "other".
    static var deviceClass: String {
        let name = deviceName
        if let wanted = env("DEEP_STD_DEVICE") { return name == wanted ? "std" : "other" }
        if name.contains("iPad") || name.contains("Max") || name.contains("SE") || name.hasSuffix("e") || name.contains("mini") {
            return "other"
        }
        return "std"
    }

    static func list(_ key: String, _ fallback: String) -> [String] {
        (env(key) ?? fallback).split(separator: " ").map(String.init)
    }
}

final class LayoutSweepTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func emit(_ parts: [String]) {
        let clean = parts.map { $0.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "/") }
        print((["DEEPLAYOUT"] + clean).joined(separator: "|"))
    }

    /// The configurations this device runs: (size, dark, bold).
    private func configurations() -> [(String, Bool, Bool)] {
        let std = Sweep.deviceClass == "std"
        let sizes = std ? Sweep.list("DEEP_SIZES_STD", "Large xLarge xxLarge AX1 AX3")
                        : Sweep.list("DEEP_SIZES_OTHER", "Large xLarge AX1")
        var result = sizes.map { ($0, false, false) }
        for size in Sweep.list("DEEP_DARK", "xLarge") where std || sizes.contains(size) {
            result.append((size, true, false))
        }
        if std {
            for size in Sweep.list("DEEP_BOLD", "xLarge") { result.append((size, false, true)) }
        }
        return result
    }

    // One test per configuration, so each one's findings reach the log as soon as it finishes.
    func test1_xLarge() throws { try sweep("xLarge", dark: false, bold: false) }
    func test2_xLargeDark() throws { try sweep("xLarge", dark: true, bold: false) }
    func test3_Large() throws { try sweep("Large", dark: false, bold: false) }
    func test4_AX1() throws { try sweep("AX1", dark: false, bold: false) }
    func test5_xLargeBold() throws { try sweep("xLarge", dark: false, bold: true) }
    func test6_xxLarge() throws { try sweep("xxLarge", dark: false, bold: false) }
    func test7_AX3() throws { try sweep("AX3", dark: false, bold: false) }

    private func sweep(_ size: String, dark: Bool, bold: Bool) throws {
        let configs = configurations()
        guard configs.contains(where: { $0.0 == size && $0.1 == dark && $0.2 == bold }) else {
            throw XCTSkip("\(size) dark \(dark) bold \(bold) is not checked on \(Sweep.deviceName)")
        }
        let wanted = Sweep.env("DEEP_SCENES").map { Set($0.split(separator: " ").map(String.init)) }
        let scenes = Sweep.scenes.filter { wanted?.contains($0.name) ?? true }
        // Every scene in the owner's configuration (xLarge, standard iPhone); the key scenes in the
        // others. Apple's audit (slow) runs where it matters most; geometry and crash checks everywhere.
        let std = Sweep.deviceClass == "std"
        let fullConfigs = std ? Sweep.list("DEEP_FULL_CONFIGS", "xLarge") : []
        let auditConfigs = Sweep.list("DEEP_AUDIT_CONFIGS", "xLarge xLarge-dark AX3")
        let key = Set(Sweep.list("DEEP_KEY_SCENES", "cameras import import-scan import-result import-failure import-staged import-running import-queue cull-bursts cull-review cull-inspect cull-compare cull-apply settings safe-to-format backup long-import-scan long-import-staged"))
        let label = size + (dark ? "-dark" : "") + (bold ? "-bold" : "")
        let list = fullConfigs.contains(label) || wanted != nil ? scenes : scenes.filter { key.contains($0.name) }
        let audit = auditConfigs.contains(label) && Sweep.env("DEEP_AUDIT") != "0"
        emit(["START", Sweep.deviceName, Sweep.deviceClass, "\(label): \(list.count) scenes, \(audit ? "audit" : "no audit")"])
        for scene in list {
            let started = Date()
            let count = check(scene, size: size, dark: dark, bold: bold, label: label, audit: audit)
            emit(["SCENE", Sweep.deviceName, label, scene.name, String(format: "%.1f", Date().timeIntervalSince(started)), "\(count)"])
        }
        emit(["END", Sweep.deviceName, label])
    }

    // MARK: One scene

    private struct Node {
        let type: XCUIElement.ElementType
        let frame: CGRect
        let label: String
        let identifier: String
        /// Frame of the nearest scroll container (nil: none).
        let scroller: CGRect?
        let horizontalScroller: Bool
        /// Inside a navigation bar, tab bar or toolbar.
        let inBar: Bool
    }

    private func flatten(_ snapshot: XCUIElementSnapshot, scroller: CGRect?, horizontal: Bool, inBar: Bool = false, window: CGRect, into nodes: inout [Node]) {
        var nextScroller = scroller
        var nextHorizontal = horizontal
        let type = snapshot.elementType
        if type == .scrollView || type == .collectionView || type == .table {
            nextScroller = snapshot.frame
            // A carousel: wide and short. Its children may extend past the window's sides.
            nextHorizontal = horizontal || (snapshot.frame.width > snapshot.frame.height * 1.5 && snapshot.frame.height < window.height * 0.45)
        }
        let bar = inBar || type == .navigationBar || type == .tabBar || type == .toolbar
        nodes.append(Node(type: type, frame: snapshot.frame, label: snapshot.label, identifier: snapshot.identifier,
                          scroller: scroller, horizontalScroller: horizontal, inBar: inBar))
        for child in snapshot.children {
            flatten(child, scroller: nextScroller, horizontal: nextHorizontal, inBar: bar, window: window, into: &nodes)
        }
    }

    private func short(_ text: String) -> String {
        text.count > 60 ? String(text.prefix(57)) + "..." : text
    }

    private func describe(_ node: Node) -> String {
        let name = node.label.isEmpty ? node.identifier : node.label
        return "\(node.type.name) \"\(short(name))\" at \(Int(node.frame.minX)),\(Int(node.frame.minY)) \(Int(node.frame.width))x\(Int(node.frame.height))"
    }

    @discardableResult
    private func check(_ scene: SweepScene, size: String, dark: Bool, bold: Bool, label: String, audit: Bool) -> Int {
        var findings = 0
        func finding(_ kind: String, _ detail: String) {
            findings += 1
            emit(["ISSUE", Sweep.deviceName, label, scene.name, kind, detail])
        }
        let app = XCUIApplication()
        app.launchArguments = ["-SampleScreen", scene.launch ?? scene.name,
                               "-UIPreferredContentSizeCategoryName", Sweep.categories[size] ?? "UICTContentSizeCategoryL",
                               "-SampleTextSize", size] + scene.extra
        if dark { app.launchArguments += ["-SampleAppearance", "dark"] }
        if bold { app.launchArguments += ["-SampleBoldText", "YES"] }
        app.launch()
        let window = app.windows.firstMatch
        guard window.waitForExistence(timeout: 30) else {
            finding("no-window", "app state \(app.state.rawValue)")
            app.terminate()
            return findings
        }
        let content = app.descendants(matching: .any).matching(NSPredicate(format: "elementType == %d OR elementType == %d",
                                                                             XCUIElement.ElementType.staticText.rawValue,
                                                                             XCUIElement.ElementType.button.rawValue)).firstMatch
        if !content.waitForExistence(timeout: 30) {
            finding(app.state == .runningForeground ? "no-content" : "crash", "nothing shown within 30 s (state \(app.state.rawValue))")
        }
        Thread.sleep(forTimeInterval: scene.settle)
        if let tap = scene.tap {
            let button = app.buttons[tap].firstMatch
            if button.waitForExistence(timeout: 10) && button.isHittable {
                button.tap()
                Thread.sleep(forTimeInterval: 3)
            } else {
                finding("action-missing", "button \"\(tap)\" not found or not hittable")
            }
        }
        if scene.viewer {
            // The photo must load: wait for spinners to go.
            let spinner = app.activityIndicators.firstMatch
            let deadline = Date().addingTimeInterval(20)
            while spinner.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        }
        guard app.state == .runningForeground else {
            finding("crash", "app not running after launch (state \(app.state.rawValue))")
            return findings
        }

        // Geometry from one snapshot of the whole tree.
        var nodes: [Node] = []
        var windowFrame = window.frame
        do {
            let snapshot = try app.snapshot()
            if let first = snapshot.children.first(where: { $0.elementType == .window }) { windowFrame = first.frame }
            flatten(snapshot, scroller: nil, horizontal: false, window: windowFrame, into: &nodes)
        } catch {
            finding("snapshot-failed", error.localizedDescription)
        }
        let checked: Set<XCUIElement.ElementType> = [.staticText, .button, .image, .textField, .switch, .link, .slider,
                                                      .segmentedControl, .stepper, .toggle, .secureTextField, .textView]
        var offscreen: [String] = []
        var buttons: [Node] = []
        for node in nodes where checked.contains(node.type) && node.frame.width > 0 && node.frame.height > 0 {
            let visibleArea = node.scroller.map { $0.intersection(windowFrame) } ?? windowFrame
            guard node.frame.intersects(visibleArea) else { continue }
            if !node.horizontalScroller &&
                (node.frame.minX < windowFrame.minX - 1 || node.frame.maxX > windowFrame.maxX + 1) {
                offscreen.append(describe(node))
            }
            // Tab bar items share the glass bar's frame on iOS 26; only content buttons are compared.
            if node.type == .button && !node.inBar && node.frame.width < windowFrame.width * 0.98 { buttons.append(node) }
        }
        // Content must not sit under the navigation bar, and fixed content (not in a scroll view, such
        // as a bottom action bar) not under the tab bar.
        let navBars = nodes.filter { $0.type == .navigationBar && $0.frame.height > 0 }.map(\.frame)
        let tabBars = nodes.filter { $0.type == .tabBar && $0.frame.height > 0 }.map(\.frame)
        var underBars = 0
        for node in nodes where !node.inBar && checked.contains(node.type) && node.frame.width > 0 && node.frame.height > 0 {
            guard node.frame.intersects(windowFrame) else { continue }
            if let bar = navBars.first(where: { $0.intersection(node.frame).height > 4 && $0.intersection(node.frame).width > 4 }) {
                underBars += 1
                if underBars <= 4 { finding("under-nav-bar", describe(node) + " under the navigation bar ending at y \(Int(bar.maxY))") }
            }
            if node.scroller == nil, let bar = tabBars.first(where: { $0.intersection(node.frame).height > 4 && $0.intersection(node.frame).width > 4 }) {
                underBars += 1
                if underBars <= 4 { finding("under-tab-bar", describe(node) + " under the tab bar starting at y \(Int(bar.minY))") }
            }
        }
        for item in offscreen.prefix(6) { finding("offscreen-x", item + " window width \(Int(windowFrame.width))") }
        if offscreen.count > 6 { finding("offscreen-x", "\(offscreen.count - 6) more") }
        var overlaps = 0
        for i in 0..<buttons.count {
            for j in (i + 1)..<buttons.count {
                // Compare what is visible: each frame clipped to its scroll container.
                let a = buttons[i].scroller.map { buttons[i].frame.intersection($0) } ?? buttons[i].frame
                let b = buttons[j].scroller.map { buttons[j].frame.intersection($0) } ?? buttons[j].frame
                let overlap = a.intersection(b)
                guard !overlap.isNull, overlap.width > 2, overlap.height > 2 else { continue }
                if a.contains(b) || b.contains(a) { continue }
                overlaps += 1
                if overlaps <= 4 { finding("overlap", describe(buttons[i]) + " overlaps " + describe(buttons[j])) }
            }
        }
        if scene.viewer {
            let photo = nodes.filter { ($0.label.hasPrefix("IMG_") || $0.label.contains(", IMG_")) && $0.frame.height > 0 }
                .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            if let photo {
                let share = photo.frame.intersection(windowFrame).height / windowFrame.height
                emit(["VIEWER", Sweep.deviceName, label, scene.name, String(format: "%.2f", share)])
                let minimum = size.hasPrefix("AX") ? 0.25 : 0.35
                if share < minimum { finding("viewer-small", String(format: "photo is %.0f%% of the height (minimum %.0f%%): ", share * 100, minimum * 100) + describe(photo)) }
            } else {
                finding("viewer-missing", "no photo element (label starting IMG_) found")
            }
            if app.activityIndicators.firstMatch.exists { finding("photo-not-loaded", "a spinner is still shown after 20 s") }
            if app.staticTexts["Can't show this photo"].exists { finding("photo-not-loaded", "\"Can't show this photo\" shown") }
        }

        // Apple's accessibility audit.
        if audit {
            // No .dynamicType: the text size is fixed per launch with -UIPreferredContentSizeCategoryName,
            // so the audit's own size change cannot take effect and it flags every label (the sweep
            // covers Dynamic Type by launching at each size instead).
            let types: XCUIAccessibilityAuditType = [.textClipped, .elementDetection, .hitRegion, .contrast,
                                                     .sufficientElementDescription]
            var auditCount = 0
            do {
                try app.performAccessibilityAudit(for: types) { issue in
                    auditCount += 1
                    var where_ = ""
                    if let element = issue.element {
                        let name = element.label.isEmpty ? element.identifier : element.label
                        where_ = " on \(element.elementType.name) \"\(self.short(name))\""
                    }
                    finding("audit-\(issue.auditType.name)", issue.compactDescription + where_)
                    return true
                }
            } catch {
                finding("audit-error", error.localizedDescription)
            }
        }
        if findings > 0 {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(Sweep.deviceName)-\(label)-\(scene.name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        app.terminate()
        return findings
    }
}

extension XCUIAccessibilityAuditType {
    var name: String {
        switch self {
        case .contrast: return "contrast"
        case .elementDetection: return "elementDetection"
        case .hitRegion: return "hitRegion"
        case .sufficientElementDescription: return "elementDescription"
        case .dynamicType: return "dynamicType"
        case .textClipped: return "textClipped"
        case .trait: return "trait"
        default: return "other"
        }
    }
}

extension XCUIElement.ElementType {
    var name: String {
        switch self {
        case .button: return "button"
        case .staticText: return "text"
        case .image: return "image"
        case .cell: return "cell"
        case .switch: return "switch"
        case .textField: return "textField"
        case .link: return "link"
        case .other: return "other"
        case .toggle: return "toggle"
        case .slider: return "slider"
        case .segmentedControl: return "segmented"
        default: return "type\(rawValue)"
        }
    }
}
