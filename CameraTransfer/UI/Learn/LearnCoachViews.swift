import SwiftUI
import UserNotifications

/// Coaching wording (tested).
enum LearnCoachWording {
    static let focusHeader = "This Week's Focus"
    static let startButton = "Start This Focus"
    static let reminderTitle = "Remind me on Saturday mornings"
    static let recapHeader = "Your Latest Outing"
    static let mapHeader = "Skills Over Time"
    static let quizRow = "About You"

    static func trendText(_ trend: LearnSkillTrend) -> String {
        guard let metric = trend.metric else { return "Not tracked over time" }
        guard let recent = trend.recent else { return "Not enough photos in the last 4 weeks" }
        let now = "\(metric.title): \(LearnText.percent(recent)) in the last 4 weeks (from \(LearnText.photos(trend.recentSample)))"
        switch trend.trend {
        case .improving: return now + ", down from \(LearnText.percent(trend.earlier ?? 0))."
        case .slipping: return now + ", up from \(LearnText.percent(trend.earlier ?? 0))."
        case .steady: return now + ", about the same as before."
        case .notEnough: return now + "."
        }
    }

    static func trendSymbol(_ trend: LearnSkillTrend.Trend) -> String {
        switch trend {
        case .improving: return "arrow.down.right.circle.fill"
        case .steady: return "equal.circle"
        case .slipping: return "arrow.up.right.circle"
        case .notEnough: return "circle.dashed"
        }
    }

    static func trendLabel(_ trend: LearnSkillTrend) -> String {
        switch trend.trend {
        case .improving: return "Improving"
        case .steady: return "Steady"
        case .slipping: return "Slipping"
        case .notEnough:
            if trend.metric == nil { return "Not tracked" }
            return trend.recent == nil ? "Not enough photos yet" : "Nothing earlier to compare yet"
        }
    }
}

/// The weekly focus reminder: only when notifications were allowed (asking only from the switch itself,
/// as the overnight reminder does).
enum LearnFocusReminder {
    static let identifier = "learn-weekly-focus"

    static func schedule(_ drill: LearnDrill) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard NightReminderPoster.permission(settings.authorizationStatus) == .allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = LearnCoachWording.focusHeader
            content.body = "\(drill.title): \(drill.steps(for: nil))"
            content.interruptionLevel = .passive
            var when = DateComponents()
            when.weekday = 7
            when.hour = 8
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}

