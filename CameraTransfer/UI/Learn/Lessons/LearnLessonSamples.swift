import SwiftUI

/// Screenshot mode (`-SampleScreen lessons`, `lesson`, `lesson-drill`, `lesson-search`): the bundled lessons
/// as they ship, with made-up progress in a throwaway folder, so nothing is saved.
enum LearnLessonSampleScreen: String, CaseIterable {
    /// The list, a few lessons read.
    case lessons
    /// The first lesson, from the top.
    case lesson
    /// A lesson scrolled to its drill card, the drill done once.
    case lessonDrill = "lesson-drill"
    /// The list searching for "histogram".
    case lessonSearch = "lesson-search"
}

@MainActor
enum LearnLessonSamples {
    static let sampleToday = Date(timeIntervalSince1970: 1_780_000_000 + 41 * 86_400)

    @ViewBuilder
    static func view(_ screen: LearnLessonSampleScreen) -> some View {
        let library = LearnLessonLibrary.shared
        let progress = sampleProgress(library)
        NavigationStack {
            switch screen {
            case .lessons:
                LearnLessonsView(library: library, progress: progress)
            case .lessonSearch:
                LearnLessonsView(library: library, progress: progress, query: "histogram")
            case .lesson:
                if let lesson = library.lessons.first {
                    LearnLessonReader(lesson: lesson, library: library, progress: progress)
                }
            case .lessonDrill:
                if let lesson = library.lesson(id: "white-and-dark-birds") ?? library.lessons.first {
                    LearnLessonDrillPreview(lesson: lesson, library: library, progress: progress)
                }
            }
        }
    }

    /// Four lessons read, one drill done, in a temporary folder.
    static func sampleProgress(_ library: LearnLessonLibrary) -> LearnLessonProgress {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnLessonSample", isDirectory: true)
        let store = LearnLessonProgressStore(directory: directory)
        store.reset()
        for lesson in library.lessons.prefix(4) {
            store.setRead(lesson.id, true, on: sampleToday.addingTimeInterval(-5 * 86_400))
        }
        store.recordDrill("white-and-dark-birds", on: sampleToday.addingTimeInterval(-2 * 86_400))
        let progress = LearnLessonProgress(store: store)
        progress.now = { sampleToday }
        return progress
    }
}

/// Sample mode only: the reader opened at its drill card.
private struct LearnLessonDrillPreview: View {
    let lesson: LearnLesson
    let library: LearnLessonLibrary
    let progress: LearnLessonProgress

    var body: some View {
        ScrollView {
            if let drill = lesson.drill {
                LearnLessonDrillCard(lesson: lesson, section: drill, progress: progress)
                    .padding(Spacing.screen)
                    .frame(maxWidth: LearnLessonReader.measure)
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(lesson.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
