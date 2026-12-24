import XCTest
@testable import CameraTransfer

// Lessons: every bundled lesson file is complete and consistent (schema, sections, one drill with a pass mark,
// known skill, level, subjects, tip rules, coach drills, quiz checks, related lessons and diagrams, sources as
// text only), the app bundles them all, and search, the lookups, "next lesson" and progress behave.

final class LearnLessonFileTests: XCTestCase {
    private static var folder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Resources/Lessons", isDirectory: true)
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func lessons() throws -> [LearnLesson] {
        try files().map { url in
            do { return try LearnLessonLibrary.decode(Data(contentsOf: url)) } catch {
                XCTFail("\(url.lastPathComponent): \(error)")
                throw error
            }
        }
    }

    func testEveryFileDecodesAndIsNamedForItsID() throws {
        let urls = try files()
        XCTAssertGreaterThanOrEqual(urls.count, 25, "about 30 lessons")
        for url in urls {
            let lesson = try LearnLessonLibrary.decode(Data(contentsOf: url))
            XCTAssertEqual(url.lastPathComponent, "\(LearnLessonLibrary.filePrefix)\(lesson.id).json")
            XCTAssertEqual(lesson.schemaVersion, LearnLesson.schemaVersion)
        }
    }

    func testTheAppBundlesEveryLesson() throws {
        let bundled = LearnLessonLibrary.bundled()
        XCTAssertEqual(Set(bundled.lessons.map(\.id)), Set(try lessons().map(\.id)))
        XCTAssertEqual(LearnLessonLibrary.shared.lessons.count, bundled.lessons.count)
    }

    func testIDsAndOrdersAreUnique() throws {
        let all = try lessons()
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "two lessons with the same id")
        XCTAssertEqual(Set(all.map(\.order)).count, all.count, "two lessons with the same order")
        for lesson in all {
            XCTAssertNotNil(lesson.id.range(of: #"^[a-z0-9-]+$"#, options: .regularExpression), lesson.id)
        }
    }

    func testTagsMatchTheRestOfLearn() throws {
        let all = try lessons()
        let ids = Set(all.map(\.id))
        let rules = Set(LearnRules.all.map(\.id))
        let drills = Set(LearnCoach.drills.map(\.id))
        let checks = Set(LearnQuiz.checks.map(\.id))
        for lesson in all {
            // `skill` decodes only as a LearnTopic, so an unknown skill fails decoding above.
            XCTAssertTrue(LearnTopic.allCases.contains(lesson.skill), lesson.id)
            XCTAssertNotNil(lesson.learnLevel, "\(lesson.id): level \(lesson.level)")
            XCTAssertEqual(lesson.learnSubjects.count, lesson.subjects.count, "\(lesson.id): unknown subject in \(lesson.subjects)")
            for rule in lesson.rules { XCTAssertTrue(rules.contains(rule), "\(lesson.id): unknown tip rule \(rule)") }
            for drill in lesson.drills { XCTAssertTrue(drills.contains(drill), "\(lesson.id): unknown coach drill \(drill)") }
            for check in lesson.checks { XCTAssertTrue(checks.contains(check), "\(lesson.id): unknown quiz check \(check)") }
            for related in lesson.related {
                XCTAssertTrue(ids.contains(related) && related != lesson.id, "\(lesson.id): related \(related)")
            }
        }
        for topic in LearnTopic.allCases {
            XCTAssertFalse(all.filter { $0.skill == topic }.isEmpty, "no lesson for \(topic)")
        }
    }

    func testEveryLessonHasItsSectionsAndOneDrill() throws {
        for lesson in try lessons() {
            let kinds = lesson.sections.map(\.kind)
            XCTAssertTrue((5...9).contains(kinds.count), "\(lesson.id): \(kinds.count) sections")
            XCTAssertEqual(kinds.first, .idea, lesson.id)
            for needed: LearnLesson.Section.Kind in [.idea, .why, .how, .wrong, .drill, .further] {
                XCTAssertTrue(kinds.contains(needed), "\(lesson.id): no \(needed) section")
            }
            XCTAssertEqual(kinds.filter { $0 == .drill }.count, 1, "\(lesson.id): one drill")
            let drill = try XCTUnwrap(lesson.drill, lesson.id)
            XCTAssertFalse((drill.steps ?? []).isEmpty, "\(lesson.id): drill without steps")
            XCTAssertFalse((drill.pass ?? "").trimmingCharacters(in: .whitespaces).isEmpty, "\(lesson.id): drill without a pass mark")
            for section in lesson.sections {
                XCTAssertFalse(section.heading.isEmpty, lesson.id)
                XCTAssertGreaterThan(section.allText.count, 1, "\(lesson.id): empty section \(section.heading)")
                if section.kind == .how { XCTAssertFalse((section.steps ?? []).isEmpty, "\(lesson.id): how without steps") }
                if section.kind == .wrong { XCTAssertFalse((section.signs ?? []).isEmpty, "\(lesson.id): wrong without signs") }
            }
            XCTAssertFalse(lesson.title.isEmpty)
            XCTAssertFalse(lesson.promise.isEmpty)
            XCTAssertTrue((1...20).contains(lesson.minutes), "\(lesson.id): \(lesson.minutes) minutes")
            XCTAssertFalse(lesson.sources.isEmpty, "\(lesson.id): no sources")
        }
    }

    func testEveryDiagramIDExistsAndEveryDiagramIsUsed() throws {
        var used = Set<String>()
        for lesson in try lessons() {
            for id in lesson.diagramIDs {
                XCTAssertNotNil(LearnLessonDiagramID(rawValue: id), "\(lesson.id): unknown diagram \(id)")
                used.insert(id)
            }
        }
        XCTAssertEqual(used, Set(LearnLessonDiagramID.allCases.map(\.rawValue)), "a diagram is drawn but no lesson shows it")
    }

    func testSourcesAndTextCarryNoWebAddresses() throws {
        let urlLike = try NSRegularExpression(pattern: #"://|\bwww\.|\b[a-z0-9-]+\.(com|org|net|io|dev|edu|gov)\b"#, options: [.caseInsensitive])
        for url in try files() {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertNil(urlLike.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), url.lastPathComponent)
        }
    }

    func testEveryCoachDrillAndQuizCheckHasALesson() {
        let library = LearnLessonLibrary.shared
        for drill in LearnCoach.drills {
            XCTAssertFalse(library.lessons(forDrill: drill.id).isEmpty, "no lesson for coach drill \(drill.id)")
        }
        for check in LearnQuiz.checks {
            XCTAssertFalse(library.lessons(forCheck: check.id).isEmpty, "no lesson for quiz check \(check.id)")
        }
    }
}

final class LearnLessonLibraryTests: XCTestCase {
    private func section(_ kind: LearnLesson.Section.Kind, _ heading: String, text: [String]? = nil, steps: [String]? = nil,
                         pass: String? = nil) -> LearnLesson.Section {
        LearnLesson.Section(kind: kind, heading: heading, text: text, steps: steps, points: nil, signs: nil, diagram: nil, pass: pass)
    }