/// This week's focus: the skill, the drill for the next outing, its camera setup when a guide has one, the
/// before/after check, and the reminder switch.
struct LearnFocusCard: View {
    let model: LearnModel
    @State private var permission: NightReminder.Permission = .notDetermined

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label(LearnCoachWording.focusHeader, systemImage: "target")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            if let focus = model.coach.focus, let drill = LearnCoach.drill(focus.drillID) {
                started(focus, drill)
            } else if let suggestion = model.suggestedDrill {
                Text(suggestion.drill.title).font(.title3.weight(.semibold))
                Text("For the \(suggestion.camera.name). " + suggestion.drill.steps(for: model.profile.camera(suggestion.camera.key)))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Button(LearnCoachWording.startButton) { model.startFocus(suggestion.drill, camera: suggestion.camera) }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            } else {
                Text("Once enough of your photos are read, a focus for the week appears here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .task { if !model.isSample { permission = await NightReminderPoster.currentPermission() } }
    }

    @ViewBuilder
    private func started(_ focus: LearnFocus, _ drill: LearnDrill) -> some View {
        Text(drill.title).font(.title3.weight(.semibold))
        Text(drill.steps(for: model.profile.camera(focus.cameraKey)))
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        if let setup = LearnGuideHook.setupTitle?(focus.cameraKey, drill.situation) {
            Label(setup, systemImage: "camera.badge.ellipsis").font(.subheadline)
        }
        if let progress = model.focusProgress {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(progress.text)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if !progress.verdictText.isEmpty {
                    Text(progress.verdictText).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        Text("Started \(focus.started.formatted(date: .abbreviated, time: .omitted)) with the \(focus.cameraName). Progress counts photos taken from then on.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Toggle(isOn: Binding(get: { model.coach.wantsReminder && (model.isSample || permission == .allowed) },
                             set: { wanted in
                                 Task { @MainActor in
                                     var current = permission
                                     if wanted, !model.isSample, NightReminder.shouldAskOnTurningOn(current) {
                                         current = await NightReminderPoster.requestPermission()
                                         permission = current
                                     }
                                     model.setReminder(wanted && (model.isSample || current == .allowed))
                                 }
                             })) {
            Text(LearnCoachWording.reminderTitle).font(.subheadline)
        }
        if permission == .denied, !model.isSample {
            Text("Notifications for this app are off in iOS Settings.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// The latest outing: what went better than usual, and one thing to try next time.
struct LearnRecapCard: View {
    let recap: LearnRecap

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("\(LearnCoachWording.recapHeader) · \(recap.day)")
                .font(.subheadline.weight(.semibold))
            Text("\(LearnText.photos(recap.photos)).").font(.footnote).foregroundStyle(.secondary)
            ForEach(recap.wentWell, id: \.self) { line in
                Label {
                    Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            if let tryNext = recap.tryNext {
                Label {
                    Text(tryNext).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "arrow.forward.circle").foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// The skills map: each topic's last 4 weeks against before, strengths first.
struct LearnSkillsMap: View {
    let trends: [LearnSkillTrend]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(trends) { trend in
                HStack(alignment: .top, spacing: Spacing.m) {
                    Image(systemName: LearnCoachWording.trendSymbol(trend.trend))
                        .font(.title3)
                        .foregroundStyle(trend.trend == .improving ? Color.green : (trend.trend == .slipping ? Color.orange : Color.secondary))
                        .frame(minWidth: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("\(trend.topic.title) · \(LearnCoachWording.trendLabel(trend))")
                            .font(.subheadline.weight(.semibold))
                        Text(LearnCoachWording.trendText(trend))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// "About You": one question per screen, large answers, skippable, can be taken again.
struct LearnQuizView: View {
    let initial: LearnAnswers
    let finish: (LearnAnswers) -> Void
    let skip: () -> Void
    @State private var index: Int
    @State private var values: [String: [String]]

    init(initial: LearnAnswers, startAt: Int = 0, finish: @escaping (LearnAnswers) -> Void, skip: @escaping () -> Void) {
        self.initial = initial
        self.finish = finish
        self.skip = skip
        _index = State(initialValue: startAt)
        _values = State(initialValue: initial.values)
    }

    private var question: LearnQuizQuestion { LearnQuiz.questions[index] }
    private var chosen: [String] { values[question.id] ?? [] }
    private var isLast: Bool { index == LearnQuiz.questions.count - 1 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    ProgressView(value: Double(index + 1), total: Double(LearnQuiz.questions.count))
                        .accessibilityLabel("Question \(index + 1) of \(LearnQuiz.questions.count)")
                    Text("\(index + 1) of \(LearnQuiz.questions.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if question.isCheck {
                        Label("Quick check", systemImage: "questionmark.circle").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(question.prompt)
                        .font(.title2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let detail = question.detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    VStack(spacing: Spacing.s) {
                        ForEach(question.options) { option in
                            optionButton(option)
                        }
                    }
                    if question.isCheck, let answer = chosen.first, case .check(let correct) = question.kind {
                        Text(answer == correct ? "Right. " + (question.explanation ?? "") : "Not quite. " + (question.explanation ?? ""))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Spacing.xl)
                .dsReadableWidth()
            }
            .background(Color.dsBackground)
            .navigationTitle(LearnCoachWording.quizRow)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(initial.hasAnswers ? "Cancel" : "Skip for Now") { skip() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: Spacing.m) {
                    if index > 0 {
                        Button("Back") { index -= 1 }
                            .buttonStyle(.ds(.secondary))
                    }
                    Button(isLast ? "Done" : (chosen.isEmpty ? "Skip Question" : "Next")) {
                        if isLast {
                            finish(LearnAnswers(values: values, completed: Date(), skipped: false))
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
        }
    }

    private func optionButton(_ option: LearnQuizOption) -> some View {
        let position = chosen.firstIndex(of: option.id)
        let isOn = position != nil
        return Button {
            var list = chosen
            switch question.kind {
            case .multi:
                if let position { list.remove(at: position) } else { list.append(option.id) }
            case .single, .check:
                list = [option.id]
            }
            values[question.id] = list
        } label: {
            HStack(spacing: Spacing.m) {
                Text(option.label)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.s)
                if case .multi = question.kind, let position {
                    Text("\(position + 1)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(Spacing.xs)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(Color.accentColor, in: Capsule())
                        .accessibilityLabel("Choice \(position + 1)")
                } else if isOn {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).font(.title3)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(isOn ? Color.accentColor.opacity(0.12) : Color.dsSurface,
                        in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                .strokeBorder(isOn ? Color.accentColor : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
