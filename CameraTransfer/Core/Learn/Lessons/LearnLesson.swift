import Foundation

// Lessons: a short library of technique lessons (Resources/Lessons/Lesson-<id>.json), written for this app.
// Each lesson has a skill (a `LearnTopic`, the same identifiers the tips, quiz and coach use), sections in a
// fixed set of kinds, one field drill with a pass mark, and sources cited as text only (no web addresses).
// Pure apart from loading the bundle.

/// One lesson, as stored in its JSON file.
struct LearnLesson: Codable, Hashable, Sendable, Identifiable {
    static let schemaVersion = 1

    var schemaVersion: Int
    var id: String
    var title: String
    /// One line: what the reader will be able to do.
    var promise: String
    /// The skill it teaches: one of `LearnTopic`'s raw values ("motion", "focus", …).
    var skill: LearnTopic
    /// A `LearnLevel` raw value ("improving", "confident", "advanced").
    var level: String
    /// Minutes to read (from the word count).
    var minutes: Int
    /// Position in the library (lower first).
    var order: Int
    /// `LearnSubject` raw values ("wildlife", "macro", …).
    var subjects: [String]
    /// Tip rule ids (`LearnRules`) this lesson explains.
    var rules: [String]
    /// Coach drill ids (`LearnCoach.drills`) this lesson backs up.
    var drills: [String]
    /// Quiz knowledge-check ids (`LearnQuiz.checks`) this lesson explains.
    var checks: [String]
    /// Other lessons worth reading next.
    var related: [String]
    var sections: [Section]
    var sources: [Source]

    struct Section: Codable, Hashable, Sendable {
        enum Kind: String, Codable, Sendable {
            /// The idea in a few sentences (always first).
            case idea
            case why
            /// Numbered steps.
            case how
            /// An extra section with its own heading.
            case note
            /// What it looks like in the photo when it goes wrong, the cause and the fix.
            case wrong
            /// The field drill with its pass mark.
            case drill
            case further
        }

        var kind: Kind
        var heading: String
        var text: [String]?
        var steps: [String]?
        var points: [String]?
        var signs: [Sign]?
        /// A `LearnLessonDiagramID` raw value.
        var diagram: String?
        /// The drill's pass mark.
        var pass: String?

        var allText: [String] {
            [heading] + (text ?? []) + (steps ?? []) + (points ?? [])
                + (signs ?? []).flatMap { [$0.see, $0.cause, $0.fix] } + [pass].compactMap { $0 }
        }
    }

    /// "In the photo you see …", the likely cause, and the fix.
    struct Sign: Codable, Hashable, Sendable {
        var see: String
        var cause: String
        var fix: String
    }

    /// A cited source, as text (never a link).
    struct Source: Codable, Hashable, Sendable {
        var title: String
        var by: String
        var note: String?
    }

    var learnLevel: LearnLevel? { LearnLevel(rawValue: level) }
    var learnSubjects: [LearnSubject] { subjects.compactMap(LearnSubject.init(rawValue:)) }
    var drill: Section? { sections.first { $0.kind == .drill } }
    var diagramIDs: [String] { sections.compactMap(\.diagram) }
}

/// The diagrams a lesson can show (drawn in SwiftUI, see `LearnLessonDiagram`).
enum LearnLessonDiagramID: String, CaseIterable, Sendable {
    case shutterLadder = "shutter-ladder"
    case panning
    case afBranches = "af-branches"
    case histogramShapes = "histogram-shapes"
    case dofDistance = "dof-distance"
    case backgroundDistance = "background-distance"
    case lightDirection = "light-direction"
    case eyeLevel = "eye-level"
    case ruleOfSpace = "rule-of-space"
    case storySet = "story-set"
    case focusStack = "focus-stack"
    case flashFalloff = "flash-falloff"
    case hyperfocal
}

/// The bundled lessons, loaded once, and the lookups the rest of Learn uses to link to them.
struct LearnLessonLibrary: Sendable {
    /// File names start with this ("Lesson-panning.json").
    static let filePrefix = "Lesson-"
    /// The order skills are listed in (wildlife technique first).
    static let skillOrder: [LearnTopic] = [.motion, .focus, .exposure, .light, .composition, .features]

    static let shared = LearnLessonLibrary.bundled()

    /// Every lesson, in library order.
    let lessons: [LearnLesson]
    private let index: [String: Int]
    private let folded: [String: (title: String, promise: String, body: String)]

    init(lessons: [LearnLesson]) {
        let sorted = lessons.sorted { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order }
        self.lessons = sorted
        var index: [String: Int] = [:]
        var folded: [String: (title: String, promise: String, body: String)] = [:]
        for (position, lesson) in sorted.enumerated() where index[lesson.id] == nil {
            index[lesson.id] = position
            folded[lesson.id] = (Self.fold(lesson.title), Self.fold(lesson.promise),
                                 Self.fold(lesson.sections.flatMap(\.allText).joined(separator: "\n")))
        }
        self.index = index
        self.folded = folded
    }

