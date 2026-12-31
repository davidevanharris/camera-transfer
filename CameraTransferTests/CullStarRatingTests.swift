import XCTest
@testable import CameraTransfer

/// Star ratings in Cull: taps, number keys (Keep Best moved off them), undo, where a rating is kept (Photos with iOS 27
/// and full access, else this app), relaunch, import and sidecars. Photos access is a fake; all data is synthetic.
@MainActor
final class CullStarRatingTests: XCTestCase {
    private var folder: URL!
    private var started: [CullSessionModel] = []
    private let base = 1_700_000_000.0

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("star-rating-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for model in started { model.close() }
        started = []
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // MARK: Helpers

    final class FakeLibrary: CullRatingLibrary, @unchecked Sendable {
        let supportsRatings: Bool
        let hasFullAccess: Bool
        var existing: [String: Int] = [:]
        var fails = false
        private let lock = NSLock()
        private var _writes: [(stars: Int, identifiers: [String])] = []
        var writes: [(stars: Int, identifiers: [String])] { lock.withLock { _writes } }

        init(supports: Bool = true, fullAccess: Bool = true) {
            supportsRatings = supports
            hasFullAccess = fullAccess
        }

        func stars(of identifiers: [String]) -> [String: Int] { existing.filter { identifiers.contains($0.key) } }

        func setStars(_ stars: Int, identifiers: [String]) async throws {
            if fails { throw CullFavoriteError.noAccess }
            lock.withLock { _writes.append((stars, identifiers)) }
        }
    }

    /// A Photos source (synthetic assets, no PhotoKit).
    final class PhotosLikeSource: CullSource, @unchecked Sendable {
        let kind: CullSourceKind = .photos
        let title = "Synthetic Photos"
        let items: [CullItem]
        init(items: [CullItem]) { self.items = items }
        func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] { items }
        func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
            CullLoadedImage(image: CullTestSupport.cgImage())
        }
        var canDelete: Bool { false }
        func delete(_ items: [CullItem]) async -> CullDeleteOutcome { CullDeleteOutcome() }
        func close() {}
    }

    private func makeModel(library: FakeLibrary) -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "star-rating-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: FakeAnalyzer(),
                                     cache: CullAnalysisCache(directory: folder),
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        model.forceShowSingles = true
        model.ratingLibrary = library
        model.ratingStore = CullRatingStore(directory: folder)
        started.append(model)
        return model
    }

    private func cardShots(_ count: Int) -> [CullItem] {
        (0..<count).map { index in
            let date = Date(timeIntervalSince1970: base + Double(index) * 0.1)
            return CullItem(id: .file(filename: "SYN_\(index).JPG", captureDate: date, size: 100), name: "SYN_\(index)",
                            captureDate: date, cameraKey: "Cam", cameraName: "Cam")
        }
    }

    private func photosShots(_ count: Int) -> [CullItem] {
        (0..<count).map { index in
            CullItem(id: .photosAsset("syn-asset-\(index)"), name: "SYN_\(index)", assetIdentifier: "syn-asset-\(index)",
                     captureDate: Date(timeIntervalSince1970: base + Double(index) * 0.1), cameraKey: "Photos")
        }
    }

    private func start(_ model: CullSessionModel, _ source: CullSource) async {
        model.start(source)
        await model.untilWorkEnds()
    }

    // MARK: Taps and keys

    func testTapRatesAndTheSameStarAgainClears() {
        XCTAssertEqual(CullStarRating.afterTap(current: 0, tapped: 3), 3)
        XCTAssertEqual(CullStarRating.afterTap(current: 3, tapped: 5), 5)
        XCTAssertEqual(CullStarRating.afterTap(current: 5, tapped: 2), 2)
        XCTAssertEqual(CullStarRating.afterTap(current: 3, tapped: 3), 0, "tapping the rating again clears it")
        XCTAssertEqual(CullStarRating.afterTap(current: 0, tapped: 9), 5)
        XCTAssertEqual(CullStarRating.spoken(0), "No rating")
        XCTAssertEqual(CullStarRating.spoken(1), "1 star")
        XCTAssertEqual(CullStarRating.spoken(4), "4 stars")
    }

    func testNumberKeysRateAndZeroClears() {
        let expected: [Character: CullKeyAction] = ["0": .rate0, "1": .rate1, "2": .rate2, "3": .rate3, "4": .rate4, "5": .rate5]
        for (character, action) in expected {
            XCTAssertEqual(CullKeyMap.action(for: .character(character)), action, "\(character)")
            XCTAssertEqual(CullStarRating.stars(for: action), Int(String(character)))
        }
        XCTAssertNil(CullKeyMap.action(for: .character("6")))
        XCTAssertNil(CullKeyMap.action(for: .character("3"), modifiers: .command), "⌘3 stays the Go menu's")
    }

    func testKeepBestMovedOffTheNumberKeys() {
        XCTAssertEqual(CullKeyMap.action(for: .character("1"), modifiers: .shift), .keepChoice1)
        XCTAssertEqual(CullKeyMap.action(for: .character("2"), modifiers: .shift), .keepChoice2)
        XCTAssertEqual(CullKeyMap.action(for: .character("!")), .keepChoice1, "Shift-1 as a US keyboard reports it")
        XCTAssertEqual(CullKeyMap.action(for: .character("@")), .keepChoice2)
        for context in [ShortcutContext.burstReview, .quickReview] {
            for entry in KeyShortcuts.entries(in: context) where entry.action.hasPrefix("keepChoice") {
                XCTAssertEqual(entry.modifiers, .shift, entry.id)
            }
            // Each number key does exactly one thing on the screen.
            for digit in "012345" {
                let actions = Set(KeyShortcuts.entries(in: context).filter { $0.key == .character(digit) && $0.modifiers.isEmpty }.map(\.action))
                XCTAssertEqual(actions, ["rate\(digit)"], "\(digit) on \(context)")
            }
        }
        XCTAssertEqual(CullKeepBestRule.keyHint(position: 0), "⇧1")
        XCTAssertEqual(CullKeepBestRule.keyHint(position: 1), "⇧2")
        XCTAssertEqual(CullKeepBestRule.keyHint(position: 2), "⇧3")
        XCTAssertNil(CullKeepBestRule.keyHint(position: 3))
        XCTAssertEqual(CullKeyMap.action(for: .character("3"), modifiers: .shift), .keepChoice3)
        // The Best Photos viewer rates with the same keys; Full Screen keeps 1 and 2 for Compare.
        XCTAssertEqual(KeyShortcuts.entries(in: .bestViewer).filter { $0.action.hasPrefix("rate") }.count, 6)
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("1")), .compare(.keepAOnly))
        XCTAssertNil(CullFullScreenCommand.command(for: .character("3")))
    }

    func testNoTwoActionsShareAKeyAnywhereInTheTable() {
        // The whole catalogue, screen by screen (with the keys that work everywhere).
        for context in ShortcutContext.allCases where context != .global {
            let active: Set<ShortcutContext> = context == .crop ? [.crop, .photoEditor, .global] : [context, .global]
            let entries = KeyShortcuts.all.filter { !Set($0.contexts).isDisjoint(with: active) }
            for (index, a) in entries.enumerated() {
                for b in entries[(index + 1)...] where a.sameKey(as: b) && a.action != b.action {
                    let aGlobal = a.contexts.contains(.global), bGlobal = b.contexts.contains(.global)
                    if aGlobal != bGlobal, (aGlobal ? b : a).overridesGlobal { continue }
                    XCTFail("\(a.keyLabel) is both \(a.action) and \(b.action) on \(context)")
                }
            }
        }
    }

    // MARK: Where a rating is kept

    func testRoute() {
        XCTAssertEqual(CullRatingRoute.of(inPhotos: true, supported: true, fullAccess: true), .photos)
        XCTAssertEqual(CullRatingRoute.of(inPhotos: true, supported: true, fullAccess: false), .app(.noFullAccess))
        XCTAssertEqual(CullRatingRoute.of(inPhotos: true, supported: false, fullAccess: true), .app(.olderIOS))
        XCTAssertEqual(CullRatingRoute.of(inPhotos: false, supported: true, fullAccess: true), .app(nil))
        XCTAssertEqual(CullRatingRoute.of(inPhotos: false, supported: false, fullAccess: true), .app(.olderIOS))
    }

    func testCardShotRatingIsKeptInTheAppUndoneAndShownAfterRelaunch() async {
        let library = FakeLibrary()
        let model = makeModel(library: library)
        let shots = cardShots(3)
        await start(model, FakeCullSource(items: shots))
        let id = shots[1].id
        XCTAssertEqual(model.setRating(4, for: id), "Rated 4 stars")
        XCTAssertEqual(model.rating(id), 4)
        XCTAssertNil(model.setRating(4, for: id), "the same rating changes nothing")
        model.tapStar(2, for: id)
        XCTAssertEqual(model.rating(id), 2)
        model.undo()
        XCTAssertEqual(model.rating(id), 4, "Undo restores the previous rating")
        model.redo()
        XCTAssertEqual(model.rating(id), 2)
        model.tapStar(2, for: id)
        XCTAssertEqual(model.rating(id), 0, "the same star again clears")
        model.undo()
        XCTAssertTrue(library.writes.isEmpty, "a card shot is not in Photos")

        // Relaunch: a new session over the same store shows it again.
        let again = makeModel(library: library)
        await start(again, FakeCullSource(items: shots))
        XCTAssertEqual(again.rating(id), 2)
        XCTAssertEqual(again.rating(shots[0].id), 0)
    }

    func testPhotosRatingIsWrittenToPhotosAndUndoWritesThePreviousOne() async {
        let library = FakeLibrary()
        library.existing = ["syn-asset-0": 3]
        let model = makeModel(library: library)
        let shots = photosShots(2)
        await start(model, PhotosLikeSource(items: shots))
        XCTAssertEqual(model.rating(shots[0].id), 3, "a rating already in Photos is shown")
        model.setRating(5, for: shots[0].id)
        await model.ratingWritesFinished()
        XCTAssertEqual(library.writes.last?.stars, 5)
        XCTAssertEqual(library.writes.last?.identifiers, ["syn-asset-0"])
        model.undo()
        await model.ratingWritesFinished()
        XCTAssertEqual(library.writes.last?.stars, 3, "Undo puts Photos' rating back")
        XCTAssertEqual(library.writes.count, 2, "only the photo rated is ever written")
        XCTAssertNil(model.reviewNotice)
    }

    func testNoWriteWithoutFullAccess() async {
        let library = FakeLibrary(supports: true, fullAccess: false)
        let model = makeModel(library: library)
        let shots = photosShots(2)
        await start(model, PhotosLikeSource(items: shots))
        model.setRating(4, for: shots[1].id)
        await model.ratingWritesFinished()
        XCTAssertTrue(library.writes.isEmpty)
        XCTAssertEqual(model.rating(shots[1].id), 4)
        XCTAssertEqual(model.reviewNotice, CullRatingWording.appOnly(.noFullAccess))
        model.reviewNotice = nil
        model.setRating(2, for: shots[0].id)
        XCTAssertNil(model.reviewNotice, "said once")
        let again = makeModel(library: library)
        await start(again, PhotosLikeSource(items: shots))
        XCTAssertEqual(again.rating(shots[1].id), 4, "kept in the app")
    }

    func testBeforeiOS27RatingsStayInTheApp() async {
        let library = FakeLibrary(supports: false, fullAccess: true)
        let model = makeModel(library: library)
        let shots = photosShots(1)
        await start(model, PhotosLikeSource(items: shots))
        model.setRating(3, for: shots[0].id)
        await model.ratingWritesFinished()
        XCTAssertTrue(library.writes.isEmpty)
        XCTAssertEqual(model.reviewNotice, CullRatingWording.appOnly(.olderIOS))
        XCTAssertTrue(CullRatingWording.sheetFooter(supported: false).contains("kept in this app only"))
    }

    func testRefusedWriteIsKeptInTheApp() async {
        let library = FakeLibrary()
        library.fails = true
        let model = makeModel(library: library)
        let shots = photosShots(1)
        await start(model, PhotosLikeSource(items: shots))
        model.setRating(1, for: shots[0].id)
        await model.ratingWritesFinished()
        XCTAssertEqual(model.reviewNotice, CullRatingWording.appOnly(.refused))
        XCTAssertEqual(CullRatingStore(directory: folder).values(for: [shots[0].id])[shots[0].id], 1)
    }

    // MARK: Carry over

    func testImportedCardShotsGetTheirStarsInPhotos() async {
        let library = FakeLibrary()
        let model = makeModel(library: library)
        let shots = cardShots(3)
        await start(model, FakeCullSource(items: shots))
        model.setRating(5, for: shots[0].id)
        model.setRating(2, for: shots[2].id)
        let note = await model.rateImportedShots([shots[0].id: "syn-new-0", shots[1].id: "syn-new-1", shots[2].id: "syn-new-2"])
        XCTAssertEqual(note, "2 photos you rated have their stars in Photos.")
        XCTAssertEqual(Set(library.writes.map { "\($0.stars):\($0.identifiers.joined())" }), ["5:syn-new-0", "2:syn-new-2"])

        // Without full access: kept in the app for the new Photos items.
        let limited = makeModel(library: FakeLibrary(supports: true, fullAccess: false))
        await start(limited, FakeCullSource(items: shots))
        let limitedNote = await limited.rateImportedShots([shots[0].id: "syn-new-0"])
        XCTAssertNil(limitedNote)
        XCTAssertEqual(CullRatingStore(directory: folder).values(for: [.photosAsset("syn-new-0")])[.photosAsset("syn-new-0")], 5)
    }

    func testYourStarsWinInSidecars() {
        let date = Date(timeIntervalSince1970: base)
        let shots = (0..<2).map { index -> CullItem in
            let name = "SYN_S\(index).JPG"
            let file = CullFileRef(url: URL(fileURLWithPath: "/tmp/synthetic/" + name), relativePath: name, role: .jpeg,
                                   size: 10, modified: date, id: .file(filename: name, captureDate: date, size: 10))
            return CullItem(id: file.id, name: "SYN_S\(index)", files: [file], captureDate: date)
        }
        let records = CullSidecarPlanner.records(items: shots, bursts: [shots.map(\.id)], scores: [shots[0].id: 2, shots[1].id: 1],
                                                 decisions: [shots[0].id: .keep, shots[1].id: .keep],
                                                 ratings: [shots[0].id: 2])
        XCTAssertEqual(records.map(\.rating), [2, 4], "your 2 stars replace the automatic 5; the other keeper gets 4")
    }

    func testRatingUndoLabel() {
        XCTAssertEqual(CullEdit.ratings(before: [:], after: [:]).label, "Rating")
        XCTAssertEqual(CullStarRating.doneMessage(0), "Rating cleared")
        XCTAssertEqual(CullStarRating.doneMessage(1), "Rated 1 star")
    }
}
