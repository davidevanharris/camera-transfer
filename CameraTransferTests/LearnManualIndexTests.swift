import XCTest
import PDFKit
import UIKit
@testable import CameraTransfer

// Camera manuals: detection, duplicates, locked and damaged files, the text index and its search, the
// page look-up other parts of Learn call, bookmarks with names, and deletion. Every PDF here is made up
// by the test (no real manual is used or kept).

/// A made-up manual. Each page is a list of lines drawn one under the other, so PDFKit reads line breaks
/// where they are drawn (a word cut with a hyphen at a line end stays cut, as in real manuals).
func makeManualPDF(title: String? = nil, pages: [[String]], outline: [(String, Int)] = [],
                   password: String? = nil, to url: URL) throws {
    let bounds = CGRect(x: 0, y: 0, width: 420, height: 595)
    let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
        let font: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11)]
        for lines in pages {
            context.beginPage()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 30, y: 30 + CGFloat(index) * 15), withAttributes: font)
            }
        }
    }
    guard let document = PDFDocument(data: data) else { throw NSError(domain: "test", code: 1) }
    if let title { document.documentAttributes = [PDFDocumentAttribute.titleAttribute: title] }
    if !outline.isEmpty {
        let root = PDFOutline()
        for (label, page) in outline {
            guard let target = document.page(at: page) else { continue }
            let item = PDFOutline()
            item.label = label
            item.destination = PDFDestination(page: target, at: CGPoint(x: 0, y: bounds.height))
            root.insertChild(item, at: root.numberOfChildren)
        }
        document.outlineRoot = root
    }
    if let password {
        let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: password, .ownerPasswordOption: password + "-owner"]
        guard document.write(to: url, withOptions: options) else { throw NSError(domain: "test", code: 2) }
    } else {
        // As the app's own sample manual is written, which keeps the outline.
        guard let written = document.dataRepresentation() else { throw NSError(domain: "test", code: 2) }
        try written.write(to: url)
    }
}

final class LearnManualTextTests: XCTestCase {
    func testCleanJoinsWordsBrokenAtLineEnds() {
        XCTAssertEqual(LearnManualText.clean("Use Pro Cap-\nture to catch take-off."), "Use Pro Capture to catch take-off.")
        XCTAssertEqual(LearnManualText.clean("Connect over Wi-\nFi first"), "Connect over Wi-Fi first", "a hyphen before a capital stays")
        XCTAssertEqual(LearnManualText.clean("focus\u{00AD}\nbracketing"), "focusbracketing", "a soft hyphen only marks the break")
        XCTAssertEqual(LearnManualText.clean("ﬁle   size\n\n\tand\u{00A0}more"), "file size and more", "ligatures and white space")
        XCTAssertEqual(LearnManualText.clean("ISO 200-\n400"), "ISO 200- 400", "a hyphen after a digit is not a broken word")
    }

    func testKeyIgnoresCaseAccentsAndPunctuation() {
        XCTAssertEqual(LearnManualText.queryKey("Pro-Capture"), "pro capture")
        XCTAssertEqual(LearnManualText.queryKey("  PRO   capture! "), "pro capture")
        XCTAssertEqual(LearnManualText.queryKey("Réglage ÉCLAIRAGE"), "reglage eclairage")
        XCTAssertEqual(LearnManualText.queryKey("ＯＭ－３"), "om 3", "full-width forms")
        XCTAssertEqual(LearnManualText.queryKey("…"), "")
    }

    func testKeyMapPointsBackToTheText() {
        let text = "Le réglage Pro-Capture"
        let folded = LearnManualText.keyWithMap(text)
        let needle = Array(LearnManualText.queryKey("pro capture").unicodeScalars)
        let start = try! XCTUnwrap(LearnManualText.occurrences(of: needle, in: folded.key).first)
        let lower = folded.map[start]
        let upper = folded.map[start + needle.count - 1] + 1
        XCTAssertEqual(String(Array(text)[lower..<upper]), "Pro-Capture")
    }