    /// Every Lesson-*.json in the bundle (resources may sit at the root or in a Lessons folder). A file that
    /// does not decode, or has another schema version, is left out (the unit tests make sure none does).
    static func bundled(_ bundle: Bundle = .main) -> LearnLessonLibrary {
        let urls = (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: "Lessons") ?? [])
        var seen = Set<String>()
        var lessons: [LearnLesson] = []
        for url in urls where url.lastPathComponent.hasPrefix(filePrefix) && seen.insert(url.lastPathComponent).inserted {
            guard let data = try? Data(contentsOf: url), let lesson = try? decode(data) else { continue }
            lessons.append(lesson)
        }
        return LearnLessonLibrary(lessons: lessons)
    }

    enum LoadError: Error, Equatable {
        case unsupportedVersion(Int)
    }

    static func decode(_ data: Data) throws -> LearnLesson {
        let lesson = try JSONDecoder().decode(LearnLesson.self, from: data)
        guard lesson.schemaVersion == LearnLesson.schemaVersion else { throw LoadError.unsupportedVersion(lesson.schemaVersion) }
        return lesson
    }

    // MARK: Lookups (for tips, the quiz result and the coach)

    /// The lesson with this id.
    func lesson(id: String) -> LearnLesson? { index[id].map { lessons[$0] } }

    /// Lessons that teach this skill, in library order.
    func lessons(for skill: LearnTopic) -> [LearnLesson] { lessons.filter { $0.skill == skill } }

    /// Lessons that explain this tip rule ("motion.longLensSlow"), most specific first (fewest rules).
    func lessons(forRule ruleID: String) -> [LearnLesson] {
        rankedBySpecificity(lessons.filter { $0.rules.contains(ruleID) }) { $0.rules.count }
    }

    /// Lessons behind this coach drill ("freeze-birds").
    func lessons(forDrill drillID: String) -> [LearnLesson] {
        rankedBySpecificity(lessons.filter { $0.drills.contains(drillID) }) { $0.drills.count }
    }

    /// Lessons that explain this quiz knowledge check ("check.egret").
    func lessons(forCheck checkID: String) -> [LearnLesson] {
        rankedBySpecificity(lessons.filter { $0.checks.contains(checkID) }) { $0.checks.count }
    }

    /// Lessons for this kind of photography.
    func lessons(for subject: LearnSubject) -> [LearnLesson] { lessons.filter { $0.subjects.contains(subject.rawValue) } }

    /// The one lesson to link from a tip: the most specific lesson for its rule, else the first for its topic.
    func lesson(forRule ruleID: String, topic: LearnTopic? = nil) -> LearnLesson? {
        lessons(forRule: ruleID).first ?? topic.flatMap { lessons(for: $0).first }
    }

    /// The lessons grouped by skill, in `skillOrder`; empty groups left out.
    var groups: [LearnLessonGroup] {
        let order = Self.skillOrder + LearnTopic.allCases.filter { !Self.skillOrder.contains($0) }
        return order.compactMap { skill in
            let found = lessons(for: skill)
            return found.isEmpty ? nil : LearnLessonGroup(skill: skill, lessons: found)
        }
    }

    private func rankedBySpecificity(_ found: [LearnLesson], _ count: (LearnLesson) -> Int) -> [LearnLesson] {
        found.enumerated().sorted { lhs, rhs in
            let l = count(lhs.element), r = count(rhs.element)
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map { $0.element }
    }

    // MARK: Next lesson

    /// What to read after `lesson`: its first related lesson not yet read, else the next unread one in the
    /// same skill, else the next unread one in library order (wrapping). Nil when every other lesson is read.
    func next(after lesson: LearnLesson, read: Set<String>) -> LearnLesson? {
        let unread: (LearnLesson) -> Bool = { $0.id != lesson.id && !read.contains($0.id) }
        if let related = lesson.related.lazy.compactMap({ self.lesson(id: $0) }).first(where: unread) { return related }
        let position = index[lesson.id] ?? -1
        let after = lessons.indices.map { (position + 1 + $0) % max(lessons.count, 1) }.map { lessons[$0] }
        if let sameSkill = after.first(where: { $0.skill == lesson.skill && unread($0) }) { return sameSkill }
        return after.first(where: unread)
    }

    /// Where to start: the first unread lesson in library order.
    func firstUnread(read: Set<String>) -> LearnLesson? { lessons.first { !read.contains($0.id) } }

    // MARK: Search

    /// Lessons whose title, promise or text contain every word of the query (case and accents ignored).
    /// Title matches first, then promise matches, then text matches; library order within each.
    func search(_ query: String) -> [LearnLesson] {
        let words = Self.words(query)
        guard !words.isEmpty else { return lessons }
        var scored: [(lesson: LearnLesson, score: Int, position: Int)] = []
        for (position, lesson) in lessons.enumerated() {
            guard let text = folded[lesson.id] else { continue }
            let all = text.title + "\n" + text.promise + "\n" + text.body
            guard words.allSatisfy({ all.contains($0) }) else { continue }
            let score = words.reduce(0) { sum, word in
                sum + (text.title.contains(word) ? 100 : 0) + (text.promise.contains(word) ? 10 : 0) + (text.body.contains(word) ? 1 : 0)
            }
            scored.append((lesson, score, position))
        }
        return scored.sorted { $0.score == $1.score ? $0.position < $1.position : $0.score > $1.score }.map { $0.lesson }
    }

    /// A short piece of the lesson's text around the first word of the query, for search results. Nil when
    /// the query is in the title or promise (those are shown anyway) or not found.
    func snippet(for lesson: LearnLesson, query: String, radius: Int = 60) -> String? {
        let words = Self.words(query)
        guard let first = words.first, let text = folded[lesson.id],
              !text.title.contains(first), !text.promise.contains(first) else { return nil }
        for line in lesson.sections.flatMap(\.allText) {
            let foldedLine = Self.fold(line)
            guard let range = foldedLine.range(of: first) else { continue }
            // Folding keeps the character count for the text used here, so offsets carry over.
            let offset = foldedLine.distance(from: foldedLine.startIndex, to: range.lowerBound)
            guard foldedLine.count == line.count else { return String(line.prefix(radius * 2)) }
            let start = max(0, offset - radius)
            let end = min(line.count, offset + first.count + radius)
            var piece = String(line.dropFirst(start).prefix(end - start)).trimmingCharacters(in: .whitespaces)
            if start > 0 { piece = "…" + piece }
            if end < line.count { piece += "…" }
            return piece
        }
        return nil
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func words(_ query: String) -> [String] {
        fold(query).split { $0.isWhitespace || $0 == "," }.map(String.init).filter { !$0.isEmpty }
    }
}

/// The lessons of one skill.
struct LearnLessonGroup: Identifiable, Sendable {
    var skill: LearnTopic
    var lessons: [LearnLesson]
    var id: LearnTopic { skill }
}

/// Lessons read and drills done (Application Support/Learn/lessons-progress.json). On this device only.
final class LearnLessonProgressStore: @unchecked Sendable {
    static let shared = LearnLessonProgressStore()

    struct State: Codable, Equatable, Sendable {
        /// Lesson id → when it was marked read.
        var read: [String: Date] = [:]
        /// Lesson id → each day its drill was done, oldest first.
        var drills: [String: [Date]] = [:]

        var readIDs: Set<String> { Set(read.keys) }
        func isRead(_ id: String) -> Bool { read[id] != nil }
        func drillDates(_ id: String) -> [Date] { drills[id] ?? [] }
    }

    let fileURL: URL
    private let lock = NSLock()
    private var cache: State?

    init(directory: URL? = nil) {
        fileURL = (directory ?? LearnStorage.directory).appendingPathComponent("lessons-progress.json")
    }

    func load() -> State {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    @discardableResult
    func setRead(_ id: String, _ read: Bool, on date: Date = Date()) -> State {
        update { state in
            if read { state.read[id] = state.read[id] ?? date } else { state.read[id] = nil }
        }
    }

    /// Records the drill as done on `date` (once per day; a second tap the same day changes nothing).
    @discardableResult
    func recordDrill(_ id: String, on date: Date = Date(), calendar: Calendar = .current) -> State {
        update { state in
            var dates = state.drills[id] ?? []
            guard !dates.contains(where: { calendar.isDate($0, inSameDayAs: date) }) else { return }
            dates.append(date)
            dates.sort()
            state.drills[id] = dates
        }
    }

    /// Removes the latest drill date (an "I did this" tapped by mistake).
    @discardableResult
    func removeLastDrill(_ id: String) -> State {
        update { state in
            guard var dates = state.drills[id], !dates.isEmpty else { return }
            dates.removeLast()
            state.drills[id] = dates.isEmpty ? nil : dates
        }
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cache = State()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func update(_ change: (inout State) -> Void) -> State {
        lock.lock()
        defer { lock.unlock() }
        var current = loadLocked()
        change(&current)
        cache = current
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(current).write(to: fileURL, options: .atomic)
        return current
    }

    private func loadLocked() -> State {
        if let cache { return cache }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? decoder.decode(State.self, from: $0) } ?? State()
        cache = loaded
        return loaded
    }
}
