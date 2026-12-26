import XCTest
import UIKit
@testable import CameraTransfer

/// Home: its tab, its Go To rows and their "i" points, the dashboard's cards and the version line.
@MainActor
final class HomeWordingTests: XCTestCase {
    // MARK: Tab

    func testHomeIsTheFirstTabAndOpensFirst() {
        XCTAssertEqual(AppTab.allCases.first, .home)
        XCTAssertEqual(AppTab.home.title, "Home")
        XCTAssertEqual(AppTab.home.symbol, "house")
        XCTAssertNotNil(UIImage(systemName: AppTab.home.symbol))
        XCTAssertEqual(AppTab.restored(from: nil), .home)
        XCTAssertEqual(AppTab.restored(from: "home"), .home)
        // A tab chosen before stays chosen.
        XCTAssertEqual(AppTab.restored(from: "cull"), .cull)
        XCTAssertEqual(AppTab.restored(from: "importer"), .importer)
    }

    func testHomeShortcutKeepsTheOtherTabsKeys() {
        XCTAssertEqual(ShellShortcut.homeTab.keys, "⌘0")
        XCTAssertEqual(ShellShortcut.homeTab.title, "Go to Home")
        XCTAssertEqual(ShellShortcut.importTab.keys, "⌘1")
        XCTAssertEqual(ShellShortcut.learnTab.keys, "⌘4")
        XCTAssertEqual(KeyShortcuts.entry(for: .character("0"), modifiers: .command, in: .global)?.action, "tabHome")
        XCTAssertEqual(Set(ShellShortcut.allCases.map(\.keys)).count, ShellShortcut.allCases.count)
    }

    // MARK: Go To

    func testEveryDestinationHasATitleALineAndThreeToFivePoints() {
        for destination in HomeDestination.allCases {
            let title = HomeWording.title(destination)
            XCTAssertFalse(title.trimmingCharacters(in: .whitespaces).isEmpty, destination.rawValue)
            XCTAssertFalse(HomeWording.line(destination).trimmingCharacters(in: .whitespaces).isEmpty, destination.rawValue)
            let points = HomeWording.bullets(destination)
            XCTAssertTrue((3...5).contains(points.count), "\(destination.rawValue): \(points.count) points")
            for point in points {
                XCTAssertFalse(point.trimmingCharacters(in: .whitespaces).isEmpty, destination.rawValue)
                XCTAssertTrue(point.hasSuffix("."), "\(destination.rawValue): \(point)")
            }
            XCTAssertEqual(Set(points).count, points.count, "\(destination.rawValue): no point twice")
            XCTAssertEqual(HomeWording.infoAccessibility(destination), "About \(title)")
            XCTAssertTrue(HomeWording.rowAccessibility(destination).hasPrefix(title))
            XCTAssertNotNil(UIImage(systemName: HomeGoToRow.symbol(destination)), destination.rawValue)
        }
    }

    func testNoDuplicatesAcrossDestinations() {
        let all = HomeDestination.allCases
        XCTAssertEqual(Set(all.map(HomeWording.title)).count, all.count, "titles")
        XCTAssertEqual(Set(all.map(HomeWording.line)).count, all.count, "lines")
        let points = all.flatMap(HomeWording.bullets)
        XCTAssertEqual(Set(points).count, points.count, "points")
        XCTAssertEqual(Set(all.map(HomeGoToRow.symbol)).count, all.count, "symbols")
    }

    func testTabsKeepTheirOwnNames() {
        XCTAssertEqual(HomeWording.title(.importer), AppTab.importer.title)
        XCTAssertEqual(HomeWording.title(.cull), AppTab.cull.title)
        XCTAssertEqual(HomeWording.title(.onDevice), AppTab.onDevice.title)
        XCTAssertEqual(HomeWording.title(.learn), AppTab.learn.title)
        XCTAssertEqual(HomeWording.title(.trips), TripWording.title)
    }