    func testSnippetMarksTheMatchAndCutsAtWords() {
        let display = Array(String(repeating: "word ", count: 30) + "Pro Capture takes frames" + String(repeating: " more", count: 40))
        let start = 150
        let snippet = LearnManualSnippet.make(display: display, match: start..<(start + 11))
        XCTAssertTrue(snippet.text.hasPrefix("\u{2026}"))
        XCTAssertTrue(snippet.text.hasSuffix("\u{2026}"))
        let marked = try! XCTUnwrap(snippet.highlights.first)
        XCTAssertEqual(String(Array(snippet.text)[marked]), "Pro Capture")
        XCTAssertFalse(snippet.text.contains("\u{2026}ord"), "no cut words")
    }

    func testListPagesAreRecognised() {
        let contents = (1...30).map { "Feature \($0) ........ \($0 * 4)" }.joined(separator: " ")
        XCTAssertTrue(LearnManualText.looksLikeList(contents))
        XCTAssertFalse(LearnManualText.looksLikeList(String(repeating: "Pro Capture records frames before you press the button fully. ", count: 6)))
    }
}

final class LearnManualIndexTests: XCTestCase {
    private var directory: URL!
    private var library: LearnManualLibrary!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnManualIndex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        library = LearnManualLibrary(directory: directory.appendingPathComponent("Manuals"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let om3 = LearnManualShelf.camera(for: LearnManualShelf.entries[0])

    /// A 12-page made-up OM-3 manual: contents page, a page that mentions Pro Capture in passing, the page
    /// that explains it, a page where it is cut across two lines, and filler.
    private func makeOM3Manual(name: String = "om3.pdf", outline: Bool = false) throws -> URL {
        var pages: [[String]] = [
            ["OM-3", "Instruction Manual", "Made-up text for tests"],
            ["Contents"] + (1...30).map { "Feature number \($0) .......... \($0 * 3)" } + ["Pro Capture .......... 7"],
            ["Getting started", "Charge the battery before first use."],
            ["Drive modes", "Sequential shooting. See also Pro Capture later."],
        ]
        pages += (0..<3).map { ["Filler \($0)", "Nothing about it here."] }
        pages += [["Pro Capture shooting", "Pro Capture records frames before you fully press the button.",
                   "Pro Capture is useful for birds taking off."]]
        pages += [["Bird tips", "Use Pro Cap-", "ture for take-off and keep the Réglage ÉCLAIRAGE note."]]
        pages += (0..<3).map { ["More filler \($0)", "Plain words."] }
        let url = directory.appendingPathComponent(name)
        try makeManualPDF(title: "OM-3 Instruction Manual", pages: pages,
                          outline: outline ? [("Getting started", 2), ("Pro Capture", 7)] : [], to: url)
        return url
    }

    private func addAndIndex(_ url: URL, camera: LearnCamera? = nil) throws -> LearnManual {
        let added = try library.add(from: url, catalog: nil)
        if let camera { library.assign(added.manual.id, to: camera) }
        try library.indexStore.build(added.manual.id, pdf: library.fileURL(of: added.manual))
        return try XCTUnwrap(library.manual(added.manual.id))
    }

    // MARK: Index and search

    func testIndexSearchesCaseAccentsAndBrokenWords() throws {
        let manual = try addAndIndex(try makeOM3Manual())
        let store = library.indexStore
        XCTAssertTrue(store.isReady(manual.id))
        let meta = try XCTUnwrap(store.meta(manual.id))
        XCTAssertEqual(meta.pageCount, 12)

        let hits = LearnManualIndexSearch.search("pro capture", in: manual.id, store: store).hits
        XCTAssertEqual(hits.map(\.page), [1, 3, 7, 8], "every page, including the one where it is cut across two lines")
        let explained = try XCTUnwrap(hits.first { $0.page == 7 })
        XCTAssertEqual(explained.count, 3)
        for range in explained.snippet.highlights {
            XCTAssertEqual(String(Array(explained.snippet.text)[range]).lowercased(), "pro capture")
        }
        let broken = try XCTUnwrap(hits.first { $0.page == 8 })
        XCTAssertTrue(broken.snippet.text.contains("Pro Capture"), "shown joined: \(broken.snippet.text)")

        XCTAssertEqual(LearnManualIndexSearch.search("reglage eclairage", in: manual.id, store: store).hits.map(\.page), [8], "accents ignored")
        XCTAssertEqual(LearnManualIndexSearch.search("PRO-CAPTURE", in: manual.id, store: store).hits.count, 4)
        XCTAssertTrue(LearnManualIndexSearch.search("live composite", in: manual.id, store: store).hits.isEmpty)
        XCTAssertTrue(LearnManualIndexSearch.search("  ", in: manual.id, store: store).hits.isEmpty)
        let limited = LearnManualIndexSearch.search("pro capture", in: manual.id, store: store, limit: 2)
        XCTAssertEqual(limited.hits.count, 2)
        XCTAssertTrue(limited.truncated)
    }

    func testSearchAllGroupsByManual() throws {
        let first = try addAndIndex(try makeOM3Manual())
        let otherURL = directory.appendingPathComponent("other.pdf")
        try makeManualPDF(title: "Other camera guide", pages: [["Cover"], ["Pro Capture is not here", "but Live ND is"]], to: otherURL)
        let second = try addAndIndex(otherURL)
        let groups = LearnManualIndexSearch.searchAll("live nd", manuals: [first, second], store: library.indexStore)
        XCTAssertEqual(groups.map(\.manual.id), [second.id])
        let both = LearnManualIndexSearch.searchAll("pro capture", manuals: [first, second], store: library.indexStore)
        XCTAssertEqual(both.map(\.manual.id), [first.id, second.id])
        XCTAssertEqual(both[1].hits.map(\.page), [1])
    }

    func testIndexOfALongManualIsQuickToSearch() throws {
        let pages = (0..<500).map { index -> [String] in
            ["Chapter \(index / 20 + 1)", "Page \(index) text about exposure, focus and white balance.",
             index == 421 ? "The Starry Sky AF setting lives here." : "Nothing special on this page."]
        }
        let url = directory.appendingPathComponent("long.pdf")
        try makeManualPDF(title: "Long manual", pages: pages, to: url)
        let added = try library.add(from: url, catalog: nil)
        var reports = 0
        try library.indexStore.build(added.manual.id, pdf: library.fileURL(of: added.manual)) { done, total in
            XCTAssertEqual(total, 500)
            XCTAssertLessThanOrEqual(done, total)
            reports += 1
        }
        XCTAssertEqual(reports, 500)
        let meta = try XCTUnwrap(library.indexStore.meta(added.manual.id))
        XCTAssertEqual(meta.headings.count, 25, "running headers kept only where they change")
        let started = Date()
        let hits = LearnManualIndexSearch.search("starry sky af", in: added.manual.id, store: library.indexStore).hits
        XCTAssertEqual(hits.map(\.page), [421])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, "searching 500 pages is quick")
    }

    func testStoppingABuildLeavesNothingBehind() async throws {
        let pages = (0..<300).map { ["Page \($0)", "Some text to read on this page."] }
        let url = directory.appendingPathComponent("stop.pdf")
        try makeManualPDF(pages: pages, to: url)
        let added = try library.add(from: url, catalog: nil)
        let store = library.indexStore
        let pdf = library.fileURL(of: added.manual)
        let id = added.manual.id
        let task = Task.detached {
            try store.build(id, pdf: pdf) { done, _ in
                if done == 20 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            try await task.value
            XCTFail("the build should stop")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(store.isReady(id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.partialURL(id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.textURL(id).path))
    }

    func testOutlineAndHeadingsAreKept() throws {
        let manual = try addAndIndex(try makeOM3Manual(outline: true))
        let meta = try XCTUnwrap(library.indexStore.meta(manual.id))
        XCTAssertEqual(meta.outline.map(\.title), ["Getting started", "Pro Capture"])
        XCTAssertEqual(meta.outline.map(\.page), [2, 7])
        XCTAssertTrue(meta.headings.contains { $0.title == "Pro Capture shooting" && $0.page == 7 })
    }

    // MARK: Look-up API

    func testLookupFindsThePageThatExplainsIt() throws {
        _ = try addAndIndex(try makeOM3Manual(), camera: om3)
        for key in ["om-3", "OM-3", om3.key] {
            let match = try XCTUnwrap(LearnManualLookup.page(cameraKey: key, phrase: "Pro Capture", library: library), key)
            XCTAssertEqual(match.page, 7, "the explaining page beats the contents and the passing mention (\(key))")
            XCTAssertTrue(match.exact)
            XCTAssertEqual(match.pageLabel, "Page 8")
        }
        XCTAssertNil(LearnManualLookup.page(cameraKey: "a7cr", phrase: "Pro Capture", library: library), "no manual for that camera")
        XCTAssertNil(LearnManualLookup.page(cameraKey: "om-3", phrase: "Live Composite", library: library))
        XCTAssertNil(LearnManualLookup.page(cameraKey: "", phrase: "Pro Capture", library: library))
        XCTAssertTrue(LearnManualLookup.hasManual(cameraKey: "om-3", library: library))
    }

    func testLookupPrefersTheContentsEntry() throws {
        _ = try addAndIndex(try makeOM3Manual(outline: true), camera: om3)
        XCTAssertEqual(LearnManualLookup.page(cameraKey: "om-3", phrase: "pro capture", library: library)?.page, 7)
        XCTAssertEqual(LearnManualLookup.page(cameraKey: "om-3", phrase: "Getting Started", library: library)?.page, 2)
    }

    func testLookupFallsBackToAllWordsOnAPage() throws {
        _ = try addAndIndex(try makeOM3Manual(), camera: om3)
        let match = try XCTUnwrap(LearnManualLookup.page(cameraKey: "om-3", phrase: "battery charge", library: library))
        XCTAssertEqual(match.page, 2)
        XCTAssertFalse(match.exact)
    }

    func testLookupNeedsTheIndex() throws {
        let added = try library.add(from: try makeOM3Manual(), catalog: nil)
        library.assign(added.manual.id, to: om3)
        XCTAssertNil(LearnManualLookup.page(cameraKey: "om-3", phrase: "Pro Capture", library: library), "nil until the index is made")
        XCTAssertTrue(LearnManualLookup.hasManual(cameraKey: "om-3", library: library))
    }

    // MARK: Adding

    func testDuplicatesAreRefused() throws {
        let url = try makeOM3Manual()
        let first = try library.add(from: url, catalog: nil)
        XCTAssertNotNil(first.manual.contentHash)
        XCTAssertThrowsError(try library.add(from: url, catalog: nil)) { error in
            XCTAssertEqual(error as? LearnManualError, .duplicate(first.manual.title))
        }
        // A copy under another name is the same manual.
        let copy = directory.appendingPathComponent("copy of om3.pdf")
        try FileManager.default.copyItem(at: url, to: copy)
        XCTAssertThrowsError(try library.add(from: copy, catalog: nil))
        XCTAssertEqual(library.manuals().count, 1)
    }

    func testDuplicateOfAManualAddedBeforeHashesWereKept() throws {
        let url = try makeOM3Manual()
        let first = try library.add(from: url, catalog: nil)
        // As an older version of the app wrote it: no hash.
        let listURL = library.directory.appendingPathComponent("manuals.json")
        var list = try JSONSerialization.jsonObject(with: Data(contentsOf: listURL)) as! [[String: Any]]
        list[0].removeValue(forKey: "contentHash")
        try JSONSerialization.data(withJSONObject: list).write(to: listURL)
        let reloaded = LearnManualLibrary(directory: library.directory)
        XCTAssertNil(reloaded.manual(first.manual.id)?.contentHash)
        XCTAssertThrowsError(try reloaded.add(from: url, catalog: nil)) { error in
            XCTAssertEqual(error as? LearnManualError, .duplicate(first.manual.title))
        }
        XCTAssertNotNil(reloaded.manual(first.manual.id)?.contentHash, "worked out and kept")
    }

    func testLockedAndDamagedFilesAreRefusedClearly() throws {
        let locked = directory.appendingPathComponent("locked.pdf")
        try makeManualPDF(title: "Locked", pages: [["Secret"]], password: "1234", to: locked)
        XCTAssertThrowsError(try library.add(from: locked, catalog: nil)) { error in
            XCTAssertEqual(error as? LearnManualError, .locked)
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("password") == true)
        }

        let good = try makeOM3Manual()
        let bytes = try Data(contentsOf: good)
        let damaged = directory.appendingPathComponent("damaged.pdf")
        try (Data("%PDF-1.7\n".utf8) + Data(repeating: 0x41, count: 2000)).write(to: damaged)
        XCTAssertThrowsError(try library.add(from: damaged, catalog: nil)) { error in
            XCTAssertEqual(error as? LearnManualError, .damaged)
        }
        let cut = directory.appendingPathComponent("cut.pdf")
        try bytes.prefix(bytes.count / 3).write(to: cut)
        XCTAssertThrowsError(try library.add(from: cut, catalog: nil)) { error in
            let value = error as? LearnManualError
            XCTAssertTrue(value == .damaged, "a download cut short: \(String(describing: value))")
        }
        let text = directory.appendingPathComponent("notes.pdf")
        try Data("just some notes".utf8).write(to: text)
        XCTAssertThrowsError(try library.add(from: text, catalog: nil)) { error in
            XCTAssertEqual(error as? LearnManualError, .notPDF)
        }
        XCTAssertTrue(library.manuals().isEmpty)
        let copied = (try? FileManager.default.contentsOfDirectory(atPath: library.directory.path)) ?? []
        XCTAssertEqual(copied.filter { $0.hasSuffix(".pdf") }, [], "nothing copied for refused files")
    }

    func testAHandedOverFileIsRemovedAfterCopying() throws {
        let inbox = FileManager.default.temporaryDirectory.appendingPathComponent("LearnTest-\(UUID().uuidString)-Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let handed = inbox.appendingPathComponent("manual.pdf")
        try FileManager.default.copyItem(at: try makeOM3Manual(), to: handed)
        XCTAssertTrue(LearnManualLibrary.isHandedOver(handed))
        _ = try library.add(from: handed, catalog: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: handed.path), "no copy left in the temporary inbox")
        XCTAssertFalse(LearnManualLibrary.isHandedOver(directory.appendingPathComponent("om3.pdf")))
    }

    // MARK: Detection

    func testDetectionFromTitleAndFirstPages() throws {
        func detect(title: String?, pages: [[String]], file: String = "manual.pdf", yourCameras: [LearnCamera] = []) throws -> LearnCamera? {
            let url = directory.appendingPathComponent(UUID().uuidString + "-" + file)
            try makeManualPDF(title: title, pages: pages, to: url)
            let document = try XCTUnwrap(PDFDocument(url: url))
            return LearnManualLibrary.suggestCamera(document: document, fileName: file.replacingOccurrences(of: ".pdf", with: ""),
                                                    yourCameras: yourCameras, catalog: nil)
        }
        XCTAssertEqual(try detect(title: "ILCE-7CR Help Guide", pages: [["Help Guide"]])?.key, "SONY|ILCE-7CR")
        XCTAssertEqual(try detect(title: nil, pages: [["DIGITAL CAMERA", "RICOH GR IV", "Operating Manual"]])?.key,
                       "RICOH IMAGING COMPANY, LTD.|RICOH GR IV")
        XCTAssertEqual(try detect(title: nil, pages: [["User Manual"]], file: "DJI_Osmo_Action_6_User_Manual_v1.0_en.pdf")?.name,
                       "DJI Osmo Action 6", "from the file name")
        // The cover names this camera; a later page mentions another body once.
        XCTAssertEqual(try detect(title: "Instruction Manual", pages: [["OM-3", "Instruction Manual"],
                                                                         ["Also works like the OM-5 in this respect."],
                                                                         ["OM-3 basics", "The OM-3 has a creative dial."]])?.name,
                       "OM System OM-3")
        // A Mark II manual is not taken for the first model, though "OM-5" is inside its name.
        let markII = LearnCamera(key: "OM DIGITAL SOLUTIONS|OM-5MARKII", name: "OM System OM-5 Mark II", family: .omSystem)
        XCTAssertEqual(try detect(title: "OM-5 Mark II Instruction Manual",
                                  pages: [["OM-5 Mark II"], ["The OM-5 Mark II is weather sealed."]],
                                  yourCameras: [markII])?.key, markII.key)
        XCTAssertNil(try detect(title: "Cookbook", pages: [["Soup"]]))
    }

    // MARK: Bookmarks, shelf, deletion

    func testNamedBookmarks() throws {
        let manual = try library.add(from: try makeOM3Manual(), catalog: nil).manual
        library.setBookmark(manual.id, page: 7, title: "  Pro Capture  ")
        library.setBookmark(manual.id, page: 2, title: "")
        var reloaded = try XCTUnwrap(LearnManualLibrary(directory: library.directory).manual(manual.id))
        XCTAssertEqual(reloaded.bookmarks, [2, 7])
        XCTAssertEqual(reloaded.bookmarkTitle(7), "Pro Capture")
        XCTAssertNil(reloaded.bookmarkTitle(2))
        library.setBookmark(manual.id, page: 7, title: "Bird take-off")
        XCTAssertEqual(library.manual(manual.id)?.bookmarkTitle(7), "Bird take-off")
        library.removeBookmark(manual.id, page: 7)
        reloaded = try XCTUnwrap(library.manual(manual.id))
        XCTAssertEqual(reloaded.bookmarks, [2])
        XCTAssertNil(reloaded.bookmarkTitles)
    }

    func testOlderListsStillLoad() throws {
        try FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
        let id = UUID()
        try Data("x".utf8).write(to: library.directory.appendingPathComponent("\(id.uuidString).pdf"))
        let json = """
        [{"id":"\(id.uuidString)","fileName":"\(id.uuidString).pdf","title":"Old","added":0,"pageCount":3,"size":1,"lastPage":2,"bookmarks":[1]}]
        """
        try Data(json.utf8).write(to: library.directory.appendingPathComponent("manuals.json"))
        let manual = try XCTUnwrap(LearnManualLibrary(directory: library.directory).manuals().first)
        XCTAssertEqual(manual.lastPage, 2)
        XCTAssertEqual(manual.bookmarks, [1])
        XCTAssertNil(manual.contentHash)
    }

    func testShelfShowsEachCameraState() throws {
        let manual = try addAndIndex(try makeOM3Manual(), camera: om3)
        let items = LearnManualShelf.items(manuals: library.manuals(), isSearchable: { self.library.indexStore.isReady($0.id) })
        XCTAssertEqual(items.map(\.id), ["om-3", "om-5", "gr-iv", "osmo-action-6", "a7cr"])
        XCTAssertEqual(items[0].manual?.id, manual.id)
        XCTAssertEqual(items[0].status, "Manual added, 12 pages")
        XCTAssertEqual(items[0].accessibilitySummary, "OM-3: manual added, 12 pages")
        XCTAssertEqual(items[1].status, "No manual yet")
        XCTAssertEqual(items.map(\.officialTitle), ["OM-3 Instruction Manual", "OM-5 Instruction Manual",
                                                     "RICOH GR IV Operating Manual", "Osmo Action 6 User Manual", "ILCE-7CR Help Guide"])
        for item in items {
            XCTAssertFalse(item.officialTitle.contains("://") || item.hint.contains("://") || item.hint.contains("www."))
        }
        XCTAssertTrue(LearnManualShelf.others(manuals: library.manuals()).isEmpty)
        let pending = LearnManualShelf.items(manuals: library.manuals(), isSearchable: { _ in false })
        XCTAssertEqual(pending[0].status, "Manual added, 12 pages, making it searchable")
    }

    func testRemovingAManualRemovesItsIndexAndLeftoversGo() throws {
        let manual = try addAndIndex(try makeOM3Manual())
        let store = library.indexStore
        XCTAssertGreaterThan(store.size(manual.id), 0)
        XCTAssertGreaterThan(library.totalSize(), manual.size)
        // Leftovers: an unfinished index, an index of a manual that is gone, a PDF nothing names.
        let ghost = UUID()
        try Data("x".utf8).write(to: store.partialURL(UUID()))
        try Data("x".utf8).write(to: store.textURL(ghost))
        try Data("{}".utf8).write(to: store.metaURL(ghost))
        try Data("x".utf8).write(to: library.directory.appendingPathComponent("\(UUID().uuidString).pdf"))
        library.removeLeftovers()
        let indexFiles = try FileManager.default.contentsOfDirectory(atPath: store.directory.path).sorted()
        XCTAssertEqual(indexFiles, ["\(manual.id.uuidString).json", "\(manual.id.uuidString).txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.directory.path).filter { $0.hasSuffix(".pdf") },
                       [manual.fileName])

        library.remove(manual.id)
        XCTAssertFalse(store.isReady(manual.id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.fileURL(of: manual).path))
        XCTAssertEqual(library.totalSize(), 0)
        let excluded = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true, "indexes are made again from the PDFs, so they are not backed up")
    }

    func testSuggestionsFromTheGuideSkipPlainSettings() throws {
        guard let guide = CameraGuideLibrary.shared.guide(id: "om-3") else { throw XCTSkip("guides not bundled in this test host") }
        let names = LearnManualLookUpField.suggestions(for: guide)
        XCTAssertFalse(names.isEmpty)
        XCTAssertFalse(names.contains { ["mode", "iso", "shutter", "aperture", "drive"].contains($0.lowercased()) })
        XCTAssertLessThanOrEqual(names.count, 6)
    }
}