    private func lesson(_ id: String, title: String, skill: LearnTopic, order: Int, body: String = "Some text.",
                        rules: [String] = [], related: [String] = []) -> LearnLesson {
        LearnLesson(schemaVersion: 1, id: id, title: title, promise: "Promise of \(title).", skill: skill, level: "confident",
                    minutes: 3, order: order, subjects: ["wildlife"], rules: rules, drills: [], checks: [], related: related,
                    sections: [section(.idea, "The idea", text: [body]), section(.drill, "Field drill", steps: ["Do it."], pass: "Pass: done.")],
                    sources: [LearnLesson.Source(title: "A book", by: "Someone", note: nil)])
    }

    private var sample: LearnLessonLibrary {
        LearnLessonLibrary(lessons: [
            lesson("c", title: "Histogram reading", skill: .exposure, order: 30, body: "Watch the right edge.", rules: ["exposure.clippedNoComp"]),
            lesson("a", title: "Fast shutter", skill: .motion, order: 10, body: "Freeze the histogram of motion.",
                   rules: ["motion.longLensSlow", "motion.overall"], related: ["c"]),
            lesson("b", title: "Panning", skill: .motion, order: 20, body: "Swing with the subject. Stabilisation helps.",
                   rules: ["motion.overall"]),
            lesson("d", title: "Light", skill: .light, order: 40, body: "Golden hour, café light.")
        ])
    }

    func testLookups() {
        let library = sample
        XCTAssertEqual(library.lessons.map(\.id), ["a", "b", "c", "d"], "library order")
        XCTAssertEqual(library.lesson(id: "b")?.title, "Panning")
        XCTAssertNil(library.lesson(id: "missing"))
        XCTAssertEqual(library.lessons(for: .motion).map(\.id), ["a", "b"])
        XCTAssertTrue(library.lessons(for: .focus).isEmpty)
        // Most specific first: "b" lists only this rule, "a" lists two.
        XCTAssertEqual(library.lessons(forRule: "motion.overall").map(\.id), ["b", "a"])
        XCTAssertEqual(library.lesson(forRule: "motion.longLensSlow")?.id, "a")
        XCTAssertEqual(library.lesson(forRule: "light.midday", topic: .light)?.id, "d", "falls back to the topic")
        XCTAssertNil(library.lesson(forRule: "light.midday"))
        XCTAssertEqual(library.lessons(for: LearnSubject.wildlife).count, 4)
        XCTAssertEqual(library.groups.map(\.skill), [.motion, .exposure, .light], "skill order, empty groups left out")
    }

    func testSearch() {
        let library = sample
        XCTAssertEqual(library.search("histogram").map(\.id), ["c", "a"], "title match before text match")
        XCTAssertEqual(library.search("HISTOGRAM").map(\.id), ["c", "a"], "case ignored")
        XCTAssertEqual(library.search("cafe").map(\.id), ["d"], "accents ignored")
        XCTAssertEqual(library.search("swing subject").map(\.id), ["b"], "every word must match")
        XCTAssertEqual(library.search("swing histogram"), [])
        XCTAssertEqual(library.search("   ").count, 4, "an empty query lists everything")
        XCTAssertEqual(library.search("zebra"), [])
        XCTAssertEqual(library.snippet(for: library.lesson(id: "b")!, query: "stabilisation"), "Swing with the subject. Stabilisation helps.")
        XCTAssertNil(library.snippet(for: library.lesson(id: "b")!, query: "panning"), "title matches need no snippet")
    }