    func testWordingIsPlain() {
        var texts = [HomeWording.title, HomeWording.nothingRunning, HomeWording.readyDetail, HomeWording.importsHeader,
                     HomeWording.runningHeader, HomeWording.readyHeader, HomeWording.cullHeader, HomeWording.keptHeader,
                     HomeWording.goToHeader, HomeWording.kept(3)]
        for destination in HomeDestination.allCases {
            texts += [HomeWording.title(destination), HomeWording.line(destination)] + HomeWording.bullets(destination)
        }
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), "no em dash: \(text)")
            XCTAssertFalse(text.lowercased().contains("http"), text)
            XCTAssertFalse(text.contains("!"), text)
        }
    }

    // MARK: Version line

    func testVersionLine() {
        XCTAssertEqual(HomeWording.versionLine(short: "1.0", build: "123"), "Version 1.0 (123)")
        XCTAssertEqual(HomeWording.versionLine(short: " 2.4.1 ", build: "\n77"), "Version 2.4.1 (77)")
        XCTAssertEqual(HomeWording.versionLine(short: "1.0", build: nil), "Version 1.0")
        XCTAssertEqual(HomeWording.versionLine(short: "1.0", build: "  "), "Version 1.0")
        XCTAssertEqual(HomeWording.versionLine(short: nil, build: "123"), "Build 123")
        XCTAssertEqual(HomeWording.versionLine(short: "", build: "123"), "Build 123")
        XCTAssertNil(HomeWording.versionLine(short: nil, build: nil))
        XCTAssertNil(HomeWording.versionLine(short: " ", build: ""))
    }

    // MARK: Dashboard

    func testNothingGoingOnShowsTheCalmLineOnly() {
        let cards = HomeDashboardRule.cards(HomeDashboardState())
        XCTAssertEqual(cards, [])
        XCTAssertTrue(HomeDashboardRule.showsNothingRunning(cards))
        XCTAssertEqual(HomeWording.nothingRunning, "Nothing running. Connect a card or camera to import.")
    }

    func testFilesKeptInTheAppDoNotHideTheCalmLine() {
        let cards = HomeDashboardRule.cards(HomeDashboardState(keptInApp: 40))
        XCTAssertEqual(cards, [.keptInApp])
        XCTAssertTrue(HomeDashboardRule.showsNothingRunning(cards))
    }

    func testEveryCardInOrder() {
        let state = HomeDashboardState(imports: 2, activityKinds: [.cardImport, .cullAnalysis, .libraryAnalysis],
                                       readyToImport: ["SAMPLE_CARD"],
                                       needs: TodayNeeds(burstsToReview: 4, cullsToReview: 1),
                                       libraryAnalysis: TodayLibraryAnalysis(analysed: 10, total: 100, running: true, newResults: false),
                                       keptInApp: 12)
        let cards = HomeDashboardRule.cards(state)
        XCTAssertEqual(cards, HomeCard.allCases)
        XCTAssertFalse(HomeDashboardRule.showsNothingRunning(cards))
        // The card import is in Imports, Library Analysis in its own card: Running Now shows the rest once.
        XCTAssertEqual(HomeDashboardRule.runningKinds(state), [.cullAnalysis])
    }

    func testEachCardAloneHidesTheCalmLine() {
        let states: [(HomeDashboardState, HomeCard)] = [
            (HomeDashboardState(imports: 1), .imports),
            (HomeDashboardState(activityKinds: [.wifiDownload]), .running),
            (HomeDashboardState(readyToImport: ["SAMPLE_CARD"]), .ready),
            (HomeDashboardState(needs: TodayNeeds(readyToFinish: 1)), .cull),
            (HomeDashboardState(libraryAnalysis: TodayLibraryAnalysis(analysed: 5, total: 5, running: false, newResults: true)),
             .libraryAnalysis)
        ]
        for (state, card) in states {
            let cards = HomeDashboardRule.cards(state)
            XCTAssertEqual(cards, [card], card.rawValue)
            XCTAssertFalse(HomeDashboardRule.showsNothingRunning(cards), card.rawValue)
        }
    }

    func testRunningNowLeavesOutWorkWithItsOwnCard() {
        // Only a card import: the Imports card has it, so there is no Running Now card.
        XCTAssertEqual(HomeDashboardRule.cards(HomeDashboardState(imports: 1, activityKinds: [.cardImport])), [.imports])
        // Library Analysis on the activity list without its own card (no record yet): Running Now shows it.
        XCTAssertEqual(HomeDashboardRule.runningKinds(HomeDashboardState(activityKinds: [.libraryAnalysis])), [.libraryAnalysis])
        // The camera receiver with its camera under Ready to Import is shown once, there.
        XCTAssertEqual(HomeDashboardRule.cards(HomeDashboardState(activityKinds: [.sonyReceiver], readyToImport: ["Camera"],
                                                                  receiverCameraReady: true)), [.ready])
        XCTAssertEqual(HomeDashboardRule.runningKinds(HomeDashboardState(activityKinds: [.sonyReceiver])), [.sonyReceiver])
        // Culls with nothing to review make no Cull card.
        XCTAssertEqual(HomeDashboardRule.cards(HomeDashboardState(needs: TodayNeeds())), [])
    }

    func testKeptWording() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(HomeWording.kept(1, locale: locale), "1 file kept in this app")
        XCTAssertEqual(HomeWording.kept(1240, locale: locale), "1,240 files kept in this app")
        XCTAssertEqual(HomeWording.notInPhotos(240, locale: locale), "240 not in Photos yet")
        XCTAssertNil(HomeWording.notInPhotos(0, locale: locale))
    }

    func testSampleScreensExist() {
        XCTAssertEqual(SampleScreen(rawValue: "home"), .home)
        XCTAssertEqual(SampleScreen(rawValue: "home-empty"), .homeEmpty)
        XCTAssertEqual(SampleScreen(rawValue: "home-info"), .homeInfo)
    }
}
