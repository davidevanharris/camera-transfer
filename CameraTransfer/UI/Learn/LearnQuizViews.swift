import SwiftUI

/// The quiz screens' wording, in one place (tested).
enum LearnQuizWording {
    static let aboutYouTitle = "About You"
    static let practiceTitle = "Daily Practice"
    static let practiceCardTitle = "Daily Practice"
    static let practiceCardDetail = "Five quick questions, picked for the skills you most need. About two minutes."
    static let practiceDone = "Done for today. New questions tomorrow."
    static let startPractice = "Start Practice"
    static let practiseAgain = "Practise Again"
    static let quickCheck = "Quick check"
    static let next = "Next"
    static let seeResult = "See Result"
    static let done = "Done"
    static let right = "Right."
    static let notQuite = "Not quite."
    static let nextStepHeader = "Practise next"
    static let reviewNote = "Missed questions come back in a few days."
    static let emptyBank = "No questions are available right now."

    static func progress(_ index: Int, _ total: Int) -> String { "\(index + 1) of \(total)" }
    static func progressLabel(_ index: Int, _ total: Int) -> String { "Question \(index + 1) of \(total)" }
    static func score(_ right: Int, _ total: Int) -> String { "\(right) of \(total) right" }
    static func answerWas(_ label: String) -> String { "The answer: \(label)." }

    static func band(_ band: LearnSkillBand) -> String {
        switch band {
        case .basic: return "Getting started"
        case .intermediate: return "Working knowledge"
        case .advanced: return "Strong"
        }
    }

    /// "Getting started, from 3 answers".
    static func levelLine(_ level: LearnSkillLevel) -> String {
        "\(band(level.band)), from \(level.answered == 1 ? "1 answer" : "\(level.answered) answers")"
    }
}

// MARK: - Shared pieces

/// How an answer button looks.
enum LearnOptionState: Equatable {
    case idle, selected, right, wrong, theAnswer
}

/// One large answer button (at least 56 pt tall, grows with the text size).
struct LearnOptionButton: View {
    let label: String
    let state: LearnOptionState
    var rank: Int? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                Text(label)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.s)
                if let rank {
                    Text("\(rank)")
                        .font(.subheadline.weight(.bold).monospaced())
                        .foregroundStyle(Color.dsOnAccent)
                        .padding(Spacing.xs)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(Color.accentColor, in: Capsule())
                } else if let symbol {
                    Image(systemName: symbol).foregroundStyle(tint).font(.title3)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                .strokeBorder(state == .idle ? Color.clear : tint, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(state == .idle ? [] : .isSelected)
    }

    private var tint: Color {
        switch state {
        case .idle, .selected: return .accentColor
        case .right, .theAnswer: return .dsSuccess
        case .wrong: return .dsDanger
        }
    }

    private var symbol: String? {
        switch state {
        case .idle: return nil
        case .selected: return "checkmark.circle.fill"
        case .right, .theAnswer: return "checkmark.circle.fill"
        case .wrong: return "xmark.circle.fill"
        }
    }

    private var background: Color {
        state == .idle ? .dsSurface : tint.opacity(0.12)
    }

    private var accessibilityText: String {
        switch state {
        case .idle, .selected: return rank.map { "\(label), choice \($0)" } ?? label
        case .right: return "\(label), your answer, right"
        case .wrong: return "\(label), your answer, not right"
        case .theAnswer: return "\(label), the right answer"
        }
    }
}

/// Right or not, and the explanation, shown as soon as an answer is picked.
struct LearnAnswerFeedback: View {
    let correct: Bool
    let answerLabel: String
    let explanation: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(correct ? LearnQuizWording.right : LearnQuizWording.notQuite,
                  systemImage: correct ? "checkmark.seal.fill" : "lightbulb.fill")
                .font(.headline)
                .foregroundStyle(correct ? Color.dsSuccess : Color.dsWarning)
            if !correct {
                Text(LearnQuizWording.answerWas(answerLabel))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(explanation)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The progress bar and "2 of 8".
private struct LearnQuizProgress: View {
    let index: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ProgressView(value: Double(index + 1), total: Double(max(total, 1)))
            Text(LearnQuizWording.progress(index, total))
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LearnQuizWording.progressLabel(index, total))
    }
}

// MARK: - About You

/// "About You": about eight screens (what you shoot, your cameras, experience, frustrations, goal, and a few
/// knowledge checks with instant feedback). Fills the skill profile. Skippable; can be taken again.
struct LearnAboutYouView: View {
    let initial: LearnAnswers
    let finish: (LearnAnswers) -> Void
    let skip: () -> Void
    private let questions: [LearnQuizQuestion]
    private let now: () -> Date
    @State private var index: Int
    @State private var values: [String: [String]]
    /// Knowledge checks answered in this sitting (their answer is locked once shown).
    @State private var checked: Set<String> = []

