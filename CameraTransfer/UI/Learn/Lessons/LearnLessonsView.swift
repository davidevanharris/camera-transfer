import SwiftUI

/// The words of the Lessons screens.
enum LearnLessonWording {
    static let title = "Lessons"
    static let intro = "Short lessons on technique, each with a drill for your next outing."
    static let searchPrompt = "Search lessons"
    static let noResultsTitle = "No lessons found"
    static let readLabel = "Read"
    static let markRead = "Mark as Read"
    static let markUnread = "Mark as Unread"
    static let drillButton = "I Did This"
    static let drillAgain = "I Did It Again"
    static let drillUndo = "Remove Last Date"
    static let passMark = "Pass mark"
    static let next = "Next lesson"
    static let startHere = "Start here"
    static let sources = "Sources"
    static let sourcesNote = "Written for this app in its own words. Figures were worked out from the sources named here."
    static let allRead = "You have read every lesson. Drills are worth repeating: each outing is a new test."

    /// The heading of a skill group in the list.
    static func group(_ skill: LearnTopic) -> String {
        switch skill {
        case .motion: return "Motion and shutter speed"
        case .focus: return "Focus and depth of field"
        case .exposure: return "Exposure"
        case .light: return "Light"
        case .composition: return "Composition and fieldcraft"
        case .features: return "Gear, workflow and sharing"
        }
    }

    static func level(_ level: LearnLevel?) -> String {
        switch level {
        case .new?: return "Basics"
        case .improving?: return "Essentials"
        case .confident?: return "Step up"
        case .advanced?: return "Advanced"
        case nil: return "Lesson"
        }
    }

    static func minutes(_ minutes: Int) -> String { "\(minutes) min read" }

    static func meta(_ lesson: LearnLesson) -> String { "\(level(lesson.learnLevel)) · \(minutes(lesson.minutes))" }

    static func progress(read: Int, of total: Int, drills: Int) -> String {
        let drillText = drills == 0 ? "no drills done yet" : drills == 1 ? "1 drill done" : "\(drills) drills done"
        return "\(read) of \(total) read · \(drillText)"
    }

    static func date(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year()) }

    static func drillDone(_ dates: [Date]) -> String? {
        guard let last = dates.last else { return nil }
        return dates.count == 1 ? "Done on \(date(last))" : "Done \(dates.count) times, last on \(date(last))"
    }
}

/// Lessons read and drills done, for the screens. Writes through to `LearnLessonProgressStore`.
@MainActor
@Observable
final class LearnLessonProgress {
    static let shared = LearnLessonProgress(store: .shared)

    private(set) var state: LearnLessonProgressStore.State
    @ObservationIgnored private let store: LearnLessonProgressStore
    /// Today (sample mode fixes it).
    @ObservationIgnored var now: () -> Date = { Date() }

    init(store: LearnLessonProgressStore) {
        self.store = store
        self.state = store.load()
    }

    func isRead(_ lesson: LearnLesson) -> Bool { state.isRead(lesson.id) }
    func drillDates(_ lesson: LearnLesson) -> [Date] { state.drillDates(lesson.id) }
    var drillsDone: Int { state.drills.values.filter { !$0.isEmpty }.count }

    func setRead(_ lesson: LearnLesson, _ read: Bool) { state = store.setRead(lesson.id, read, on: now()) }
    func recordDrill(_ lesson: LearnLesson) { state = store.recordDrill(lesson.id, on: now()) }
    func removeLastDrill(_ lesson: LearnLesson) { state = store.removeLastDrill(lesson.id) }
}

/// The Lessons list: every lesson grouped by skill, with level, minutes and a tick when read; search by
/// title and text. The entry point from Learn (needs no parameters).
struct LearnLessonsView: View {
    private let library: LearnLessonLibrary
    @State private var progress: LearnLessonProgress
    @State private var query: String

    init() {
        self.init(library: .shared, progress: .shared)
    }

    init(library: LearnLessonLibrary, progress: LearnLessonProgress, query: String = "") {
        self.library = library
        _progress = State(initialValue: progress)
        _query = State(initialValue: query)
    }

    private var isSearching: Bool { !LearnLessonLibrary.words(query).isEmpty }

    var body: some View {
        List {
            if isSearching {
                searchResults
            } else {
                Section {
                    summary
                }
                ForEach(library.groups) { group in
                    Section {
                        ForEach(group.lessons) { lesson in
                            row(lesson, snippet: nil)
                        }
                    } header: {
                        Label(LearnLessonWording.group(group.skill), systemImage: group.skill.symbol)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .textCase(nil)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(LearnLessonWording.title)
        .searchable(text: $query, prompt: LearnLessonWording.searchPrompt)
    }

    @ViewBuilder
    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(LearnLessonWording.intro)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(LearnLessonWording.progress(read: progress.state.readIDs.intersection(library.lessons.map(\.id)).count,
                                             of: library.lessons.count, drills: progress.drillsDone))
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
        if let start = library.firstUnread(read: progress.state.readIDs) {
            NavigationLink {
                LearnLessonReader(lesson: start, library: library, progress: progress)
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(progress.state.read.isEmpty ? LearnLessonWording.startHere : LearnLessonWording.next)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.dsTintedLabel)
                    Text(start.title)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(LearnLessonWording.meta(start))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: HitTarget.minimum, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        } else {
            Text(LearnLessonWording.allRead)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let found = library.search(query)
        if found.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            Section {
                ForEach(found) { lesson in
                    row(lesson, snippet: library.snippet(for: lesson, query: query))
                }
            } header: {
                Text(found.count == 1 ? "1 lesson" : "\(found.count) lessons").sectionLabel()
            }
        }
    }

    private func row(_ lesson: LearnLesson, snippet: String?) -> some View {
        NavigationLink {
            LearnLessonReader(lesson: lesson, library: library, progress: progress)
        } label: {
            LearnLessonRow(lesson: lesson, isRead: progress.isRead(lesson), drillDone: !progress.drillDates(lesson).isEmpty,
                           snippet: snippet)
        }
    }
}

/// One lesson in a list: title, promise, level and minutes, and a tick when read.
struct LearnLessonRow: View {
    let lesson: LearnLesson
    let isRead: Bool
    var drillDone = false
    var snippet: String?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(lesson.title)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(lesson.promise)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let snippet {
                    Text(snippet)
                        .font(.footnote)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Spacing.s) {
                    Text(LearnLessonWording.meta(lesson))
                    if drillDone {
                        Label("Drill done", systemImage: "figure.walk")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            if isRead {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.dsSuccess)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Spacing.xs)
        .frame(minHeight: HitTarget.minimum)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isRead ? LearnLessonWording.readLabel : "")
    }
}