    func testSearchOnTheBundledLessons() {
        let library = LearnLessonLibrary.shared
        XCTAssertEqual(library.search("histogram").first?.id, "histogram-highlights")
        XCTAssertTrue(library.search("egret").contains { $0.id == "white-and-dark-birds" })
        XCTAssertEqual(library.search("NPF").first?.id, "night-sky-basics")
        XCTAssertEqual(library.search("back-button").first?.id, "back-button-focus")
    }

    func testNextLesson() {
        let library = sample
        let a = library.lesson(id: "a")!
        XCTAssertEqual(library.next(after: a, read: [])?.id, "c", "related first")
        XCTAssertEqual(library.next(after: a, read: ["c"])?.id, "b", "then the same skill")
        XCTAssertEqual(library.next(after: a, read: ["b", "c"])?.id, "d", "then library order")
        XCTAssertEqual(library.next(after: library.lesson(id: "d")!, read: ["d"])?.id, "a", "wraps round")
        XCTAssertNil(library.next(after: a, read: ["b", "c", "d"]))
        XCTAssertEqual(library.firstUnread(read: ["a"])?.id, "b")
        XCTAssertNil(library.firstUnread(read: ["a", "b", "c", "d"]))
    }

    func testBundledLookupsLinkToTheRightLessons() {
        let library = LearnLessonLibrary.shared
        XCTAssertEqual(library.lesson(forRule: "motion.longLensSlow")?.skill, .motion)
        XCTAssertTrue(library.lessons(forCheck: "check.egret").contains { $0.id == "white-and-dark-birds" })
        XCTAssertTrue(library.lessons(forDrill: "freeze-birds").contains { $0.id == "shutter-speed-wildlife" })
        for lesson in library.lessons {
            XCTAssertNotEqual(library.next(after: lesson, read: [])?.id, lesson.id)
        }
    }
}

final class LearnLessonProgressTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnLessonProgressTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testReadAndDrillDatesPersist() {
        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let store = LearnLessonProgressStore(directory: directory)
        store.setRead("panning", true, on: day)
        store.recordDrill("panning", on: day)
        store.recordDrill("panning", on: day.addingTimeInterval(60), calendar: Calendar(identifier: .gregorian))
        store.recordDrill("panning", on: day.addingTimeInterval(3 * 86_400))

        let reopened = LearnLessonProgressStore(directory: directory).load()
        XCTAssertTrue(reopened.isRead("panning"))
        XCTAssertFalse(reopened.isRead("auto-iso"))
        XCTAssertEqual(reopened.drillDates("panning").count, 2, "once per day")
        XCTAssertEqual(reopened.drillDates("panning").first?.timeIntervalSince1970 ?? 0, day.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(reopened.readIDs, ["panning"])
    }

    func testUnreadRemoveAndReset() {
        let store = LearnLessonProgressStore(directory: directory)
        let first = Date(timeIntervalSince1970: 1_780_000_000)
        store.setRead("auto-iso", true, on: first)
        store.setRead("auto-iso", true, on: first.addingTimeInterval(86_400))
        XCTAssertEqual(store.load().read["auto-iso"], first, "marking again keeps the first date")
        store.setRead("auto-iso", false)
        XCTAssertFalse(LearnLessonProgressStore(directory: directory).load().isRead("auto-iso"))

        store.recordDrill("auto-iso", on: first)
        store.recordDrill("auto-iso", on: first.addingTimeInterval(2 * 86_400))
        store.removeLastDrill("auto-iso")
        XCTAssertEqual(LearnLessonProgressStore(directory: directory).load().drillDates("auto-iso").count, 1)
        store.removeLastDrill("auto-iso")
        XCTAssertNil(LearnLessonProgressStore(directory: directory).load().drills["auto-iso"])

        store.setRead("panning", true)
        store.reset()
        XCTAssertEqual(LearnLessonProgressStore(directory: directory).load(), LearnLessonProgressStore.State())
    }

    @MainActor
    func testObservableProgressWritesThrough() throws {
        let store = LearnLessonProgressStore(directory: directory)
        let progress = LearnLessonProgress(store: store)
        let lesson = try XCTUnwrap(LearnLessonLibrary.shared.lessons.first)
        progress.setRead(lesson, true)
        progress.recordDrill(lesson)
        XCTAssertTrue(progress.isRead(lesson))
        XCTAssertEqual(progress.drillsDone, 1)
        XCTAssertTrue(LearnLessonProgressStore(directory: directory).load().isRead(lesson.id))
    }

    func testFileIsSeparateFromOtherLearnFiles() {
        let store = LearnLessonProgressStore(directory: directory)
        XCTAssertEqual(store.fileURL.lastPathComponent, "lessons-progress.json")
        XCTAssertNotEqual(store.fileURL, LearnAnswersStore(directory: directory).fileURL)
    }
}