    init(initial: LearnAnswers, startAt: Int = 0, bank: LearnQuizBank = .shared, now: @escaping () -> Date = { Date() },
         finish: @escaping (LearnAnswers) -> Void, skip: @escaping () -> Void) {
        self.initial = initial
        self.finish = finish
        self.skip = skip
        self.now = now
        questions = LearnQuiz.aboutYou(bank: bank)
        _index = State(initialValue: min(startAt, max(0, questions.count - 1)))
        // Knowledge checks start blank each time, so they test what you know now.
        let checks = Set(questions.filter(\.isCheck).map(\.id))
        _values = State(initialValue: initial.values.filter { !checks.contains($0.key) })
    }

    private var question: LearnQuizQuestion { questions[index] }
    private var chosen: [String] { values[question.id] ?? [] }
    private var isLast: Bool { index == questions.count - 1 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if !questions.isEmpty {
                        LearnQuizProgress(index: index, total: questions.count)
                        content
                    }
                }
                .padding(Spacing.xl)
                .dsReadableWidth()
            }
            .background(Color.dsBackground)
            .navigationTitle(LearnQuizWording.aboutYouTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(initial.hasAnswers ? "Cancel" : "Skip for Now") { skip() }
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
        }
    }

    @ViewBuilder
    private var content: some View {
        if question.isCheck {
            Label(LearnQuizWording.quickCheck, systemImage: "questionmark.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
        }
        Text(question.prompt)
            .font(.title2.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        if let detail = question.detail {
            Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        VStack(spacing: Spacing.s) {
            ForEach(question.options) { option in
                LearnOptionButton(label: option.label, state: state(of: option), rank: rank(of: option)) { tap(option) }
            }
        }
        if case .check(let correct) = question.kind, let answer = chosen.first, checked.contains(question.id) {
            LearnAnswerFeedback(correct: answer == correct,
                                answerLabel: question.options.first { $0.id == correct }?.label ?? "",
                                explanation: question.explanation ?? "")
        }
    }

    private var bottomBar: some View {
        HStack(spacing: Spacing.m) {
            if index > 0 {
                Button("Back") { index -= 1 }
                    .buttonStyle(.ds(.secondary))
            }
            Button(isLast ? LearnQuizWording.done : (chosen.isEmpty ? "Skip Question" : LearnQuizWording.next)) {
                if isLast {
                    finish(LearnQuiz.finishAboutYou(values, previous: initial, now: now()))
                } else {
                    index += 1
                }
            }
            .buttonStyle(.ds(.primary))
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.m)
        .dsReadableWidth()
        .background(.bar)
    }

    private func rank(of option: LearnQuizOption) -> Int? {
        guard case .multi = question.kind, let position = chosen.firstIndex(of: option.id) else { return nil }
        return position + 1
    }

    private func state(of option: LearnQuizOption) -> LearnOptionState {
        let isOn = chosen.contains(option.id)
        guard case .check(let correct) = question.kind, checked.contains(question.id) else { return isOn ? .selected : .idle }
        if option.id == correct { return isOn ? .right : .theAnswer }
        return isOn ? .wrong : .idle
    }

    private func tap(_ option: LearnQuizOption) {
        var list = chosen
        switch question.kind {
        case .multi:
            if let position = list.firstIndex(of: option.id) { list.remove(at: position) } else { list.append(option.id) }
        case .single:
            list = [option.id]
        case .check:
            guard !checked.contains(question.id) else { return }
            list = [option.id]
            checked.insert(question.id)
        }
        values[question.id] = list
    }
}

// MARK: - Daily practice

/// Five questions picked for you (weakest skills, a step above your level, missed ones back after a few
/// days). Each answer shows at once with its explanation and is saved straight away.
struct LearnPracticeView: View {
    let save: (LearnAnswers) -> Void
    let close: () -> Void
    private let bank: LearnQuizBank
    private let cameras: Set<String>
    private let now: () -> Date
    @State private var answers: LearnAnswers
    @State private var questions: [LearnBankQuestion]
    @State private var index = 0
    @State private var picked: String?
    @State private var results: [(question: LearnBankQuestion, correct: Bool)] = []
    @State private var showResult = false

    init(answers: LearnAnswers, cameras: Set<String>, bank: LearnQuizBank = .shared, now: @escaping () -> Date = { Date() },
         seed: UInt64? = nil, save: @escaping (LearnAnswers) -> Void, close: @escaping () -> Void) {
        self.save = save
        self.close = close
        self.bank = bank
        self.cameras = cameras
        self.now = now
        let date = now()
        var profile = answers.skills
        // A second practice on the same day gets a new set.
        let extra = UInt64(profile.practiceDays.filter { $0 == LearnSkillProfile.dayKey(date) }.count)
        _questions = State(initialValue: LearnPractice.pick(bank: bank, profile: profile, cameras: cameras,
                                                            interests: LearnPractice.interests(answers), now: date,
                                                            seed: (seed ?? LearnPractice.seed(for: date)) &+ extra * 7_919))
        profile.version = LearnSkillProfile.currentVersion
        var start = answers
        start.skillProfile = profile
        _answers = State(initialValue: start)
    }

    private var question: LearnBankQuestion { questions[index] }
    private var isLast: Bool { index == questions.count - 1 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if questions.isEmpty {
                        Text(LearnQuizWording.emptyBank).font(.body).foregroundStyle(.secondary)
                    } else if showResult {
                        result
                    } else {
                        LearnQuizProgress(index: index, total: questions.count)
                        questionContent
                    }
                }
                .padding(Spacing.xl)
                .dsReadableWidth()
            }
            .background(Color.dsBackground)
            .navigationTitle(LearnQuizWording.practiceTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(showResult ? LearnQuizWording.done : "Close") { close() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !questions.isEmpty, picked != nil || showResult { bottomBar }
            }
        }
    }

    @ViewBuilder
    private var questionContent: some View {
        Label(bank.skill(question.skill)?.title ?? LearnQuizWording.quickCheck, systemImage: question.skill.topic.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
        Text(question.prompt)
            .font(.title2.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        VStack(spacing: Spacing.s) {
            ForEach(question.options) { option in
                LearnOptionButton(label: option.label, state: state(of: option)) { answer(option) }
            }
        }
        if let picked {
            LearnAnswerFeedback(correct: question.isCorrect(picked),
                                answerLabel: question.options.first { $0.id == question.correct }?.label ?? "",
                                explanation: question.explanation)
        }
    }

    @ViewBuilder
    private var result: some View {
        let right = results.filter(\.correct).count
        Text(headline: LearnQuizWording.score(right, results.count))
            .font(.largeTitle.weight(.bold))
            .accessibilityAddTraits(.isHeader)
        if let step = LearnPractice.nextStep(answered: results, profile: answers.skills, bank: bank) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label(LearnQuizWording.nextStepHeader, systemImage: "arrow.forward.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
                Text(step).font(.body).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .accessibilityElement(children: .combine)
        }
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(sessionSkills, id: \.self) { skill in
                let level = answers.skills.level(skill)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bank.skill(skill)?.title ?? skill.rawValue).font(.body.weight(.semibold))
                    Text(LearnQuizWording.levelLine(level)).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Spacing.l)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        if results.contains(where: { !$0.correct }) {
            Text(LearnQuizWording.reviewNote).font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sessionSkills: [LearnQuizSkill] {
        var seen = Set<LearnQuizSkill>()
        return results.map(\.question.skill).filter { seen.insert($0).inserted }
    }

    private var bottomBar: some View {
        Button(showResult ? LearnQuizWording.done : (isLast ? LearnQuizWording.seeResult : LearnQuizWording.next)) {
            if showResult {
                close()
            } else if isLast {
                showResult = true
            } else {
                index += 1
                picked = nil
            }
        }
        .buttonStyle(.ds(.primary))
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.m)
        .dsReadableWidth()
        .background(.bar)
    }

    private func state(of option: LearnQuizOption) -> LearnOptionState {
        guard let picked else { return .idle }
        if option.id == question.correct { return option.id == picked ? .right : .theAnswer }
        return option.id == picked ? .wrong : .idle
    }

    private func answer(_ option: LearnQuizOption) {
        guard picked == nil else { return }
        picked = option.id
        let correct = question.isCorrect(option.id)
        results.append((question, correct))
        var profile = answers.skills
        let date = now()
        profile.record(question, correct: correct, at: date)
        if isLast {
            profile.finishPractice(eligible: Set(bank.eligible(cameras: cameras).map(\.id)), at: date)
        }
        answers.skillProfile = profile
        save(answers)
    }
}

// MARK: - The Learn home card

/// "Daily practice" on Learn: starts the five questions, or says today's are done.
struct LearnPracticeCard: View {
    let model: LearnModel
    @State private var showing = false

    var body: some View {
        let done = model.answers.skills.practised(on: model.now())
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label(LearnQuizWording.practiceCardTitle, systemImage: "checklist")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text(done ? LearnQuizWording.practiceDone : LearnQuizWording.practiceCardDetail)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let skill = LearnPersonalizer.skillsToPractise(model.answers).first,
               let title = LearnQuizBank.shared.skill(skill)?.title {
                Text("Focus: \(title.lowercased())")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(done ? LearnQuizWording.practiseAgain : LearnQuizWording.startPractice) { showing = true }
                .buttonStyle(.ds(done ? .secondary : .primary, fullWidth: false, compact: true))
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .fullScreenCover(isPresented: $showing) {
            LearnPracticeView(answers: model.answers, cameras: model.ownedGuideCameras, now: model.now,
                              save: { model.saveAnswers($0) }, close: { showing = false })
        }
    }
}

extension LearnModel {
    /// Guide cameras you use: picked in "About You", or seen in your photos.
    var ownedGuideCameras: Set<String> {
        Set(answers.cameras).union(cameras.compactMap { CameraGuideLibrary.shared.guide(for: $0.camera)?.id })
    }
}
